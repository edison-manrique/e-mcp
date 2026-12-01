const std = @import("std");

pub const Big = std.math.big.int.Managed;
pub const MAX_STR: usize = 8192;
pub const MAX_BITS: usize = 16384;

pub fn parse(alloc: std.mem.Allocator, raw: []const u8) !Big {
    const s = std.mem.trim(u8, raw, " \t\r\n");
    if (s.len == 0 or s.len > MAX_STR) return error.Invalid;

    var neg = false;
    var rest = s;
    if (rest[0] == '-') {
        neg = true;
        rest = rest[1..];
    } else if (rest[0] == '+') {
        rest = rest[1..];
    }
    if (rest.len == 0) return error.Invalid;

    var base: u8 = 10;
    if (rest.len >= 2 and rest[0] == '0' and (rest[1] == 'x' or rest[1] == 'X')) {
        base = 16;
        rest = rest[2..];
        if (rest.len == 0) return error.Invalid;
    }

    var res = try Big.init(alloc);
    errdefer res.deinit();
    res.setString(base, rest) catch return error.Invalid;
    if (neg and !res.eqlZero()) res.negate();
    if (res.bitCountAbs() > MAX_BITS) return error.TooBig;
    return res;
}

pub fn toDec(alloc: std.mem.Allocator, x: *const Big) ![]u8 {
    var t = x.*;
    return try t.toString(alloc, 10, .lower);
}

pub fn toHex(alloc: std.mem.Allocator, x: *const Big) ![]u8 {
    var t = x.*;
    const raw = try t.toString(alloc, 16, .lower);
    defer alloc.free(raw);
    if (raw.len > 0 and raw[0] == '-') {
        return try std.fmt.allocPrint(alloc, "-0x{s}", .{raw[1..]});
    }
    return try std.fmt.allocPrint(alloc, "0x{s}", .{raw});
}

pub fn add(alloc: std.mem.Allocator, a: *const Big, b: *const Big) !Big {
    var r = try Big.init(alloc);
    errdefer r.deinit();
    var x = a.*;
    var y = b.*;
    try r.add(&x, &y);
    return r;
}

pub fn sub(alloc: std.mem.Allocator, a: *const Big, b: *const Big) !Big {
    var r = try Big.init(alloc);
    errdefer r.deinit();
    var x = a.*;
    var y = b.*;
    try r.sub(&x, &y);
    return r;
}

pub fn mul(alloc: std.mem.Allocator, a: *const Big, b: *const Big) !Big {
    var r = try Big.init(alloc);
    errdefer r.deinit();
    var x = a.*;
    var y = b.*;
    try r.mul(&x, &y);
    if (r.bitCountAbs() > MAX_BITS * 2) return error.TooBig;
    return r;
}

pub const DivResult = struct {
    q: Big,
    r: Big,
};

pub fn divTrunc(alloc: std.mem.Allocator, a: *const Big, b: *const Big) !DivResult {
    if (b.eqlZero()) return error.DivZero;
    var q = try Big.init(alloc);
    errdefer q.deinit();
    var rem = try Big.init(alloc);
    errdefer rem.deinit();
    var x = a.*;
    var y = b.*;
    try q.divTrunc(&rem, &x, &y);
    return .{ .q = q, .r = rem };
}

pub fn modPos(alloc: std.mem.Allocator, a: *const Big, m: *const Big) !Big {
    if (m.eqlZero()) return error.DivZero;
    var q = try Big.init(alloc);
    defer q.deinit();
    var rem = try Big.init(alloc);
    errdefer rem.deinit();
    var x = a.*;
    var y = m.*;
    if (!y.isPositive()) y.abs();
    try q.divFloor(&rem, &x, &y);
    if (!rem.isPositive() and !rem.eqlZero()) {
        const fixed = try add(alloc, &rem, &y);
        rem.deinit();
        return fixed;
    }
    return rem;
}

pub fn powU32(alloc: std.mem.Allocator, a: *const Big, e: u32) !Big {
    if (e > 100_000) return error.TooBig;
    var r = try Big.init(alloc);
    errdefer r.deinit();
    var base = try a.clone();
    defer base.deinit();
    try r.pow(&base, e);
    if (r.bitCountAbs() > MAX_BITS) return error.TooBig;
    return r;
}

pub fn powMod(alloc: std.mem.Allocator, a: *const Big, e: *const Big, m: *const Big) !Big {
    if (m.eqlZero()) return error.DivZero;
    if (!e.isPositive() and !e.eqlZero()) return error.Invalid;
    var mod_abs = try m.clone();
    defer mod_abs.deinit();
    if (!mod_abs.isPositive()) mod_abs.abs();

    var one = try Big.initSet(alloc, 1);
    defer one.deinit();
    if (Big.order(mod_abs, one) == .eq) {
        return try Big.initSet(alloc, 0);
    }

    var res = try Big.initSet(alloc, 1);
    errdefer res.deinit();
    var base = try modPos(alloc, a, &mod_abs);
    defer base.deinit();

    var exp = try e.clone();
    defer exp.deinit();
    var q = try Big.init(alloc);
    defer q.deinit();
    var rem = try Big.init(alloc);
    defer rem.deinit();
    var two = try Big.initSet(alloc, 2);
    defer two.deinit();

    while (!exp.eqlZero()) {
        if (exp.isOdd()) {
            const p = try mul(alloc, &res, &base);
            res.deinit();
            res = try modPos(alloc, &p, &mod_abs);
            var pp = p;
            pp.deinit();
        }
        const sq = try mul(alloc, &base, &base);
        base.deinit();
        base = try modPos(alloc, &sq, &mod_abs);
        var ssq = sq;
        ssq.deinit();

        try q.divTrunc(&rem, &exp, &two);
        try exp.copy(q.toConst());
    }
    return res;
}

pub fn invMod(alloc: std.mem.Allocator, a: *const Big, m: *const Big) !Big {
    if (m.eqlZero()) return error.DivZero;
    var mod_abs = try m.clone();
    defer mod_abs.deinit();
    if (!mod_abs.isPositive()) mod_abs.abs();

    var t = try Big.initSet(alloc, 0);
    defer t.deinit();
    var newt = try Big.initSet(alloc, 1);
    defer newt.deinit();
    var r = try mod_abs.clone();
    defer r.deinit();
    var newr = try modPos(alloc, a, &mod_abs);
    defer newr.deinit();

    var q = try Big.init(alloc);
    defer q.deinit();
    var rem = try Big.init(alloc);
    defer rem.deinit();

    while (!newr.eqlZero()) {
        try q.divTrunc(&rem, &r, &newr);

        const q_newt = try mul(alloc, &q, &newt);
        const next_t = try sub(alloc, &t, &q_newt);
        var qt = q_newt;
        qt.deinit();
        t.deinit();
        t = newt;
        newt = next_t;

        const q_newr = try mul(alloc, &q, &newr);
        const next_r = try sub(alloc, &r, &q_newr);
        var qr = q_newr;
        qr.deinit();
        r.deinit();
        r = newr;
        newr = next_r;
    }

    var one = try Big.initSet(alloc, 1);
    defer one.deinit();
    if (Big.order(r, one) != .eq) return error.NoInverse;

    return try modPos(alloc, &t, &mod_abs);
}
