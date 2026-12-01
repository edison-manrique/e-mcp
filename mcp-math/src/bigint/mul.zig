const std = @import("std");
const builtin = @import("builtin");

/// ═══════════════════════════════════════════════════════════════════════════
///  source/field/mul.zig — 256x256 Multiplication and Squaring
/// ═══════════════════════════════════════════════════════════════════════════
const has_bmi2 = builtin.cpu.arch == .x86_64 and
    builtin.abi != .msvc and
    std.Target.x86.featureSetHas(builtin.cpu.features, .bmi2);

pub const MulResult = struct {
    low: [4]u64,
    high: [4]u64,
};

/// 256x256 -> 512 bit multiplication
pub inline fn mul(a: [4]u64, b: [4]u64) MulResult {
    if (@inComptime() or !has_bmi2) {
        return mulGeneric(a, b);
    }
    return mulAsm(a, b);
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

/// Assembly-optimized 256x256 multiplication using BMI2 MULX
pub noinline fn mulAsm(a: [4]u64, b: [4]u64) MulResult {
    if (@inComptime() or comptime !has_bmi2) {
        return mulGeneric(a, b);
    }

    var r: [8]u64 = undefined;

    asm volatile (
        \\xorq %%r8, %%r8
        \\xorq %%r9, %%r9
        \\xorq %%r10, %%r10
        \\xorq %%r11, %%r11
        \\xorq %%r12, %%r12
        \\xorq %%r13, %%r13
        \\xorq %%r14, %%r14
        \\xorq %%r15, %%r15
        \\
        \\// Column 0
        \\movq 0(%[a]), %%rdx
        \\mulxq 0(%[b]), %%r8, %%r9
        \\
        \\// Column 1
        \\mulxq 8(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r9
        \\adcq %%rbx, %%r10
        \\
        \\movq 8(%[a]), %%rdx
        \\mulxq 0(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r9
        \\adcq %%rbx, %%r10
        \\adcq $0, %%r11
        \\
        \\// Column 2
        \\movq 0(%[a]), %%rdx
        \\mulxq 16(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r10
        \\adcq %%rbx, %%r11
        \\adcq $0, %%r12
        \\
        \\movq 8(%[a]), %%rdx
        \\mulxq 8(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r10
        \\adcq %%rbx, %%r11
        \\adcq $0, %%r12
        \\
        \\movq 16(%[a]), %%rdx
        \\mulxq 0(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r10
        \\adcq %%rbx, %%r11
        \\adcq $0, %%r12
        \\
        \\// Column 3
        \\movq 0(%[a]), %%rdx
        \\mulxq 24(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r11
        \\adcq %%rbx, %%r12
        \\adcq $0, %%r13
        \\
        \\movq 8(%[a]), %%rdx
        \\mulxq 16(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r11
        \\adcq %%rbx, %%r12
        \\adcq $0, %%r13
        \\
        \\movq 16(%[a]), %%rdx
        \\mulxq 8(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r11
        \\adcq %%rbx, %%r12
        \\adcq $0, %%r13
        \\
        \\movq 24(%[a]), %%rdx
        \\mulxq 0(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r11
        \\adcq %%rbx, %%r12
        \\adcq $0, %%r13
        \\
        \\// Column 4
        \\movq 8(%[a]), %%rdx
        \\mulxq 24(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r12
        \\adcq %%rbx, %%r13
        \\adcq $0, %%r14
        \\
        \\movq 16(%[a]), %%rdx
        \\mulxq 16(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r12
        \\adcq %%rbx, %%r13
        \\adcq $0, %%r14
        \\
        \\movq 24(%[a]), %%rdx
        \\mulxq 8(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r12
        \\adcq %%rbx, %%r13
        \\adcq $0, %%r14
        \\
        \\// Column 5
        \\movq 16(%[a]), %%rdx
        \\mulxq 24(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r13
        \\adcq %%rbx, %%r14
        \\adcq $0, %%r15
        \\
        \\movq 24(%[a]), %%rdx
        \\mulxq 16(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r13
        \\adcq %%rbx, %%r14
        \\adcq $0, %%r15
        \\
        \\// Column 6
        \\movq 24(%[a]), %%rdx
        \\mulxq 24(%[b]), %%rax, %%rbx
        \\addq %%rax, %%r14
        \\adcq %%rbx, %%r15
        \\
        \\// Store results
        \\movq %%r8, 0(%[res])
        \\movq %%r9, 8(%[res])
        \\movq %%r10, 16(%[res])
        \\movq %%r11, 24(%[res])
        \\movq %%r12, 32(%[res])
        \\movq %%r13, 40(%[res])
        \\movq %%r14, 48(%[res])
        \\movq %%r15, 56(%[res])
        :
        : [a] "r" (&a),
          [b] "r" (&b),
          [res] "r" (&r),
        : .{ .rax = true, .rbx = true, .rdx = true, .r8 = true, .r9 = true, .r10 = true, .r11 = true, .r12 = true, .r13 = true, .r14 = true, .r15 = true, .memory = true, .cc = true });

    return .{
        .low = .{ r[0], r[1], r[2], r[3] },
        .high = .{ r[4], r[5], r[6], r[7] },
    };
}

/// Squaring operation
pub inline fn sqr(a: [4]u64) MulResult {
    if (@inComptime() or !has_bmi2) {
        return sqrGeneric(a);
    }
    return sqrAsm(a);
}

pub inline fn sqrGeneric(a: [4]u64) MulResult {
    return mulGeneric(a, a);
}

pub noinline fn sqrAsm(a: [4]u64) MulResult {
    if (@inComptime() or comptime !has_bmi2) {
        return sqrGeneric(a);
    }
    var r: [8]u64 = undefined;
    asm volatile (
        \\xorq %%r8, %%r8
        \\xorq %%r9, %%r9
        \\xorq %%r10, %%r10
        \\xorq %%r11, %%r11
        \\xorq %%rcx, %%rcx
        \\xorq %%rsi, %%rsi
        \\xorq %%rdi, %%rdi
        \\
        \\movq 0(%[a]), %%rdx
        \\mulxq 8(%[a]), %%r8, %%r9
        \\mulxq 16(%[a]), %%rax, %%rbx
        \\addq %%rax, %%r9
        \\adcq %%rbx, %%r10
        \\mulxq 24(%[a]), %%rax, %%rbx
        \\addq %%rax, %%r10
        \\adcq %%rbx, %%r11
        \\adcq $0, %%rcx
        \\
        \\movq 8(%[a]), %%rdx
        \\mulxq 16(%[a]), %%rax, %%rbx
        \\addq %%rax, %%r10
        \\adcq %%rbx, %%r11
        \\adcq $0, %%rcx
        \\mulxq 24(%[a]), %%rax, %%rbx
        \\addq %%rax, %%r11
        \\adcq %%rbx, %%rcx
        \\adcq $0, %%rsi
        \\
        \\movq 16(%[a]), %%rdx
        \\mulxq 24(%[a]), %%rax, %%rbx
        \\addq %%rax, %%rcx
        \\adcq %%rbx, %%rsi
        \\adcq $0, %%rdi
        \\
        \\shldq $1, %%rsi, %%rdi
        \\shldq $1, %%rcx, %%rsi
        \\shldq $1, %%r11, %%rcx
        \\shldq $1, %%r10, %%r11
        \\shldq $1, %%r9, %%r10
        \\shldq $1, %%r8, %%r9
        \\shlq $1, %%r8
        \\
        \\movq 0(%[a]), %%rdx
        \\mulxq %%rdx, %%rax, %%rbx
        \\movq %%rax, 0(%[res])
        \\addq %%rbx, %%r8
        \\adcq $0, %%r9
        \\adcq $0, %%r10
        \\adcq $0, %%r11
        \\adcq $0, %%rcx
        \\adcq $0, %%rsi
        \\adcq $0, %%rdi
        \\
        \\movq 8(%[a]), %%rdx
        \\mulxq %%rdx, %%rax, %%rbx
        \\addq %%rax, %%r9
        \\adcq %%rbx, %%r10
        \\adcq $0, %%r11
        \\adcq $0, %%rcx
        \\adcq $0, %%rsi
        \\adcq $0, %%rdi
        \\
        \\movq 16(%[a]), %%rdx
        \\mulxq %%rdx, %%rax, %%rbx
        \\addq %%rax, %%r11
        \\adcq %%rbx, %%rcx
        \\adcq $0, %%rsi
        \\adcq $0, %%rdi
        \\
        \\movq 24(%[a]), %%rdx
        \\mulxq %%rdx, %%rax, %%rbx
        \\addq %%rax, %%rsi
        \\adcq %%rbx, %%rdi
        \\
        \\movq %%r8, 8(%[res])
        \\movq %%r9, 16(%[res])
        \\movq %%r10, 24(%[res])
        \\movq %%r11, 32(%[res])
        \\movq %%rcx, 40(%[res])
        \\movq %%rsi, 48(%[res])
        \\movq %%rdi, 56(%[res])
        :
        : [a] "r" (&a),
          [res] "r" (&r),
        : .{ .rax = true, .rbx = true, .rcx = true, .rdx = true, .rsi = true, .rdi = true, .r8 = true, .r9 = true, .r10 = true, .r11 = true, .memory = true, .cc = true });
    return .{
        .low = .{ r[0], r[1], r[2], r[3] },
        .high = .{ r[4], r[5], r[6], r[7] },
    };
}
