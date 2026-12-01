const std = @import("std");

/// ═══════════════════════════════════════════════════════════════════════════
///  source/scalar/mulmod.zig — Wide Scalar Multiplication (256x256 -> 512 bits)
/// ═══════════════════════════════════════════════════════════════════════════
pub const WideMulResult = struct {
    low: [4]u64,
    high: [4]u64,
};

/// Full 256x256 -> 512 bit wide multiplication
pub inline fn mulWide(a: [4]u64, b: [4]u64) WideMulResult {
    var r0: u64 = 0;
    var r1: u64 = 0;
    var r2: u64 = 0;
    var r3: u64 = 0;
    var r4: u64 = 0;
    var r5: u64 = 0;
    var r6: u64 = 0;
    var r7: u64 = 0;

    var carry: u128 = 0;

    // 0
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[0]) * b[0]);
        r0 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }
    // 1
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[0]) * b[1]);
        sum += @as(u256, @as(u128, a[1]) * b[0]);
        r1 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }
    // 2
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[0]) * b[2]);
        sum += @as(u256, @as(u128, a[1]) * b[1]);
        sum += @as(u256, @as(u128, a[2]) * b[0]);
        r2 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }
    // 3
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[0]) * b[3]);
        sum += @as(u256, @as(u128, a[1]) * b[2]);
        sum += @as(u256, @as(u128, a[2]) * b[1]);
        sum += @as(u256, @as(u128, a[3]) * b[0]);
        r3 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }
    // 4
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[1]) * b[3]);
        sum += @as(u256, @as(u128, a[2]) * b[2]);
        sum += @as(u256, @as(u128, a[3]) * b[1]);
        r4 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }
    // 5
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[2]) * b[3]);
        sum += @as(u256, @as(u128, a[3]) * b[2]);
        r5 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }
    // 6
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[3]) * b[3]);
        r6 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }

    r7 = @as(u64, @truncate(carry));

    return .{
        .low = .{ r0, r1, r2, r3 },
        .high = .{ r4, r5, r6, r7 },
    };
}
