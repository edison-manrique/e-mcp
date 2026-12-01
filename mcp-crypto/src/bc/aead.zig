const std = @import("std");
const aead_std = std.crypto.aead.chacha_poly;
const chacha = std.crypto.stream.chacha;
const Poly1305 = std.crypto.onetimeauth.Poly1305;

pub const KEY_BYTES: usize = 32;
pub const NONCE_BYTES: usize = 12;
pub const XNONCE_BYTES: usize = 24;
pub const TAG_BYTES: usize = 16;

pub const Algoritmo = enum {
    xchacha20poly1305,
    chacha20poly1305,
    xchacha20,
    chacha20,
};

pub fn parseAlgoritmo(s: []const u8) ?Algoritmo {
    if (std.mem.eql(u8, s, "xchacha20poly1305")) return .xchacha20poly1305;
    if (std.mem.eql(u8, s, "chacha20poly1305")) return .chacha20poly1305;
    if (std.mem.eql(u8, s, "xchacha20")) return .xchacha20;
    if (std.mem.eql(u8, s, "chacha20")) return .chacha20;
    return null;
}

pub fn nombreAlgoritmo(a: Algoritmo) []const u8 {
    return switch (a) {
        .xchacha20poly1305 => "xchacha20poly1305",
        .chacha20poly1305 => "chacha20poly1305",
        .xchacha20 => "xchacha20",
        .chacha20 => "chacha20",
    };
}

pub fn esX(a: Algoritmo) bool {
    return a == .xchacha20poly1305 or a == .xchacha20;
}

pub fn esAead(a: Algoritmo) bool {
    return a == .xchacha20poly1305 or a == .chacha20poly1305;
}

pub fn chacha20poly1305_encrypt(
    key: *const [KEY_BYTES]u8,
    nonce: *const [NONCE_BYTES]u8,
    aad: []const u8,
    pt: []const u8,
    ct: []u8,
    tag: *[TAG_BYTES]u8,
) !void {
    if (ct.len != pt.len) return error.LongitudInvalida;
    aead_std.ChaCha20Poly1305.encrypt(ct, tag, pt, aad, nonce.*, key.*);
}

pub fn chacha20poly1305_decrypt(
    key: *const [KEY_BYTES]u8,
    nonce: *const [NONCE_BYTES]u8,
    aad: []const u8,
    ct: []const u8,
    tag: *const [TAG_BYTES]u8,
    pt: []u8,
) !bool {
    if (pt.len != ct.len) return error.LongitudInvalida;
    aead_std.ChaCha20Poly1305.decrypt(pt, ct, tag.*, aad, nonce.*, key.*) catch return false;
    return true;
}

pub fn xchacha20poly1305_encrypt(
    key: *const [KEY_BYTES]u8,
    nonce: *const [XNONCE_BYTES]u8,
    aad: []const u8,
    pt: []const u8,
    ct: []u8,
    tag: *[TAG_BYTES]u8,
) !void {
    if (ct.len != pt.len) return error.LongitudInvalida;
    aead_std.XChaCha20Poly1305.encrypt(ct, tag, pt, aad, nonce.*, key.*);
}

pub fn xchacha20poly1305_decrypt(
    key: *const [KEY_BYTES]u8,
    nonce: *const [XNONCE_BYTES]u8,
    aad: []const u8,
    ct: []const u8,
    tag: *const [TAG_BYTES]u8,
    pt: []u8,
) !bool {
    if (pt.len != ct.len) return error.LongitudInvalida;
    aead_std.XChaCha20Poly1305.decrypt(pt, ct, tag.*, aad, nonce.*, key.*) catch return false;
    return true;
}

pub fn chacha20_xor(
    key: *const [KEY_BYTES]u8,
    nonce: *const [NONCE_BYTES]u8,
    counter: u32,
    in: []const u8,
    out: []u8,
) !void {
    if (out.len != in.len) return error.LongitudInvalida;
    chacha.ChaCha20IETF.xor(out, in, counter, key.*, nonce.*);
}

pub fn xchacha20_xor(
    key: *const [KEY_BYTES]u8,
    nonce: *const [XNONCE_BYTES]u8,
    counter: u32,
    in: []const u8,
    out: []u8,
) !void {
    if (out.len != in.len) return error.LongitudInvalida;
    chacha.XChaCha20IETF.xor(out, in, counter, key.*, nonce.*);
}

pub fn poly1305_mac(key: *const [KEY_BYTES]u8, msg: []const u8) [TAG_BYTES]u8 {
    var tag: [TAG_BYTES]u8 = undefined;
    Poly1305.create(&tag, msg, key);
    return tag;
}
