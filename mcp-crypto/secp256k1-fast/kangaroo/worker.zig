const std = @import("std");
const field = @import("../field/root.zig");
const scalar = @import("../scalar/root.zig");
const point = @import("../point/root.zig");
const generator = @import("../generator/root.zig");
const config = @import("config.zig");
const utils = @import("utils.zig");
const jump_table_mod = @import("jump_table.zig");
const state = @import("state.zig");

const BigInt256 = field.BigInt256;
const Scalar256 = scalar.Scalar256;
const Point = point.Point;
const AffinePoint = point.AffinePoint;
const KangarooType = config.KangarooType;
const DistinguishedPoint = config.DistinguishedPoint;
const KangarooResult = config.KangarooResult;
const JumpTable = jump_table_mod.JumpTable;
const WalkerState = state.WalkerState;
const SharedState = state.SharedState;

/// ═══════════════════════════════════════════════════════════════════════════
///  source/kangaroo/worker.zig — Worker Core (Search Logic)
/// ═══════════════════════════════════════════════════════════════════════════
/// Número de walkers tame y wild por worker
const TAME_WALKERS: usize = 32;
const WILD_WALKERS: usize = 32;
const TOTAL_WALKERS: usize = TAME_WALKERS + WILD_WALKERS;

/// Buffers temporales reutilizables para el batch inverse
const Buffers = struct {
    idx: [TOTAL_WALKERS]usize,
    jump_idx: [TOTAL_WALKERS]usize,
    denoms: [TOTAL_WALKERS]BigInt256,
    inv_denoms: [TOTAL_WALKERS]BigInt256,
    prefixes: [TOTAL_WALKERS]BigInt256,
};

/// Entry point del worker thread.
/// Una sola versión (no duplicada) que maneja tame + wild walkers.
pub fn workerFn(shared: *SharedState, worker_id: u32) void {
    var walkers: [TOTAL_WALKERS]WalkerState = undefined;
    initWalkers(&walkers, shared, worker_id);

    var buffers = Buffers{
        .idx = undefined,
        .jump_idx = undefined,
        .denoms = undefined,
        .inv_denoms = undefined,
        .prefixes = undefined,
    };

    var iteration: u64 = 0;
    const report_interval: u64 = 100_000;

    while (!shared.shouldStop()) {
        if (shared.max_iterations > 0 and iteration >= shared.max_iterations) {
            shared.requestStop();
            break;
        }

        _ = iterateWalkers(&walkers, shared, &buffers);

        iteration += 1;

        if (iteration % report_interval == 0) {
            shared.reportProgress(report_interval);
        }
    }

    // Flush final
    shared.reportProgress(iteration % report_interval);
}

/// Inicializa los walkers tame y wild para este worker.
fn initWalkers(walkers: *[TOTAL_WALKERS]WalkerState, shared: *SharedState, worker_id: u32) void {
    const jt = shared.jump_table;
    const range_size = shared.range_max.sub(shared.range_min).result;

    // Sub-rango por worker
    const per_worker = utils.div(range_size, BigInt256.fromU64(shared.total_workers)).quotient;

    // Offset de INICIO del worker = per_worker * worker_id  (MULTIPLICACIÓN)
    const worker_start_offset = per_worker.mul(BigInt256.fromU64(worker_id)).low;
    const start_range = shared.range_min.add(worker_start_offset).result;

    // Sub-rango por walker tame
    const per_walker = utils.div(per_worker, BigInt256.fromU64(TAME_WALKERS)).quotient;

    // Walkers TAME: distribuidos UNIFORMEMENTE en el sub-rango del worker
    for (0..TAME_WALKERS) |i| {
        const offset = per_walker.mul(BigInt256.fromU64(i)).low; // ← MULTIPLICACIÓN (no división)
        const dist = start_range.add(offset).result;
        const p = generator.mulG(config.bigIntToScalar(dist)).toAffine();
        walkers[i] = WalkerState.initTame(p.x, p.y, dist);
    }

    // Walkers WILD: target + salto aleatorio (igual que antes)
    const mask = jt.getMask();
    for (0..WILD_WALKERS) |i| {
        const idx = i + TAME_WALKERS;
        const seed = (i * 12345 + worker_id * 777) & mask;
        const jump = jt.getJump(@intCast(seed));

        const p = shared.target_point.addMixed(jump.x, jump.y);
        const aff = p.toAffine();

        walkers[idx] = WalkerState.initWild(aff.x, aff.y, jump.d);
    }
}

/// Un paso de iteración para todos los walkers usando Montgomery batch inverse.
/// Retorna el número de puntos distinguidos nuevos encontrados.
fn iterateWalkers(walkers: *[TOTAL_WALKERS]WalkerState, shared: *SharedState, buf: *Buffers) u32 {
    const jt = shared.jump_table;
    const P = BigInt256.P;
    var count: usize = 0;

    // Paso 1: para cada walker, calcular dx y acumular para batch inverse
    for (0..TOTAL_WALKERS) |i| {
        const x = walkers[i].x;
        const jump_index = utils.getJumpIndex(x, jt.getSize());
        const jt_x = jt.points[jump_index].x;

        const dx_res = jt_x.sub(x);
        var dx = dx_res.result;
        if (dx_res.borrow == 1) dx = dx.add(P).result;

        if (dx.isZero()) {
            // Caso degenerado: perturbar el walker
            walkers[i].x = x.add(BigInt256.one).result;
            continue;
        }

        buf.idx[count] = i;
        buf.jump_idx[count] = jump_index;
        buf.denoms[count] = dx;
        count += 1;
    }

    if (count == 0) return 0;

    // Paso 2: Montgomery batch inverse (1 inversión para todos los dx)
    batchInvert(buf.denoms[0..count], buf.inv_denoms[0..count], buf.prefixes[0..count]);

    // Paso 3: aplicar cada salto usando las inversas precomputadas
    var new_dp: u32 = 0;
    for (0..count) |k| {
        const i = buf.idx[k];
        const jump_idx = buf.jump_idx[k];
        const inv_dx = buf.inv_denoms[k];

        const jump = jt.getJump(@intCast(jump_idx));

        const x1 = walkers[i].x;
        const y1 = walkers[i].y;
        const x2 = jump.x;
        const y2 = jump.y;

        // lambda = (y2 - y1) / (x2 - x1)
        const dy_res = y2.sub(y1);
        var dy = dy_res.result;
        if (dy_res.borrow == 1) dy = dy.add(P).result;

        const l_prod = dy.mul(inv_dx);
        const lambda = BigInt256.reduce(l_prod.low, l_prod.high);

        // x3 = lambda^2 - x1 - x2
        const l2 = lambda.sqr();
        const lambda_sq = BigInt256.reduce(l2.low, l2.high);

        var x3_res = lambda_sq.sub(x1);
        var x3 = x3_res.result;
        if (x3_res.borrow == 1) x3 = x3.add(P).result;

        x3_res = x3.sub(x2);
        x3 = x3_res.result;
        if (x3_res.borrow == 1) x3 = x3.add(P).result;

        // y3 = lambda*(x1 - x3) - y1
        const t_res = x1.sub(x3);
        var t = t_res.result;
        if (t_res.borrow == 1) t = t.add(P).result;

        const t_prod = lambda.mul(t);
        const term = BigInt256.reduce(t_prod.low, t_prod.high);

        const y3_res = term.sub(y1);
        var y3 = y3_res.result;
        if (y3_res.borrow == 1) y3 = y3.add(P).result;

        // Actualizar walker
        walkers[i].applyJump(x3, y3, jump.d);

        // Verificar si es punto distinguido
        if (utils.isDistinguished(x3, shared.dp_mask)) {
            shared.addDistinguished();
            new_dp += 1;

            if (checkCollision(walkers[i], shared)) {
                shared.requestStop();
                return new_dp;
            }
        }
    }

    return new_dp;
}

/// Montgomery batch inverse: calcula 1/denoms[k] para todos con 1 sola inversión.
fn batchInvert(denoms: []const BigInt256, inv_out: []BigInt256, prefixes: []BigInt256) void {
    const n = denoms.len;
    if (n == 0) return;

    // Prefijos de productos
    var accum = BigInt256.one;
    for (0..n) |k| {
        prefixes[k] = accum;
        const prod = accum.mul(denoms[k]);
        accum = BigInt256.reduce(prod.low, prod.high);
    }

    // Una sola inversión del producto total
    var total_inv = accum.invert();

    // Recuperar cada inversa en orden inverso
    var k: usize = n;
    while (k > 0) {
        k -= 1;
        const p1 = total_inv.mul(prefixes[k]);
        inv_out[k] = BigInt256.reduce(p1.low, p1.high);

        const p2 = total_inv.mul(denoms[k]);
        total_inv = BigInt256.reduce(p2.low, p2.high);
    }
}

/// Verifica colisión de un punto distinguido con el mapa compartido.
/// Si hay colisión tame/wild, calcula y guarda la solución.
/// Retorna true si se encontró la solución.
fn checkCollision(walker: WalkerState, shared: *SharedState) bool {
    const current = DistinguishedPoint{
        .x = walker.x,
        .d = walker.d,
        .t = walker.t,
    };

    const result = shared.dp_map.insert(current);

    if (!result.collision) {
        return false; // insertado sin colisión
    }

    const existing = result.existing orelse return false;

    // Solo interesa colisión entre tipos diferentes
    if (existing.t == current.t) {
        return false;
    }

    // Calcular clave privada: tame_dist - wild_dist
    const tame_d = if (current.t == .Tame) current.d else existing.d;
    const wild_d = if (current.t == .Wild) current.d else existing.d;

    const tame_s = config.bigIntToScalar(tame_d);
    const wild_s = config.bigIntToScalar(wild_d);
    const priv_s = tame_s.sub(wild_s);
    const priv_key = config.scalarToBigInt(priv_s);

    // Verificar que la solución es correcta
    if (utils.verifySolution(priv_key, shared.target_point)) {
        shared.setSolution(priv_key);

        if (shared.on_solution) |cb| {
            var res = KangarooResult{
                .private_key = priv_key,
                .iterations = shared.total_iterations.load(.monotonic),
                .elapsed_seconds = 0,
                .distinguished_points = shared.total_distinguished.load(.monotonic),
            };
            cb(&res);
        }
        return true;
    }

    return false;
}
