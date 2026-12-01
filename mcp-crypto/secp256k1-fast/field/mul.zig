/// ═══════════════════════════════════════════════════════════════════════════
///  source/field/mul.zig — 256x256 Multiplication and Squaring
/// ═══════════════════════════════════════════════════════════════════════════
///
/// Nota de rendimiento: aquí hubo una versión en asm manual (MULX/ADCX) que
/// medía ~24 ns/op frente a ~13 ns/op de este código genérico (LLVM ya emite
/// MULX/ADCX cuando la CPU tiene bmi2+adx). Se eliminó por ser más lenta y no
/// aportar nada; el camino genérico es el único y el más rápido.
pub const MulResult = struct {
    low: [4]u64,
    high: [4]u64,
};

/// 256x256 -> 512 bit multiplication
pub inline fn mul(a: [4]u64, b: [4]u64) MulResult {
    return mulGeneric(a, b);
}

/// Generic 256x256 bit multiplication
pub inline fn mulGeneric(a: [4]u64, b: [4]u64) MulResult {
    var r0: u64 = 0;
    var r1: u64 = 0;
    var r2: u64 = 0;
    var r3: u64 = 0;
    var r4: u64 = 0;
    var r5: u64 = 0;
    var r6: u64 = 0;
    var r7: u64 = 0;

    var carry: u128 = 0;

    // Column 0
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[0]) * b[0]);
        r0 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }
    // Column 1
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[0]) * b[1]);
        sum += @as(u256, @as(u128, a[1]) * b[0]);
        r1 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }
    // Column 2
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[0]) * b[2]);
        sum += @as(u256, @as(u128, a[1]) * b[1]);
        sum += @as(u256, @as(u128, a[2]) * b[0]);
        r2 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }
    // Column 3
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[0]) * b[3]);
        sum += @as(u256, @as(u128, a[1]) * b[2]);
        sum += @as(u256, @as(u128, a[2]) * b[1]);
        sum += @as(u256, @as(u128, a[3]) * b[0]);
        r3 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }
    // Column 4
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[1]) * b[3]);
        sum += @as(u256, @as(u128, a[2]) * b[2]);
        sum += @as(u256, @as(u128, a[3]) * b[1]);
        r4 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }
    // Column 5
    {
        var sum: u256 = carry;
        sum += @as(u256, @as(u128, a[2]) * b[3]);
        sum += @as(u256, @as(u128, a[3]) * b[2]);
        r5 = @as(u64, @truncate(sum));
        carry = @as(u128, @truncate(sum >> 64));
    }
    // Column 6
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

/// Squaring operation (el cuadrado se implementa sobre la multiplicación
/// genérica; LLVM ya emite la secuencia óptima con la simetría).
pub inline fn sqr(a: [4]u64) MulResult {
    return sqrGeneric(a);
}

pub inline fn sqrGeneric(a: [4]u64) MulResult {
    return mulGeneric(a, a);
}
