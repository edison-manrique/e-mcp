// file: rng/chacha20.zig
//
// CSPRNG ChaCha20 endurecido:
//   - Semillas: TODO se funde con SHA-256 y separación de dominio (KDF). Una
//     semilla de TEXTO LIBRE se hashea (nunca se interpreta "tal cual").
//   - Sin semilla manual: se recolectan fuentes del SO + jitter + ASLR (ver
//     `entropy.zig`), de modo que en un sandbox SIN CSPRNG igual hay entropía.
//   - Forward secrecy: fast key erasure (re-clave cada REKEY_INTERVAL bloques).
//   - La EC (mulG) se usa SOLO en init() para derivar clave+nonce desde la
//     semilla. El camino caliente (fillBytes/nextU256/generateScalar256) es
//     100% ARX.

const std = @import("std");
const builtin = @import("builtin");
const Scalar256 = @import("../scalar/root.zig").Scalar256;
const generator = @import("../generator/root.zig");
const ent = @import("entropy.zig");

/// Re-clave (fast key erasure) cada N bloques de 64 bytes.
pub const REKEY_INTERVAL: u32 = 64;

pub fn parseDecimalToBytes(input: []const u8, out: *[32]u8) !void {
    @memset(out, 0);
    if (input.len == 0) return error.EmptyInput;
    for (input) |c| {
        if (c < '0' or c > '9') return error.InvalidCharacter;
        var carry: u16 = 0;
        var i: usize = 32;
        while (i > 0) {
            i -= 1;
            const prod: u16 = @as(u16, out[i]) * 10 + carry;
            out[i] = @truncate(prod);
            carry = prod >> 8;
        }
        if (carry != 0) return error.NumberTooLarge;
        carry = @as(u16, c - '0');
        i = 32;
        while (i > 0 and carry != 0) {
            i -= 1;
            const sum: u16 = @as(u16, out[i]) + carry;
            out[i] = @truncate(sum);
            carry = sum >> 8;
        }
        if (carry != 0) return error.NumberTooLarge;
    }
}

/// Hex flexible (con/sin 0x, par o impar, <=64) alineado por la IZQUIERDA.
pub fn parseHexToBytes(input: []const u8, out: *[32]u8) !void {
    return ent.parseHex32(input, out);
}

pub const RngConfig = struct {
    /// Texto libre: se hashea (SHA-256 con dominio) antes de usarse.
    manual_seed: ?[]const u8 = null,
    /// Hex crudo (expert): material de semilla de 32 bytes.
    manual_seed_hex: ?[]const u8 = null,
    /// Bytes extra a fundir (p. ej. CSPRNG del harness). Rompe determinismo.
    extra_entropy: ?[]const u8 = null,
    thread_id: u32 = 0,
};

/// CSPRNG ChaCha20 endurecido.
pub const ChaCha20Rng = struct {
    state: [16]u32,
    buffer: [64]u8,
    pos: usize,
    blocks_since_rekey: u32 = 0,

    pub fn init(config: RngConfig) ChaCha20Rng {
        // ── Material de semilla: KDF con separación de dominio ──
        var k = ent.Kdf.init(ent.TAG_RAIZ);

        const hay_texto = config.manual_seed != null and config.manual_seed.?.len > 0;
        const hay_hex = config.manual_seed_hex != null and config.manual_seed_hex.?.len > 0;

        if (hay_texto) k.part(ent.TAG_SEMILLA_TEXTO, config.manual_seed.?);
        if (hay_hex) {
            var raw: [32]u8 = undefined;
            if (ent.parseHex32(config.manual_seed_hex.?, &raw)) {
                k.part(ent.TAG_SEMILLA_HEX, &raw);
                @memset(&raw, 0);
            } else |_| {
                // Hex inválido: se trata como texto (nunca en silencio a cero).
                k.part(ent.TAG_SEMILLA_TEXTO, config.manual_seed_hex.?);
            }
        }
        if (!hay_texto and !hay_hex) {
            var fuentes: ent.Fuentes = .{};
            ent.recolectar(&k, &fuentes);
        }
        if (config.extra_entropy) |e| if (e.len > 0) k.part(ent.TAG_EXTRA, e);
        k.part(ent.TAG_HILO, std.mem.asBytes(&config.thread_id));

        var seed: [32]u8 = undefined;
        k.final(&seed);

        // ── ÚNICA mulG cara: derivar clave y nonce ChaCha desde la curva ──
        const key_scalar = Scalar256.fromBytes(&seed);
        @memset(&seed, 0);
        const eff = if (key_scalar.isZero()) Scalar256.one else key_scalar;
        const kp = generator.mulG(eff).toAffine();
        var key: [32]u8 = undefined;
        kp.x.toBytes(&key);
        const np = generator.mulG(eff.add(Scalar256.one)).toAffine();
        var nonce: [32]u8 = undefined;
        np.x.toBytes(&nonce);

        var rng = ChaCha20Rng{ .state = undefined, .buffer = undefined, .pos = 64 };
        rng.state[0] = 0x61707865;
        rng.state[1] = 0x3320646e;
        rng.state[2] = 0x79622d32;
        rng.state[3] = 0x6b206574;
        for (0..8) |i| rng.state[4 + i] = std.mem.readInt(u32, key[i * 4 ..][0..4], .little);
        rng.state[12] = 0;
        rng.state[13] = 0;
        rng.state[14] = std.mem.readInt(u32, nonce[0..4], .little);
        rng.state[15] = std.mem.readInt(u32, nonce[4..8], .little);

        var warm: [64]u8 = undefined;
        rng.fillBytes(&warm);
        @memset(&warm, 0);
        @memset(&key, 0);
        @memset(&nonce, 0);
        return rng;
    }

    pub fn initWithThreadId(thread_id: u32) ChaCha20Rng {
        return init(.{ .thread_id = thread_id });
    }
    pub fn initWithManualSeed(seed: []const u8, thread_id: u32) ChaCha20Rng {
        return init(.{ .manual_seed = seed, .thread_id = thread_id });
    }

    /// Bloque ChaCha20: SOLO ARX. Camino caliente.
    fn block(self: *ChaCha20Rng) void {
        var x: [16]u32 = self.state;
        for (0..10) |_| {
            qr(&x[0], &x[4], &x[8], &x[12]);
            qr(&x[1], &x[5], &x[9], &x[13]);
            qr(&x[2], &x[6], &x[10], &x[14]);
            qr(&x[3], &x[7], &x[11], &x[15]);
            qr(&x[0], &x[5], &x[10], &x[15]);
            qr(&x[1], &x[6], &x[11], &x[12]);
            qr(&x[2], &x[7], &x[8], &x[13]);
            qr(&x[3], &x[4], &x[9], &x[14]);
        }
        for (0..16) |i| x[i] +%= self.state[i];
        for (0..16) |i| std.mem.writeInt(u32, self.buffer[i * 4 ..][0..4], x[i], .little);
        self.state[12] +%= 1;
        if (self.state[12] == 0) self.state[13] +%= 1;

        self.blocks_since_rekey += 1;
        if (self.blocks_since_rekey >= REKEY_INTERVAL) self.ratchet();
    }

    /// Fast key erasure: nueva clave = SHA-256(clave_vieja || bloque). Quien
    /// vuelque la memoria después NO recupera las claves ya emitidas (solo la
    /// ventana de los últimos <= REKEY_INTERVAL*64 bytes).
    fn ratchet(self: *ChaCha20Rng) void {
        var h = std.crypto.hash.sha2.Sha256.init(.{});
        h.update(ent.TAG_REKEY);
        for (0..8) |i| h.update(std.mem.asBytes(&self.state[4 + i]));
        h.update(self.buffer[0..32]);
        var d: [32]u8 = undefined;
        h.final(&d);
        for (0..8) |i| self.state[4 + i] = std.mem.readInt(u32, d[i * 4 ..][0..4], .little);
        self.state[12] = 0;
        self.state[13] +%= 1;
        @memset(&d, 0);
        self.blocks_since_rekey = 0;
    }

    /// Llenar bytes: caliente, sin EC.
    pub fn fillBytes(self: *ChaCha20Rng, out: []u8) void {
        var off: usize = 0;
        var rem = out.len;
        while (rem > 0) {
            if (self.pos == 64) {
                self.block();
                self.pos = 0;
            }
            const n = @min(64 - self.pos, rem);
            @memcpy(out[off .. off + n], self.buffer[self.pos .. self.pos + n]);
            self.pos += n;
            off += n;
            rem -= n;
        }
    }

    /// 32 bytes rápidos: caliente, sin EC.
    pub fn nextU256(self: *ChaCha20Rng, out: *[32]u8) void {
        self.fillBytes(out);
    }

    /// Escalar válido < N: caliente, sin EC (solo rechazo).
    pub fn generateScalar256(self: *ChaCha20Rng) Scalar256 {
        const N = [_]u8{
            0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
            0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE,
            0xBA, 0xAE, 0xDC, 0xE6, 0xAF, 0x48, 0xA0, 0x3B,
            0xBF, 0xD2, 0x5E, 0x8C, 0xD0, 0x36, 0x41, 0x41,
        };
        while (true) {
            var raw: [32]u8 = undefined;
            self.nextU256(&raw);
            var lt = false;
            var eq = true;
            for (0..32) |i| {
                if (eq) {
                    if (raw[i] < N[i]) {
                        lt = true;
                        eq = false;
                        break;
                    } else if (raw[i] > N[i]) {
                        eq = false;
                        break;
                    }
                }
            }
            if (lt or eq) {
                const s = Scalar256.fromBytes(&raw);
                @memset(&raw, 0);
                if (!s.isZero()) return s;
            } else {
                @memset(&raw, 0);
            }
        }
    }

    /// Reseed (camino frío): funde entropía en la clave. Sin EC.
    pub fn addEntropy(self: *ChaCha20Rng, entropy: []const u8) void {
        if (entropy.len == 0) return;
        var k = ent.Kdf.init(ent.TAG_EXTRA);
        for (0..8) |i| k.crudo("k", self.state[4 + i]);
        k.part("e", entropy);
        var d: [32]u8 = undefined;
        k.final(&d);
        for (0..8) |i| self.state[4 + i] = std.mem.readInt(u32, d[i * 4 ..][0..4], .little);
        @memset(&d, 0);
        self.pos = 64;
        self.blocks_since_rekey = 0;
    }
};

inline fn qr(a: *u32, b: *u32, c: *u32, d: *u32) void {
    a.* +%= b.*;
    d.* ^= a.*;
    d.* = std.math.rotl(u32, d.*, 16);
    c.* +%= d.*;
    b.* ^= c.*;
    b.* = std.math.rotl(u32, b.*, 12);
    a.* +%= b.*;
    d.* ^= a.*;
    d.* = std.math.rotl(u32, d.*, 8);
    c.* +%= d.*;
    b.* ^= c.*;
    b.* = std.math.rotl(u32, b.*, 7);
}

// ═══════════════════════════════════════════════════════════════════════════
// tests
// ═══════════════════════════════════════════════════════════════════════════

test "determinista con la misma semilla de texto y distinto con otra" {
    const a = ChaCha20Rng.init(.{ .manual_seed = "hola mundo" });
    const b = ChaCha20Rng.init(.{ .manual_seed = "hola mundo" });
    const c = ChaCha20Rng.init(.{ .manual_seed = "hola mundo!" });
    var sa: [32]u8 = undefined;
    var sb: [32]u8 = undefined;
    var sc: [32]u8 = undefined;
    var ra = a;
    var rb = b;
    var rc = c;
    ra.nextU256(&sa);
    rb.nextU256(&sb);
    rc.nextU256(&sc);
    try std.testing.expectEqualSlices(u8, &sa, &sb);
    try std.testing.expect(!std.mem.eql(u8, &sa, &sc));
}

test "semilla de texto arbitraria (unicode, espacios) no queda en cero" {
    const semillas = [_][]const u8{ "hola", "hola mundo", "ñ áéíóú", "🔑 llave", "0", "abc123" };
    var prev: [32]u8 = undefined;
    for (semillas, 0..) |s, i| {
        var rng = ChaCha20Rng.init(.{ .manual_seed = s });
        var out: [32]u8 = undefined;
        rng.nextU256(&out);
        try std.testing.expect(ent.pareceAleatorio(&out));
        if (i > 0) try std.testing.expect(!std.mem.eql(u8, &prev, &out));
        prev = out;
    }
}

test "hex unitario y sin ceros no colisionan con texto" {
    var r1 = ChaCha20Rng.init(.{ .manual_seed_hex = "01" });
    var r2 = ChaCha20Rng.init(.{ .manual_seed = "1" });
    var a: [32]u8 = undefined;
    var b: [32]u8 = undefined;
    r1.nextU256(&a);
    r2.nextU256(&b);
    // Mismo valor lógico, distinta rama de dominio: no deben coincidir.
    try std.testing.expect(!std.mem.eql(u8, &a, &b));
}

test "extra_entropy rompe el determinismo" {
    var r1 = ChaCha20Rng.init(.{ .manual_seed = "x" });
    var r2 = ChaCha20Rng.init(.{ .manual_seed = "x", .extra_entropy = "sal" });
    var a: [32]u8 = undefined;
    var b: [32]u8 = undefined;
    r1.nextU256(&a);
    r2.nextU256(&b);
    try std.testing.expect(!std.mem.eql(u8, &a, &b));
}

test "hilos distintos = flujos distintos; mismo hilo = igual" {
    var a = ChaCha20Rng.init(.{ .manual_seed = "s", .thread_id = 0 });
    var b = ChaCha20Rng.init(.{ .manual_seed = "s", .thread_id = 1 });
    var a2 = ChaCha20Rng.init(.{ .manual_seed = "s", .thread_id = 0 });
    var o1: [32]u8 = undefined;
    var o2: [32]u8 = undefined;
    var o3: [32]u8 = undefined;
    a.nextU256(&o1);
    b.nextU256(&o2);
    a2.nextU256(&o3);
    try std.testing.expectEqualSlices(u8, &o1, &o3);
    try std.testing.expect(!std.mem.eql(u8, &o1, &o2));
}

test "auto (sin semilla) no es cero y dos arranques difieren" {
    var r1 = ChaCha20Rng.init(.{});
    var r2 = ChaCha20Rng.init(.{});
    var a: [32]u8 = undefined;
    var b: [32]u8 = undefined;
    r1.nextU256(&a);
    r2.nextU256(&b);
    try std.testing.expect(ent.pareceAleatorio(&a));
    try std.testing.expect(!std.mem.eql(u8, &a, &b));
}

test "forward secrecy: tras re-clave el estado cambia y sigue bien" {
    var rng = ChaCha20Rng.init(.{ .manual_seed = "fs" });
    var antes = rng.state;
    var buf: [64]u8 = undefined;
    // Consumir más de REKEY_INTERVAL bloques para forzar el ratchet.
    var i: usize = 0;
    while (i <= REKEY_INTERVAL) : (i += 1) rng.fillBytes(&buf);
    try std.testing.expect(!std.mem.eql(u8, std.mem.asBytes(&antes), std.mem.asBytes(&rng.state)));
    var out: [32]u8 = undefined;
    rng.nextU256(&out);
    try std.testing.expect(ent.pareceAleatorio(&out));
    @memset(std.mem.asBytes(&antes), 0);
}

test "scalar siempre válido (1..N-1)" {
    var rng = ChaCha20Rng.init(.{ .manual_seed = "escalares" });
    for (0..64) |_| {
        const s = rng.generateScalar256();
        try std.testing.expect(!s.isZero());
    }
}
