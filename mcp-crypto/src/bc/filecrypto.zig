const std = @import("std");
const Io = std.Io;
const aead = @import("aead.zig");

pub const MAGIC = "MCPC";

pub const ResultadoCifrado = struct {
    algoritmo: []const u8,
    ruta: []const u8,
    salida: []const u8,
    clave: [32]u8,
    nonce: [24]u8,
    nonce_len: usize,
    bytes: u64,
    bytes_archivo: u64,
    hilos: usize,
    paralelo: bool,
    tag: ?[16]u8,
};

pub const ResultadoDescifrado = struct {
    algoritmo: []const u8,
    ruta: []const u8,
    salida: ?[]const u8,
    valido: ?bool,
    nonce: [24]u8,
    nonce_len: usize,
    bytes: u64,
    bytes_archivo: u64,
    hilos: usize,
    paralelo: bool,
};

pub fn salidaPorDefecto(alloc: std.mem.Allocator, ruta: []const u8, cifrando: bool) ![]u8 {
    if (cifrando) {
        return try std.fmt.allocPrint(alloc, "{s}.enc", .{ruta});
    }
    if (std.mem.endsWith(u8, ruta, ".enc") and ruta.len > 4) {
        return try alloc.dupe(u8, ruta[0 .. ruta.len - 4]);
    }
    return try std.fmt.allocPrint(alloc, "{s}.dec", .{ruta});
}

fn algoCode(a: aead.Algoritmo) u8 {
    return switch (a) {
        .xchacha20poly1305 => 1,
        .chacha20poly1305 => 2,
        .xchacha20 => 3,
        .chacha20 => 4,
    };
}

fn codeToAlgo(c: u8) ?aead.Algoritmo {
    return switch (c) {
        1 => .xchacha20poly1305,
        2 => .chacha20poly1305,
        3 => .xchacha20,
        4 => .chacha20,
        else => null,
    };
}

pub fn cifrarArchivo(
    io: Io,
    alloc: std.mem.Allocator,
    ruta: []const u8,
    salida: []const u8,
    algo: aead.Algoritmo,
    key: *const [32]u8,
    nonce_slice: []const u8,
    aad: []const u8,
    hilos: usize,
) !ResultadoCifrado {
    _ = hilos;
    const pt = try Io.Dir.cwd().readFileAlloc(io, ruta, alloc, .limited(256 * 1024 * 1024));
    defer alloc.free(pt);

    const ct = try alloc.alloc(u8, pt.len);
    defer alloc.free(ct);

    var tag: [16]u8 = undefined;
    var nonce_buf: [24]u8 = @splat(0);
    @memcpy(nonce_buf[0..nonce_slice.len], nonce_slice);

    if (aead.esX(algo)) {
        if (nonce_slice.len != 24) return error.LongitudInvalida;
        const n24: *const [24]u8 = nonce_buf[0..24];
        if (aead.esAead(algo)) {
            try aead.xchacha20poly1305_encrypt(key, n24, aad, pt, ct, &tag);
        } else {
            try aead.xchacha20_xor(key, n24, 0, pt, ct);
        }
    } else {
        if (nonce_slice.len != 12) return error.LongitudInvalida;
        const n12: *const [12]u8 = nonce_buf[0..12];
        if (aead.esAead(algo)) {
            try aead.chacha20poly1305_encrypt(key, n12, aad, pt, ct, &tag);
        } else {
            try aead.chacha20_xor(key, n12, 0, pt, ct);
        }
    }

    const header_len = 5 + nonce_slice.len;
    const tag_len: usize = if (aead.esAead(algo)) 16 else 0;
    const total_len = header_len + ct.len + tag_len;
    const out_buf = try alloc.alloc(u8, total_len);
    defer alloc.free(out_buf);

    @memcpy(out_buf[0..4], MAGIC);
    out_buf[4] = algoCode(algo);
    @memcpy(out_buf[5..header_len], nonce_slice);
    @memcpy(out_buf[header_len .. header_len + ct.len], ct);
    if (aead.esAead(algo)) {
        @memcpy(out_buf[header_len + ct.len ..], &tag);
    }

    try Io.Dir.cwd().writeFile(io, .{ .sub_path = salida, .data = out_buf });

    return .{
        .algoritmo = aead.nombreAlgoritmo(algo),
        .ruta = ruta,
        .salida = salida,
        .clave = key.*,
        .nonce = nonce_buf,
        .nonce_len = nonce_slice.len,
        .bytes = pt.len,
        .bytes_archivo = total_len,
        .hilos = 1,
        .paralelo = false,
        .tag = if (aead.esAead(algo)) tag else null,
    };
}

pub fn descifrarArchivo(
    io: Io,
    alloc: std.mem.Allocator,
    ruta: []const u8,
    salida: []const u8,
    key: *const [32]u8,
    algo_esp: ?aead.Algoritmo,
    nonce_esp: ?[]const u8,
    aad: []const u8,
    hilos: usize,
) !ResultadoDescifrado {
    _ = hilos;
    const raw = try Io.Dir.cwd().readFileAlloc(io, ruta, alloc, .limited(256 * 1024 * 1024));
    defer alloc.free(raw);

    if (raw.len < 5 or !std.mem.eql(u8, raw[0..4], MAGIC)) return error.ContenedorInvalido;
    const algo = codeToAlgo(raw[4]) orelse return error.AlgoritmoInvalido;
    if (algo_esp) |ae| {
        if (ae != algo) return error.AlgoritmoInvalido;
    }

    const nonce_len: usize = if (aead.esX(algo)) 24 else 12;
    const tag_len: usize = if (aead.esAead(algo)) 16 else 0;
    const header_len = 5 + nonce_len;
    if (raw.len < header_len + tag_len) return error.ContenedorInvalido;

    var nonce_buf: [24]u8 = @splat(0);
    @memcpy(nonce_buf[0..nonce_len], raw[5..header_len]);
    if (nonce_esp) |ne| {
        if (ne.len < nonce_len or !std.mem.eql(u8, ne[0..nonce_len], nonce_buf[0..nonce_len])) {
            return error.NonceInvalido;
        }
    }

    const ct = raw[header_len .. raw.len - tag_len];
    const pt = try alloc.alloc(u8, ct.len);
    defer alloc.free(pt);

    var valido: ?bool = null;
    if (aead.esAead(algo)) {
        const tag: *const [16]u8 = raw[raw.len - 16 ..][0..16];
        const ok = if (aead.esX(algo))
            try aead.xchacha20poly1305_decrypt(key, nonce_buf[0..24], aad, ct, tag, pt)
        else
            try aead.chacha20poly1305_decrypt(key, nonce_buf[0..12], aad, ct, tag, pt);
        valido = ok;
        if (!ok) {
            return .{
                .algoritmo = aead.nombreAlgoritmo(algo),
                .ruta = ruta,
                .salida = null,
                .valido = false,
                .nonce = nonce_buf,
                .nonce_len = nonce_len,
                .bytes = 0,
                .bytes_archivo = raw.len,
                .hilos = 1,
                .paralelo = false,
            };
        }
    } else {
        if (aead.esX(algo)) {
            try aead.xchacha20_xor(key, nonce_buf[0..24], 0, ct, pt);
        } else {
            try aead.chacha20_xor(key, nonce_buf[0..12], 0, ct, pt);
        }
    }

    try Io.Dir.cwd().writeFile(io, .{ .sub_path = salida, .data = pt });

    return .{
        .algoritmo = aead.nombreAlgoritmo(algo),
        .ruta = ruta,
        .salida = salida,
        .valido = valido,
        .nonce = nonce_buf,
        .nonce_len = nonce_len,
        .bytes = pt.len,
        .bytes_archivo = raw.len,
        .hilos = 1,
        .paralelo = false,
    };
}
