// Búsqueda vanity con presupuesto de tiempo y cupo de resultados.
//
// Estrategia: lanzamos `secp.vanity.search` en un hilo propio y lo vigilamos
// desde el hilo que atiende la petición. Cuando se alcanza `cantidad` de
// resultados, el presupuesto de segundos o el tope de intentos, pedimos
// `requestStop()` y esperamos el join. Así la llamada MCP nunca se cuelga
// indefinidamente y devuelve progreso real.

const std = @import("std");
const Io = std.Io;
const secp = @import("secp");
const clave = @import("clave.zig");

const v = secp.vanity;

pub const Tipo = clave.Tipo;
pub const Modo = clave.Modo;
pub const MAX_DIR = clave.MAX_DIR;
pub const MAX_PATRONES = 8;
pub const MAX_PATRON_LEN = 40;

pub const Pet = struct {
    tipo: Tipo,
    patrones: []const []const u8,
    modo: Modo,
    sensible: bool,
    cantidad: u32,
    segundos: u32,
    max_intentos: u64 = 0,
    hilos: u32 = 0,
    semilla: ?[]const u8 = null,
    semilla_hex: ?[]const u8 = null,
    /// Entropía fresca a fundir (rompe determinismo; se usa sin semilla).
    extra_entropy: ?[]const u8 = null,
};

pub const Hallazgo = struct {
    priv: [32]u8,
    pub_comprimida: [33]u8 = undefined,
    wif: [54]u8 = undefined,
    wif_len: usize = 0,
    dir: [MAX_DIR]u8 = undefined,
    dir_len: usize = 0,
    patron_idx: usize = 0,
};

pub const Res = struct {
    encontrados: u32,
    intentos: u64,
    ms: u64,
    agotado: bool,
};

const Runner = struct {
    cfg: v.VanityConfig,
    shared: *v.SharedState,
    done: std.atomic.Value(bool),
    err: ?anyerror = null,

    fn run(self: *Runner) void {
        _ = v.search(self.cfg, self.shared) catch |e| {
            self.err = e;
        };
        self.done.store(true, .release);
    }
};

fn ahoraMs(io: Io) i64 {
    return Io.Timestamp.now(io, .awake).toMilliseconds();
}

pub fn buscar(io: Io, allocator: std.mem.Allocator, pet: *const Pet, out: []Hallazgo) !Res {
    if (pet.patrones.len == 0) return error.SinPatrones;
    if (pet.patrones.len > MAX_PATRONES) return error.PatronInvalido;

    var rules: [MAX_PATRONES]v.Rule = undefined;
    for (pet.patrones, 0..) |p, i| {
        if (p.len == 0 or p.len > MAX_PATRON_LEN) return error.PatronInvalido;
        rules[i] = .{ .pattern = p, .mode = pet.modo };
    }
    const n_rules = pet.patrones.len;
    try v.validator.validateRules(rules[0..n_rules], pet.tipo);

    const cfg = v.VanityConfig{
        .address_type = pet.tipo,
        .num_threads = pet.hilos,
        .case_sensitivity = if (pet.sensible) .sensitive else .insensitive,
        .rules = rules[0..n_rules],
        .max_attempts = pet.max_intentos,
        .stop_on_first = false,
        // Intervalo bajo: la librería solo vuelca `total_attempts` en múltiplos de
        // este valor (y la salida temprana por stop NO lo vuelca). Con 1M salía 0.
        .progress_interval = 64,
        .manual_seed = pet.semilla,
        .manual_seed_hex = pet.semilla_hex,
        .extra_entropy = pet.extra_entropy,
    };

    const sh = try allocator.create(v.SharedState);
    sh.stop = std.atomic.Value(bool).init(false);
    sh.total_attempts = std.atomic.Value(u64).init(0);
    sh.total_found = std.atomic.Value(u32).init(0);
    sh.on_progress = null;
    sh.on_match = null;
    // sh.results solo se lee en [0..total_found]; no hace falta inicializarlo.

    var runner = Runner{
        .cfg = cfg,
        .shared = sh,
        .done = std.atomic.Value(bool).init(false),
    };

    const t0 = ahoraMs(io);
    const deadline = t0 + @as(i64, pet.segundos) * 1000;
    const meta: u32 = @min(pet.cantidad, @as(u32, @intCast(out.len)));

    const th = try std.Thread.spawn(.{}, Runner.run, .{&runner});

    while (true) {
        if (sh.total_found.load(.acquire) >= meta) break;
        if (runner.done.load(.acquire)) break;
        if (ahoraMs(io) >= deadline) break;
        Io.sleep(io, Io.Duration.fromMilliseconds(2), .awake) catch {};
    }

    sh.requestStop();
    th.join();

    if (runner.err) |e| return e;

    const found: u32 = @min(sh.total_found.load(.acquire), meta);
    var i: usize = 0;
    while (i < found) : (i += 1) {
        const r = &sh.results[i];
        var h = Hallazgo{ .priv = r.private_key, .patron_idx = r.matched_rule };
        const pk = clave.pubkeyDe(&h.priv);
        h.pub_comprimida = pk.comp;
        h.wif_len = (try clave.wifDe(&h.priv, true, &h.wif)).len;
        const dlen = @min(r.address_len, MAX_DIR);
        @memcpy(h.dir[0..dlen], r.address[0..dlen]);
        h.dir_len = dlen;
        out[i] = h;
    }

    const elapsed = ahoraMs(io) - t0;
    return .{
        .encontrados = found,
        .intentos = sh.total_attempts.load(.monotonic),
        .ms = @intCast(@max(0, elapsed)),
        .agotado = found < pet.cantidad,
    };
}

// ---------- tests ----------

test "vanity encuentra un patron trivial (p2pkh 'abc', 1 hilo)" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var pats = [_][]const u8{"abc"};
    const pet = Pet{
        .tipo = .btc_p2pkh,
        .patrones = &pats,
        .modo = .starts_with,
        .sensible = false,
        .cantidad = 1,
        .segundos = 30,
        .hilos = 1,
        .semilla_hex = "0000000000000000000000000000000000000000000000000000000000000001",
    };
    var out: [1]Hallazgo = undefined;
    const res = try buscar(io, arena, &pet, &out);
    try std.testing.expect(res.encontrados >= 1);
    // La direccion cumple el patron (case-insensitive) tras el prefijo '1'.
    try std.testing.expectEqual(@as(u8, '1'), out[0].dir[0]);
    try std.testing.expect(std.ascii.eqlIgnoreCase(out[0].dir[1..4], "abc"));
    try std.testing.expect(res.intentos > 0);
}

test "vanity rechaza patrones invalidos antes de gastar CPU" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var pats = [_][]const u8{"O0"}; // 0/O prohibidos en Base58
    const pet = Pet{
        .tipo = .btc_p2pkh,
        .patrones = &pats,
        .modo = .starts_with,
        .sensible = false,
        .cantidad = 1,
        .segundos = 5,
    };
    var out: [1]Hallazgo = undefined;
    try std.testing.expectError(error.InvalidBase58Char, buscar(io, arena, &pet, &out));
}
