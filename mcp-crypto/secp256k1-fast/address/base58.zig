const std = @import("std");
const sha256 = @import("../hash/sha256.zig");

// ═══════════════════════════════════════════════════════════════════════════
//  source/address/base58.zig — Base58 & Base58Check (Bitcoin Encoding)
// ═══════════════════════════════════════════════════════════════════════════

const ALPHABET = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";

const BASE58_MAP: [256]i8 = initMap: {
    var map: [256]i8 = @splat(-1);
    for (ALPHABET, 0..) |c, i| {
        map[c] = @intCast(i);
    }
    break :initMap map;
};

pub const Error = error{
    PayloadTooLarge,
    BufferTooSmall,
    OutputBufferTooSmall,
    InvalidCharacter,
    InvalidChecksum,
    InvalidLength,
};

/// Encodes raw payload + 4-byte double SHA-256 checksum to Base58 ASCII in out_buf.
/// Returns the slice of out_buf containing the encoded Base58 string.
pub fn checkEncode(payload: []const u8, out_buf: []u8) Error![]u8 {
    if (payload.len > 256) return error.PayloadTooLarge;

    // 1. Calculate double-SHA256 checksum
    var hash1: [32]u8 = undefined;
    var hash2: [32]u8 = undefined;
    sha256.hash(payload, &hash1);
    sha256.hash(&hash1, &hash2);

    // 2. Combine payload + 4 bytes of checksum
    var full_buf: [260]u8 = undefined;
    const full_len = payload.len + 4;
    @memcpy(full_buf[0..payload.len], payload);
    @memcpy(full_buf[payload.len..full_len], hash2[0..4]);

    // 3. Base58 Encode full_buf
    return encode(full_buf[0..full_len], out_buf);
}

/// Encodes raw bytes to Base58 ASCII in out_buf.
pub fn encode(src: []const u8, out_buf: []u8) Error![]u8 {
    if (src.len == 0) return out_buf[0..0];

    // Count leading zeros
    var zeros: usize = 0;
    while (zeros < src.len and src[zeros] == 0) {
        zeros += 1;
    }

    // Base256 -> Base58 conversion buffer
    var b58_buf: [512]u8 = @splat(0);
    const size = ((src.len - zeros) * 138) / 100 + 1;
    if (size > b58_buf.len) return error.BufferTooSmall;

    var length: usize = 0;
    var pbegin = zeros;
    while (pbegin < src.len) : (pbegin += 1) {
        var carry: u32 = src[pbegin];
        var i: usize = 0;
        var it: isize = @as(isize, @intCast(size)) - 1;

        while ((carry != 0 or i < length) and it >= 0) {
            carry += @as(u32, b58_buf[@intCast(it)]) * 256;
            b58_buf[@intCast(it)] = @intCast(carry % 58);
            carry /= 58;
            it -= 1;
            i += 1;
        }
        length = i;
    }

    var it2 = size - length;
    while (it2 < size and b58_buf[it2] == 0) {
        it2 += 1;
    }

    const total_len = zeros + (size - it2);
    if (out_buf.len < total_len) return error.OutputBufferTooSmall;

    // Fill leading '1's
    for (0..zeros) |i| {
        out_buf[i] = '1';
    }

    var out_pos = zeros;
    while (it2 < size) : (it2 += 1) {
        out_buf[out_pos] = ALPHABET[b58_buf[it2]];
        out_pos += 1;
    }

    return out_buf[0..total_len];
}

/// Decodes raw Base58 ASCII into bytes in out_buf.
pub fn decode(src: []const u8, out_buf: []u8) Error![]u8 {
    if (src.len == 0) return out_buf[0..0];

    // Count leading '1's
    var zeros: usize = 0;
    while (zeros < src.len and src[zeros] == '1') {
        zeros += 1;
    }

    var b256_buf: [512]u8 = @splat(0);
    const size = ((src.len - zeros) * 733) / 1000 + 1;
    if (size > b256_buf.len) return error.BufferTooSmall;

    var length: usize = 0;
    for (src[zeros..]) |c| {
        const val = BASE58_MAP[c];
        if (val < 0) return error.InvalidCharacter;

        var carry: u32 = @intCast(val);
        var i: usize = 0;
        var it: isize = @as(isize, @intCast(size)) - 1;

        while ((carry != 0 or i < length) and it >= 0) {
            carry += @as(u32, b256_buf[@intCast(it)]) * 58;
            b256_buf[@intCast(it)] = @intCast(carry % 256);
            carry /= 256;
            it -= 1;
            i += 1;
        }
        length = i;
    }

    var it2 = size - length;
    while (it2 < size and b256_buf[it2] == 0) {
        it2 += 1;
    }

    const total_len = zeros + (size - it2);
    if (out_buf.len < total_len) return error.OutputBufferTooSmall;

    for (0..zeros) |i| {
        out_buf[i] = 0;
    }

    @memcpy(out_buf[zeros..total_len], b256_buf[it2..size]);
    return out_buf[0..total_len];
}

/// Decodes Base58Check string and verifies 4-byte double-SHA256 checksum.
/// Returns slice of out_buf containing the payload without checksum.
pub fn checkDecode(src: []const u8, out_buf: []u8) Error![]u8 {
    var raw_buf: [512]u8 = undefined;
    const decoded = try decode(src, &raw_buf);

    if (decoded.len < 4) return error.InvalidLength;

    const payload_len = decoded.len - 4;
    const payload = decoded[0..payload_len];
    const checksum = decoded[payload_len..];

    var hash1: [32]u8 = undefined;
    var hash2: [32]u8 = undefined;
    sha256.hash(payload, &hash1);
    sha256.hash(&hash1, &hash2);

    if (!std.mem.eql(u8, checksum, hash2[0..4])) {
        return error.InvalidChecksum;
    }

    if (out_buf.len < payload_len) return error.OutputBufferTooSmall;
    @memcpy(out_buf[0..payload_len], payload);
    return out_buf[0..payload_len];
}
