const std = @import("std");

// ═══════════════════════════════════════════════════════════════════════════
//  source/hash/keccak256.zig — Keccak-256 (Ethereum Variant, 24-Round Unrolled)
// ═══════════════════════════════════════════════════════════════════════════

pub const HASH_BYTES: usize = 32;
pub const RATE_BYTES: usize = 136; // Rate for Keccak-256 (1088 bits)
pub const RATE_WORDS: usize = 17; // 136 / 8

const RC = [24]u64{
    0x0000000000000001, 0x0000000000008082, 0x800000000000808a, 0x8000000080008000,
    0x000000000000808b, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
    0x000000000000008a, 0x0000000000000088, 0x0000000080008009, 0x000000008000000a,
    0x000000008000808b, 0x800000000000008b, 0x8000000000008089, 0x8000000000008003,
    0x8000000000008002, 0x8000000000000080, 0x000000000000800a, 0x800000008000000a,
    0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
};

inline fn rotl(x: u64, comptime n: u6) u64 {
    return std.math.rotl(u64, x, n);
}

pub fn keccakF1600(s: *[25]u64) void {
    var bc0: u64 = undefined;
    var bc1: u64 = undefined;
    var bc2: u64 = undefined;
    var bc3: u64 = undefined;
    var bc4: u64 = undefined;
    var d0: u64 = undefined;
    var d1: u64 = undefined;
    var d2: u64 = undefined;
    var d3: u64 = undefined;
    var d4: u64 = undefined;
    var t: u64 = undefined;
    var last: u64 = undefined;

    for (0..24) |round| {
        // ── THETA ──
        bc0 = s[0] ^ s[5] ^ s[10] ^ s[15] ^ s[20];
        bc1 = s[1] ^ s[6] ^ s[11] ^ s[16] ^ s[21];
        bc2 = s[2] ^ s[7] ^ s[12] ^ s[17] ^ s[22];
        bc3 = s[3] ^ s[8] ^ s[13] ^ s[18] ^ s[23];
        bc4 = s[4] ^ s[9] ^ s[14] ^ s[19] ^ s[24];

        d0 = bc4 ^ rotl(bc1, 1);
        d1 = bc0 ^ rotl(bc2, 1);
        d2 = bc1 ^ rotl(bc3, 1);
        d3 = bc2 ^ rotl(bc4, 1);
        d4 = bc3 ^ rotl(bc0, 1);

        s[0] ^= d0;
        s[5] ^= d0;
        s[10] ^= d0;
        s[15] ^= d0;
        s[20] ^= d0;
        s[1] ^= d1;
        s[6] ^= d1;
        s[11] ^= d1;
        s[16] ^= d1;
        s[21] ^= d1;
        s[2] ^= d2;
        s[7] ^= d2;
        s[12] ^= d2;
        s[17] ^= d2;
        s[22] ^= d2;
        s[3] ^= d3;
        s[8] ^= d3;
        s[13] ^= d3;
        s[18] ^= d3;
        s[23] ^= d3;
        s[4] ^= d4;
        s[9] ^= d4;
        s[14] ^= d4;
        s[19] ^= d4;
        s[24] ^= d4;

        // ── RHO & PI ──
        last = s[1];
        t = s[10];
        s[10] = rotl(last, 1);
        last = t;
        t = s[7];
        s[7] = rotl(last, 3);
        last = t;
        t = s[11];
        s[11] = rotl(last, 6);
        last = t;
        t = s[17];
        s[17] = rotl(last, 10);
        last = t;
        t = s[18];
        s[18] = rotl(last, 15);
        last = t;
        t = s[3];
        s[3] = rotl(last, 21);
        last = t;
        t = s[5];
        s[5] = rotl(last, 28);
        last = t;
        t = s[16];
        s[16] = rotl(last, 36);
        last = t;
        t = s[8];
        s[8] = rotl(last, 45);
        last = t;
        t = s[21];
        s[21] = rotl(last, 55);
        last = t;
        t = s[24];
        s[24] = rotl(last, 2);
        last = t;
        t = s[4];
        s[4] = rotl(last, 14);
        last = t;
        t = s[15];
        s[15] = rotl(last, 27);
        last = t;
        t = s[23];
        s[23] = rotl(last, 41);
        last = t;
        t = s[19];
        s[19] = rotl(last, 56);
        last = t;
        t = s[13];
        s[13] = rotl(last, 8);
        last = t;
        t = s[12];
        s[12] = rotl(last, 25);
        last = t;
        t = s[2];
        s[2] = rotl(last, 43);
        last = t;
        t = s[20];
        s[20] = rotl(last, 62);
        last = t;
        t = s[14];
        s[14] = rotl(last, 18);
        last = t;
        t = s[22];
        s[22] = rotl(last, 39);
        last = t;
        t = s[9];
        s[9] = rotl(last, 61);
        last = t;
        t = s[6];
        s[6] = rotl(last, 20);
        last = t;
        s[1] = rotl(last, 44);

        // ── CHI ──
        bc0 = s[0];
        bc1 = s[1];
        bc2 = s[2];
        bc3 = s[3];
        bc4 = s[4];
        s[0] = bc0 ^ (~bc1 & bc2);
        s[1] = bc1 ^ (~bc2 & bc3);
        s[2] = bc2 ^ (~bc3 & bc4);
        s[3] = bc3 ^ (~bc4 & bc0);
        s[4] = bc4 ^ (~bc0 & bc1);

        bc0 = s[5];
        bc1 = s[6];
        bc2 = s[7];
        bc3 = s[8];
        bc4 = s[9];
        s[5] = bc0 ^ (~bc1 & bc2);
        s[6] = bc1 ^ (~bc2 & bc3);
        s[7] = bc2 ^ (~bc3 & bc4);
        s[8] = bc3 ^ (~bc4 & bc0);
        s[9] = bc4 ^ (~bc0 & bc1);

        bc0 = s[10];
        bc1 = s[11];
        bc2 = s[12];
        bc3 = s[13];
        bc4 = s[14];
        s[10] = bc0 ^ (~bc1 & bc2);
        s[11] = bc1 ^ (~bc2 & bc3);
        s[12] = bc2 ^ (~bc3 & bc4);
        s[13] = bc3 ^ (~bc4 & bc0);
        s[14] = bc4 ^ (~bc0 & bc1);

        bc0 = s[15];
        bc1 = s[16];
        bc2 = s[17];
        bc3 = s[18];
        bc4 = s[19];
        s[15] = bc0 ^ (~bc1 & bc2);
        s[16] = bc1 ^ (~bc2 & bc3);
        s[17] = bc2 ^ (~bc3 & bc4);
        s[18] = bc3 ^ (~bc4 & bc0);
        s[19] = bc4 ^ (~bc0 & bc1);

        bc0 = s[20];
        bc1 = s[21];
        bc2 = s[22];
        bc3 = s[23];
        bc4 = s[24];
        s[20] = bc0 ^ (~bc1 & bc2);
        s[21] = bc1 ^ (~bc2 & bc3);
        s[22] = bc2 ^ (~bc3 & bc4);
        s[23] = bc3 ^ (~bc4 & bc0);
        s[24] = bc4 ^ (~bc0 & bc1);

        // ── IOTA ──
        s[0] ^= RC[round];
    }
}

pub const Keccak256Context = struct {
    state: [25]u64,
    r: u32,

    pub fn init() Keccak256Context {
        return Keccak256Context{
            .state = @as([25]u64, @splat(0)),
            .r = 0,
        };
    }
};

pub fn update(ctx: *Keccak256Context, data: []const u8) void {
    if (data.len == 0) return;
    var r = ctx.r;
    var pos: usize = 0;
    var len = data.len;

    const s = &ctx.state;
    const s_bytes: *[200]u8 = @ptrCast(s);

    if (r > 0) {
        var take: u32 = @intCast(RATE_BYTES - r);
        if (take > len) take = @intCast(len);
        for (0..take) |i| {
            s_bytes[r + i] ^= data[i];
        }
        r += take;
        pos += take;
        len -= take;
        if (r == RATE_BYTES) {
            keccakF1600(s);
            r = 0;
        }
    }

    while (len >= RATE_BYTES) {
        for (0..RATE_WORDS) |i| {
            s[i] ^= std.mem.readInt(u64, data[pos + (i * 8) ..][0..8], .little);
        }
        keccakF1600(s);
        pos += RATE_BYTES;
        len -= RATE_BYTES;
    }

    if (len > 0) {
        for (0..len) |i| {
            s_bytes[i] ^= data[pos + i];
        }
        r = @intCast(len);
    }
    ctx.r = r;
}

pub fn final(ctx: *Keccak256Context, out: *[32]u8) void {
    const s = &ctx.state;
    const s_bytes: *[200]u8 = @ptrCast(s);
    const r = ctx.r;

    // Keccak padding: 0x01 ... 0x80
    s_bytes[r] ^= 0x01;
    s_bytes[135] ^= 0x80;

    keccakF1600(s);

    for (0..4) |i| {
        std.mem.writeInt(u64, out[i * 8 ..][0..8], s[i], .little);
    }
}

/// One-shot Keccak-256 calculation
pub fn hash(data: []const u8, out: *[32]u8) void {
    var ctx = Keccak256Context.init();
    update(&ctx, data);
    final(&ctx, out);
}
