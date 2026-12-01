const std = @import("std");
const Io = std.Io;

pub const EvalError = error{
    EmptyExpr,
    UnexpectedChar,
    UnexpectedEof,
    ExpectedRParen,
    UnknownIdent,
    InvalidArgCount,
    DivZero,
    DomainError,
    NumberParse,
};

pub fn evalMessage(err: anyerror, pos: usize, buf: *[128]u8) []const u8 {
    const msg = switch (err) {
        error.EmptyExpr => "Expresion vacia",
        error.UnexpectedChar => "Caracter inesperado",
        error.UnexpectedEof => "Fin de expresion inesperado",
        error.ExpectedRParen => "Falta ')' de cierre",
        error.UnknownIdent => "Identificador o funcion desconocida",
        error.InvalidArgCount => "Numero de argumentos invalido",
        error.DivZero => "Division entre cero",
        error.DomainError => "Valor fuera de dominio",
        error.NumberParse => "Numero invalido",
        else => "Error al evaluar expresion",
    };
    return std.fmt.bufPrint(buf, "{s} en posicion {d}", .{ msg, pos }) catch msg;
}

pub fn roundDigits(v: f64, digits: ?u8) f64 {
    const d = digits orelse return v;
    const scale = std.math.pow(f64, 10.0, @floatFromInt(d));
    const r = @round(v * scale) / scale;
    return if (r == 0.0) 0.0 else r;
}

pub fn writeJsonStr(w: *Io.Writer, s: []const u8) !void {
    try w.writeByte('"');
    for (s) |c| {
        switch (c) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            else => {
                if (c < 0x20) {
                    try w.print("\\u{x:0>4}", .{c});
                } else {
                    try w.writeByte(c);
                }
            },
        }
    }
    try w.writeByte('"');
}

pub fn writeCalcJson(w: *Io.Writer, expr: []const u8, v: f64, digits: ?u8, frac: bool) !void {
    const rounded = roundDigits(v, digits);
    try w.writeAll("{\"expr\":");
    try writeJsonStr(w, expr);
    try w.writeAll(",\"result\":");
    if (digits) |d| {
        switch (d) {
            0 => try w.print("{d:.0}", .{rounded}),
            1 => try w.print("{d:.1}", .{rounded}),
            2 => try w.print("{d:.2}", .{rounded}),
            3 => try w.print("{d:.3}", .{rounded}),
            4 => try w.print("{d:.4}", .{rounded}),
            5 => try w.print("{d:.5}", .{rounded}),
            6 => try w.print("{d:.6}", .{rounded}),
            7 => try w.print("{d:.7}", .{rounded}),
            8 => try w.print("{d:.8}", .{rounded}),
            9 => try w.print("{d:.9}", .{rounded}),
            10 => try w.print("{d:.10}", .{rounded}),
            11 => try w.print("{d:.11}", .{rounded}),
            12 => try w.print("{d:.12}", .{rounded}),
            13 => try w.print("{d:.13}", .{rounded}),
            14 => try w.print("{d:.14}", .{rounded}),
            else => try w.print("{d:.15}", .{rounded}),
        }
    } else {
        try w.print("{d}", .{rounded});
    }
    if (frac) {
        if (toFraction(v)) |f| {
            try w.print(",\"fraction\":\"{d}/{d}\"", .{ f.num, f.den });
        }
    }
    try w.writeByte('}');
}

const Frac = struct { num: i64, den: i64 };

fn toFraction(v: f64) ?Frac {
    if (!std.math.isFinite(v)) return null;
    const neg = v < 0;
    const x = @abs(v);
    if (x > 1e12) return null;

    var h1: i64 = 1;
    var h0: i64 = 0;
    var k1: i64 = 0;
    var k0: i64 = 1;
    var b = x;
    const max_den: i64 = 1_000_000;

    for (0..32) |_| {
        const a: i64 = @intFromFloat(@floor(b));
        const h2 = std.math.mul(i64, a, h1) catch break;
        const h_next = std.math.add(i64, h2, h0) catch break;
        const k2 = std.math.mul(i64, a, k1) catch break;
        const k_next = std.math.add(i64, k2, k0) catch break;
        if (k_next > max_den) break;

        h0 = h1;
        h1 = h_next;
        k0 = k1;
        k1 = k_next;

        const approx = @as(f64, @floatFromInt(h1)) / @as(f64, @floatFromInt(k1));
        if (@abs(x - approx) < 1e-12 * @max(1.0, x)) break;

        const rem = b - @as(f64, @floatFromInt(a));
        if (rem < 1e-12) break;
        b = 1.0 / rem;
    }
    if (k1 == 0) return null;
    return .{ .num = if (neg) -h1 else h1, .den = k1 };
}

pub fn evaluate(expr: []const u8, pos: *usize) EvalError!f64 {
    var p = Parser{ .src = expr, .pos = 0 };
    p.skipWs();
    if (p.pos >= p.src.len) {
        pos.* = p.pos;
        return error.EmptyExpr;
    }
    const val = p.parseAddSub() catch |e| {
        pos.* = p.pos;
        return e;
    };
    p.skipWs();
    if (p.pos < p.src.len) {
        pos.* = p.pos;
        return error.UnexpectedChar;
    }
    pos.* = p.pos;
    return val;
}

const Parser = struct {
    src: []const u8,
    pos: usize,

    fn skipWs(self: *Parser) void {
        while (self.pos < self.src.len and std.ascii.isWhitespace(self.src[self.pos])) {
            self.pos += 1;
        }
    }

    fn peek(self: *Parser) ?u8 {
        self.skipWs();
        if (self.pos >= self.src.len) return null;
        return self.src[self.pos];
    }

    fn parseAddSub(self: *Parser) EvalError!f64 {
        var lhs = try self.parseMulDiv();
        while (self.peek()) |c| {
            if (c == '+') {
                self.pos += 1;
                lhs += try self.parseMulDiv();
            } else if (c == '-') {
                self.pos += 1;
                lhs -= try self.parseMulDiv();
            } else break;
        }
        return lhs;
    }

    fn parseMulDiv(self: *Parser) EvalError!f64 {
        var lhs = try self.parsePow();
        while (self.peek()) |c| {
            if (c == '*') {
                self.pos += 1;
                lhs *= try self.parsePow();
            } else if (c == '/') {
                self.pos += 1;
                const rhs = try self.parsePow();
                if (rhs == 0.0) return error.DivZero;
                lhs /= rhs;
            } else if (c == '%') {
                self.pos += 1;
                const rhs = try self.parsePow();
                if (rhs == 0.0) return error.DivZero;
                lhs = @mod(lhs, rhs);
            } else break;
        }
        return lhs;
    }

    fn parsePow(self: *Parser) EvalError!f64 {
        const base = try self.parseUnary();
        if (self.peek()) |c| {
            if (c == '^') {
                self.pos += 1;
                const exp = try self.parsePow();
                return std.math.pow(f64, base, exp);
            }
        }
        return base;
    }

    fn parseUnary(self: *Parser) EvalError!f64 {
        if (self.peek()) |c| {
            if (c == '-') {
                self.pos += 1;
                return -(try self.parseUnary());
            }
            if (c == '+') {
                self.pos += 1;
                return try self.parseUnary();
            }
        }
        return try self.parsePrimary();
    }

    fn parsePrimary(self: *Parser) EvalError!f64 {
        const c = self.peek() orelse return error.UnexpectedEof;
        if (c == '(') {
            self.pos += 1;
            const v = try self.parseAddSub();
            if (self.peek() != ')') return error.ExpectedRParen;
            self.pos += 1;
            return v;
        }
        if (std.ascii.isDigit(c) or c == '.') {
            const start = self.pos;
            while (self.pos < self.src.len) {
                const ch = self.src[self.pos];
                if (std.ascii.isDigit(ch) or ch == '.') {
                    self.pos += 1;
                } else if ((ch == 'e' or ch == 'E') and self.pos > start) {
                    self.pos += 1;
                    if (self.pos < self.src.len and (self.src[self.pos] == '+' or self.src[self.pos] == '-')) {
                        self.pos += 1;
                    }
                } else break;
            }
            return std.fmt.parseFloat(f64, self.src[start..self.pos]) catch return error.NumberParse;
        }
        if (std.ascii.isAlphabetic(c) or c == '_') {
            const start = self.pos;
            while (self.pos < self.src.len and (std.ascii.isAlphanumeric(self.src[self.pos]) or self.src[self.pos] == '_')) {
                self.pos += 1;
            }
            const ident = self.src[start..self.pos];
            if (self.peek() == '(') {
                self.pos += 1;
                var args: [4]f64 = undefined;
                var argc: usize = 0;
                if (self.peek() != ')') {
                    while (true) {
                        if (argc >= args.len) return error.InvalidArgCount;
                        args[argc] = try self.parseAddSub();
                        argc += 1;
                        if (self.peek() == ',') {
                            self.pos += 1;
                        } else break;
                    }
                }
                if (self.peek() != ')') return error.ExpectedRParen;
                self.pos += 1;
                return try evalFunc(ident, args[0..argc]);
            }
            if (std.ascii.eqlIgnoreCase(ident, "pi")) return std.math.pi;
            if (std.ascii.eqlIgnoreCase(ident, "e")) return std.math.e;
            return error.UnknownIdent;
        }
        return error.UnexpectedChar;
    }
};

fn evalFunc(name: []const u8, args: []const f64) EvalError!f64 {
    if (std.ascii.eqlIgnoreCase(name, "sqrt")) {
        if (args.len != 1) return error.InvalidArgCount;
        if (args[0] < 0) return error.DomainError;
        return @sqrt(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "abs")) {
        if (args.len != 1) return error.InvalidArgCount;
        return @abs(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "sin")) {
        if (args.len != 1) return error.InvalidArgCount;
        return @sin(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "cos")) {
        if (args.len != 1) return error.InvalidArgCount;
        return @cos(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "tan")) {
        if (args.len != 1) return error.InvalidArgCount;
        return @tan(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "asin")) {
        if (args.len != 1) return error.InvalidArgCount;
        if (args[0] < -1.0 or args[0] > 1.0) return error.DomainError;
        return std.math.asin(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "acos")) {
        if (args.len != 1) return error.InvalidArgCount;
        if (args[0] < -1.0 or args[0] > 1.0) return error.DomainError;
        return std.math.acos(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "atan")) {
        if (args.len != 1) return error.InvalidArgCount;
        return std.math.atan(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "ln")) {
        if (args.len != 1) return error.InvalidArgCount;
        if (args[0] <= 0) return error.DomainError;
        return @log(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "log") or std.ascii.eqlIgnoreCase(name, "log10")) {
        if (args.len != 1) return error.InvalidArgCount;
        if (args[0] <= 0) return error.DomainError;
        return @log10(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "exp")) {
        if (args.len != 1) return error.InvalidArgCount;
        return @exp(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "floor")) {
        if (args.len != 1) return error.InvalidArgCount;
        return @floor(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "ceil")) {
        if (args.len != 1) return error.InvalidArgCount;
        return @ceil(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "round")) {
        if (args.len != 1) return error.InvalidArgCount;
        return @round(args[0]);
    }
    if (std.ascii.eqlIgnoreCase(name, "min")) {
        if (args.len < 2) return error.InvalidArgCount;
        var m = args[0];
        for (args[1..]) |v| m = @min(m, v);
        return m;
    }
    if (std.ascii.eqlIgnoreCase(name, "max")) {
        if (args.len < 2) return error.InvalidArgCount;
        var m = args[0];
        for (args[1..]) |v| m = @max(m, v);
        return m;
    }
    return error.UnknownIdent;
}
