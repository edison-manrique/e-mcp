const std = @import("std");

// ═══════════════════════════════════════════════════════════════════════════
//  source/address/bech32.zig — Bech32 / Bech32m (BIP-173 / BIP-350)
// ═══════════════════════════════════════════════════════════════════════════

pub const BECH32_CONST: u32 = 1;
pub const BECH32M_CONST: u32 = 0x2bc830a3;

const CHARSET = "qpzry9x8gf2tvdw0s3jn54khce6mua7l";

const GEN = [5]u32{
    0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3,
};

fn polymod(values: []const u8) u32 {
    var chk: u32 = 1;
    for (values) |v| {
        const top = chk >> 25;
        chk = ((chk & 0x1ffffff) << 5) ^ @as(u32, v);
        for (0..5) |i| {
            if ((top >> @intCast(i)) & 1 == 1) {
                chk ^= GEN[i];
            }
        }
    }
    return chk;
}

pub fn convertBits(src: []const u8, from_bits: u5, to_bits: u5, pad: bool, out_buf: []u8) !usize {
    const maxv: u32 = (@as(u32, 1) << to_bits) - 1;
    var acc: u32 = 0;
    var bits: u5 = 0;
    var out_len: usize = 0;

    for (src) |v| {
        const val: u32 = v;
        if ((val >> from_bits) != 0) return error.InvalidValue;
        acc = (acc << from_bits) | val;
        bits += from_bits;

        while (bits >= to_bits) {
            bits -= to_bits;
            if (out_len >= out_buf.len) return error.BufferTooSmall;
            out_buf[out_len] = @intCast((acc >> bits) & maxv);
            out_len += 1;
        }
    }

    if (pad) {
        if (bits > 0) {
            if (out_len >= out_buf.len) return error.BufferTooSmall;
            out_buf[out_len] = @intCast((acc << (to_bits - bits)) & maxv);
            out_len += 1;
        }
    } else if (bits >= from_bits or ((acc << (to_bits - bits)) & maxv) != 0) {
        return error.InvalidPadding;
    }

    return out_len;
}

pub fn encode(hrp: []const u8, data_5bit: []const u8, enc_const: u32, out_buf: []u8) ![]u8 {
    const total_len = hrp.len + 1 + data_5bit.len + 6;
    if (out_buf.len < total_len) return error.OutputBufferTooSmall;

    // Polymod input buffer
    var poly_buf: [512]u8 = undefined;
    var poly_len: usize = 0;

    // HRP expand
    for (hrp) |c| {
        poly_buf[poly_len] = c >> 5;
        poly_len += 1;
    }
    poly_buf[poly_len] = 0;
    poly_len += 1;
    for (hrp) |c| {
        poly_buf[poly_len] = c & 31;
        poly_len += 1;
    }

    // Data
    @memcpy(poly_buf[poly_len..][0..data_5bit.len], data_5bit);
    poly_len += data_5bit.len;

    // 6 zero bytes for checksum
    @memset(poly_buf[poly_len..][0..6], 0);
    poly_len += 6;

    const mod = polymod(poly_buf[0..poly_len]) ^ enc_const;

    // Output string: hrp + "1" + data_charset + checksum_charset
    @memcpy(out_buf[0..hrp.len], hrp);
    out_buf[hrp.len] = '1';

    var out_pos = hrp.len + 1;
    for (data_5bit) |b| {
        out_buf[out_pos] = CHARSET[b];
        out_pos += 1;
    }

    for (0..6) |i| {
        const shift: u5 = @intCast(5 * (5 - i));
        const idx: usize = @intCast((mod >> shift) & 31);
        out_buf[out_pos] = CHARSET[idx];
        out_pos += 1;
    }

    return out_buf[0..total_len];
}
