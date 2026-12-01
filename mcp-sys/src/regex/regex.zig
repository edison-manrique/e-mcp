// Motor de expresiones regulares minimo, sin dependencias.
//
// Pensado para `search`/grep y para trabajo de agentes: buscar/extraer
// texto linea a linea. Es byte a byte (ASCII), acorde al resto del proyecto.
//
// Sintaxis soportada:
//   - literales y '.' (cualquier byte salvo '\n'; con (?s) tambien '\n')
//   - clases [abc], rangos [a-z], negadas [^...]
//   - escapes: \d \D \w \W \s \S  y  \n \t \r \f \v \0 + literal (\. \\ \/ ...)
//   - anclas: ^ $ \b \B  (con (?m) ^ y $ tambien en bordes de linea)
//   - cuantificadores: * + ? {n} {n,} {n,m}  (y perezosos *? +? ?? {n,m}?)
//   - alternancia |
//   - grupos: (...) captura ($1..$20), (?:...) agrupa sin capturar,
//     con nombre (?P<n>...) o (?<n>...)  (se referencian con $n / ${n} / $nombre)
//   - lookaround: (?=...) (?!...) (?<=...) (?<!...)  (lookbehind de longitud acotada)
//   - flags inline: (?i) (?s) (?m) y negacion (?-i); alcance con (?i:...)
//
// Emparejado con un NFA tipo Pike (Thompson + hilos en paralelo con slots de
// captura): NO hay retroceso patologico (nada de ReDoS), el costo es
// O(programa * entrada). Tope de tamano de programa para acotar el costo.
// `replaceAll` sustituye con $0..$20, ${n}, $nombre/${nombre} y $$.
const std = @import("std");

pub const MAX_PAT: usize = 1000; // longitud maxima del patron (bytes)
pub const MAX_PROG: usize = 4096; // instrucciones maximas (acota el costo)
pub const MAX_DEPTH: usize = 64; // anidamiento de grupos/clases
pub const MAX_REP: usize = 1000; // tope de {n,m} (evita expansion gigante)

pub const MAX_GRUPOS: usize = 20; // grupos de captura (0 = match completo)
pub const NSLOT: usize = 2 * (MAX_GRUPOS + 1); // pares [ini,fin] por grupo
pub const SIN: u32 = std.math.maxInt(u32); // slot sin set

pub const Options = struct {
    ci: bool = false, // insensible a mayusculas
    dotall: bool = false, // flag s: '.' tambien cruza '\n'
    multiline: bool = false, // flag m: ^ y $ tambien en bordes de linea
};

pub const Span = struct { ini: usize, fin: usize };

// Resultado de un emparejamiento: span completo + slots de grupos.
// `slots[2g]`/`slots[2g+1]` = ini/fin del grupo g (SIN si no participo).
pub const Match = struct {
    ini: usize,
    fin: usize,
    slots: [NSLOT]u32 = @splat(SIN),

    pub fn grupo(self: Match, g: usize) ?Span {
        if (g > MAX_GRUPOS) return null;
        const a = self.slots[g * 2];
        const b = self.slots[g * 2 + 1];
        if (a == SIN or b == SIN) return null;
        return .{ .ini = a, .fin = b };
    }
};

// Grupo de captura con nombre: `(?P<n>...)` o `(?<n>...)`.
pub const Nombre = struct { nombre: []const u8, num: u8 };

// ---------- Programa (bytecode) ----------
const LaInst = struct { sub: u16, neg: bool, atras: bool }; // lookaround
const Inst = union(enum) {
    char: u8,
    cls: u16, // indice en Regex.classes
    any: bool, // '.': true = tambien '\n' (flag s)
    split: struct { x: u32, y: u32 }, // bifurcacion (x = mayor prioridad)
    jmp: u32,
    bol: bool, // '^': true = tambien tras '\n' (flag m)
    eol: bool, // '$': true = tambien antes de '\n' (flag m)
    wb, // \b
    nwb, // \B
    save: u8, // guarda la posicion actual en el slot
    la: LaInst, // lookahead/lookbehind (sub-programa aparte)
    match,
};

const Cls = struct { set: [256]bool };

// ---------- AST ----------

const Rep = struct { child: *Node, greedy: bool };
const Repeat = struct { child: *Node, min: usize, max: ?usize, greedy: bool };

const Node = union(enum) {
    empty,
    ch: u8,
    cls: u16,
    any: bool,
    bol: bool,
    eol: bool,
    wb,
    nwb,
    grupo: struct { num: u8, child: *Node },
    la: struct { child: *Node, neg: bool, atras: bool }, // (?=...) (?!...) (?<=...) (?<!...)
    cat: []*Node,
    alt: []*Node,
    star: Rep,
    plus: Rep,
    quest: Rep,
    rep: Repeat,
};

// ---------- Utilidades de caracteres ----------

fn esDigito(c: u8) bool {
    return c >= '0' and c <= '9';
}

fn esAlfa(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z');
}

fn esPalabra(c: u8) bool {
    return esAlfa(c) or esDigito(c) or c == '_';
}

fn esEspacio(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\r' or c == '\n' or c == 11 or c == 12;
}

fn cambiaCaja(c: u8) u8 {
    if (c >= 'a' and c <= 'z') return c - 32;
    if (c >= 'A' and c <= 'Z') return c + 32;
    return c;
}

fn setDigito() Cls {
    var c = std.mem.zeroes(Cls);
    var i: usize = 0;
    while (i < 256) : (i += 1) if (esDigito(@intCast(i))) {
        c.set[i] = true;
    };
    return c;
}

fn setPalabra() Cls {
    var c = std.mem.zeroes(Cls);
    var i: usize = 0;
    while (i < 256) : (i += 1) if (esPalabra(@intCast(i))) {
        c.set[i] = true;
    };
    return c;
}

fn setEspacio() Cls {
    var c = std.mem.zeroes(Cls);
    var i: usize = 0;
    while (i < 256) : (i += 1) if (esEspacio(@intCast(i))) {
        c.set[i] = true;
    };
    return c;
}

fn invierte(c: *Cls) void {
    var i: usize = 0;
    while (i < 256) : (i += 1) c.set[i] = !c.set[i];
}

fn agregaFijo(c: *Cls, otro: Cls) void {
    var i: usize = 0;
    while (i < 256) : (i += 1) if (otro.set[i]) {
        c.set[i] = true;
    };
}

fn agregaChar(c: *Cls, ch: u8, ci: bool) void {
    c.set[ch] = true;
    if (ci and esAlfa(ch)) c.set[cambiaCaja(ch)] = true;
}

// ---------- Parser (patron -> AST) ----------

const P = struct {
    gpa: std.mem.Allocator,
    pat: []const u8,
    pos: usize = 0,
    ci: bool,
    dotall: bool = false,
    multiline: bool = false,
    arena: std.mem.Allocator,
    classes: std.ArrayList(Cls),
    depth: usize = 0,
    ngrupo: usize = 0,
    names: std.ArrayList(Nombre) = .empty,

    fn peek(self: *P) ?u8 {
        return if (self.pos < self.pat.len) self.pat[self.pos] else null;
    }
    fn avanza(self: *P) ?u8 {
        if (self.pos >= self.pat.len) return null;
        const c = self.pat[self.pos];
        self.pos += 1;
        return c;
    }
    fn nuevo(self: *P, n: Node) !*Node {
        const p = try self.arena.create(Node);
        p.* = n;
        return p;
    }
    fn addCls(self: *P, c: Cls) !u16 {
        try self.classes.append(self.gpa, c);
        return @intCast(self.classes.items.len - 1);
    }
    // alternancia: concat ('|' concat)*
    fn parseAlt(self: *P) anyerror!*Node {
        var lista: std.ArrayList(*Node) = .empty;
        try lista.append(self.arena, try self.parseCat());
        while (self.peek() == '|') {
            _ = self.avanza();
            try lista.append(self.arena, try self.parseCat());
        }
        if (lista.items.len == 1) return lista.items[0];
        return self.nuevo(.{ .alt = try self.arena.dupe(*Node, lista.items) });
    }

    // concatenacion: repeat*
    fn parseCat(self: *P) anyerror!*Node {
        var lista: std.ArrayList(*Node) = .empty;
        while (self.peek()) |c| {
            if (c == '|' or c == ')') break;
            try lista.append(self.arena, try self.parseRep());
        }
        if (lista.items.len == 0) return self.nuevo(.empty);
        if (lista.items.len == 1) return lista.items[0];
        return self.nuevo(.{ .cat = try self.arena.dupe(*Node, lista.items) });
    }

    // atomo con cuantificadores: atomo ( '*' | '+' | '?' | '{...}' )*
    fn parseRep(self: *P) anyerror!*Node {
        var atomo = try self.parseAtom();
        while (self.peek()) |c| {
            if (c == '*' or c == '+' or c == '?') {
                _ = self.avanza();
                var greedy = true;
                if (self.peek() == '?') {
                    greedy = false;
                    _ = self.avanza();
                }
                const child = atomo;
                atomo = switch (c) {
                    '*' => try self.nuevo(.{ .star = .{ .child = child, .greedy = greedy } }),
                    '+' => try self.nuevo(.{ .plus = .{ .child = child, .greedy = greedy } }),
                    else => try self.nuevo(.{ .quest = .{ .child = child, .greedy = greedy } }),
                };
            } else if (c == '{') {
                if (try self.parseLlave(atomo)) |nv| atomo = nv else break;
            } else break;
        }
        return atomo;
    }

    // {n} {n,} {n,m} (+ perezoso). Si no es valido, no consume y devuelve null
    // (entonces '{' se tratara como literal).
    fn parseLlave(self: *P, child: *Node) anyerror!?*Node {
        const save = self.pos;
        _ = self.avanza(); // '{'
        var mn: usize = 0;
        var hay_min = false;
        while (self.peek()) |d| {
            if (!esDigito(d)) break;
            mn = mn * 10 + (d - '0');
            if (mn > MAX_REP) {
                self.pos = save;
                return null;
            }
            hay_min = true;
            _ = self.avanza();
        }
        if (!hay_min) {
            self.pos = save;
            return null;
        }
        var max: ?usize = mn;
        if (self.peek() == ',') {
            _ = self.avanza();
            if (self.peek() == '}') {
                max = null;
            } else {
                var mx: usize = 0;
                var hay_max = false;
                while (self.peek()) |d| {
                    if (!esDigito(d)) break;
                    mx = mx * 10 + (d - '0');
                    if (mx > MAX_REP) {
                        self.pos = save;
                        return null;
                    }
                    hay_max = true;
                    _ = self.avanza();
                }
                if (!hay_max) {
                    self.pos = save;
                    return null;
                }
                max = mx;
            }
        }
        if (self.peek() != '}') {
            self.pos = save;
            return null;
        }
        _ = self.avanza();
        if (max) |mx| {
            if (mx < mn) {
                self.pos = save;
                return null;
            }
        }
        var greedy = true;
        if (self.peek() == '?') {
            greedy = false;
            _ = self.avanza();
        }
        return try self.nuevo(.{ .rep = .{ .child = child, .min = mn, .max = max, .greedy = greedy } });
    }

    fn parseAtom(self: *P) anyerror!*Node {
        const c = self.avanza() orelse return self.nuevo(.empty);
        switch (c) {
            '(' => {
                self.depth += 1;
                defer self.depth -= 1;
                if (self.depth > MAX_DEPTH) return error.RegexProfundo;
                var num: ?u8 = null;
                var nombrado: ?[]const u8 = null;
                var capturar = true;
                if (self.peek() == '?') {
                    _ = self.avanza(); // '?'
                    if (try self.parseFlagsInline()) |nodo| return nodo; // (?i) / (?i:...)
                    if (self.peek() == 'P') {
                        _ = self.avanza(); // 'P'
                        if (self.avanza() != '<') return error.RegexInvalido;
                        nombrado = try self.leeNombre();
                    } else if (self.peek() == '<') {
                        _ = self.avanza(); // '<'
                        if (self.peek() == '=' or self.peek() == '!') {
                            const neg = self.peek() == '!';
                            _ = self.avanza();
                            const h = try self.parseAlt();
                            if (self.avanza() != ')') return error.RegexGrupo;
                            return self.nuevo(.{ .la = .{ .child = h, .neg = neg, .atras = true } });
                        }
                        nombrado = try self.leeNombre();
                    } else if (self.peek() == '=' or self.peek() == '!') {
                        const neg = self.peek() == '!';
                        _ = self.avanza();
                        const h = try self.parseAlt();
                        if (self.avanza() != ')') return error.RegexGrupo;
                        return self.nuevo(.{ .la = .{ .child = h, .neg = neg, .atras = false } });
                    } else if (self.avanza() != ':') {
                        return error.RegexInvalido; // solo (?:...)
                    } else capturar = false;
                }
                if (capturar) {
                    self.ngrupo += 1;
                    if (self.ngrupo > MAX_GRUPOS) return error.RegexGrande;
                    num = @intCast(self.ngrupo);
                }
                const hijo = try self.parseAlt();
                if (self.avanza() != ')') return error.RegexGrupo;
                if (nombrado) |nm| try self.names.append(self.arena, .{ .nombre = nm, .num = num.? });
                if (num) |g| return self.nuevo(.{ .grupo = .{ .num = g, .child = hijo } });
                return hijo;
            },
            '[' => {
                self.depth += 1;
                defer self.depth -= 1;
                if (self.depth > MAX_DEPTH) return error.RegexProfundo;
                return self.parseClase();
            },
            '.' => return self.nuevo(.{ .any = self.dotall }),
            '^' => return self.nuevo(.{ .bol = self.multiline }),
            '$' => return self.nuevo(.{ .eol = self.multiline }),
            '\\' => return self.parseEscape(),
            '*', '+', '?' => return error.RegexCuant,
            else => return self.lit(c),
        }
    }

    // Flags inline tras '?': (?i) (global) o (?i:...) (con alcance). Si no
    // hay flags, no consume y devuelve null (entonces es (?:...)).
    fn parseFlagsInline(self: *P) anyerror!?*Node {
        const save = self.pos;
        var ci = self.ci;
        var dotall = self.dotall;
        var multiline = self.multiline;
        var neg = false;
        var algun = false;
        while (self.peek()) |c| {
            switch (c) {
                'i' => {
                    ci = !neg;
                    algun = true;
                    _ = self.avanza();
                },
                's' => {
                    dotall = !neg;
                    algun = true;
                    _ = self.avanza();
                },
                'm' => {
                    multiline = !neg;
                    algun = true;
                    _ = self.avanza();
                },
                '-' => {
                    neg = true;
                    algun = true;
                    _ = self.avanza();
                },
                else => break,
            }
        }
        if (!algun) {
            self.pos = save;
            return null;
        }
        if (self.peek() == ':') {
            _ = self.avanza();
            const oci = self.ci;
            const od = self.dotall;
            const om = self.multiline;
            self.ci = ci;
            self.dotall = dotall;
            self.multiline = multiline;
            const hijo = try self.parseAlt();
            self.ci = oci;
            self.dotall = od;
            self.multiline = om;
            if (self.avanza() != ')') return error.RegexGrupo;
            return hijo;
        }
        if (self.peek() == ')') {
            _ = self.avanza();
            self.ci = ci;
            self.dotall = dotall;
            self.multiline = multiline;
            return self.nuevo(.empty);
        }
        return error.RegexInvalido;
    }

    fn lit(self: *P, c: u8) !*Node {
        if (self.ci and esAlfa(c)) {
            var cl = std.mem.zeroes(Cls);
            agregaChar(&cl, c, true);
            return self.nuevo(.{ .cls = try self.addCls(cl) });
        }
        return self.nuevo(.{ .ch = c });
    }

    // Lee `nombre>` tras `(?P<` o `(?<` (nombre no vacío: alfanum/_).
    fn leeNombre(self: *P) anyerror![]const u8 {
        const ini = self.pos;
        while (self.peek()) |c| {
            if (c == '>') break;
            if (!(esAlfa(c) or esDigito(c) or c == '_')) return error.RegexInvalido;
            _ = self.avanza();
        }
        if (self.pos == ini or self.peek() != '>') return error.RegexInvalido;
        const nm = self.pat[ini..self.pos];
        _ = self.avanza(); // '>'
        return nm;
    }

    fn parseEscape(self: *P) anyerror!*Node {
        const c = self.avanza() orelse return error.RegexInvalido;
        switch (c) {
            'd' => return self.nuevo(.{ .cls = try self.addCls(setDigito()) }),
            'D' => {
                var s = setDigito();
                invierte(&s);
                return self.nuevo(.{ .cls = try self.addCls(s) });
            },
            'w' => return self.nuevo(.{ .cls = try self.addCls(setPalabra()) }),
            'W' => {
                var s = setPalabra();
                invierte(&s);
                return self.nuevo(.{ .cls = try self.addCls(s) });
            },
            's' => return self.nuevo(.{ .cls = try self.addCls(setEspacio()) }),
            'S' => {
                var s = setEspacio();
                invierte(&s);
                return self.nuevo(.{ .cls = try self.addCls(s) });
            },
            'b' => return self.nuevo(.wb),
            'B' => return self.nuevo(.nwb),
            'n' => return self.lit('\n'),
            't' => return self.lit('\t'),
            'r' => return self.lit('\r'),
            'f' => return self.lit(12),
            'v' => return self.lit(11),
            '0' => return self.lit(0),
            else => return self.lit(c), // \. \\ \/ \* ... = literal
        }
    }

    fn parseClase(self: *P) anyerror!*Node {
        var cl = std.mem.zeroes(Cls);
        var neg = false;
        if (self.peek() == '^') {
            neg = true;
            _ = self.avanza();
        }
        var primero = true;
        while (true) {
            const c = self.avanza() orelse return error.RegexClase;
            if (c == ']' and !primero) break;
            primero = false;
            if (c == '\\') {
                const e = self.avanza() orelse return error.RegexClase;
                switch (e) {
                    'd' => {
                        agregaFijo(&cl, setDigito());
                        continue;
                    },
                    'D' => {
                        var s = setDigito();
                        invierte(&s);
                        agregaFijo(&cl, s);
                        continue;
                    },
                    'w' => {
                        agregaFijo(&cl, setPalabra());
                        continue;
                    },
                    'W' => {
                        var s = setPalabra();
                        invierte(&s);
                        agregaFijo(&cl, s);
                        continue;
                    },
                    's' => {
                        agregaFijo(&cl, setEspacio());
                        continue;
                    },
                    'S' => {
                        var s = setEspacio();
                        invierte(&s);
                        agregaFijo(&cl, s);
                        continue;
                    },
                    'n' => {
                        agregaChar(&cl, '\n', self.ci);
                        continue;
                    },
                    't' => {
                        agregaChar(&cl, '\t', self.ci);
                        continue;
                    },
                    'r' => {
                        agregaChar(&cl, '\r', self.ci);
                        continue;
                    },
                    else => {
                        agregaChar(&cl, e, self.ci);
                        continue;
                    },
                }
            }
            // posible rango "a-b" (el '-' final no forma rango)
            if (self.peek() == '-' and self.pos + 1 < self.pat.len and self.pat[self.pos + 1] != ']') {
                _ = self.avanza(); // '-'
                var hi = self.avanza() orelse return error.RegexClase;
                if (hi == '\\') {
                    const e = self.avanza() orelse return error.RegexClase;
                    switch (e) {
                        'n' => hi = '\n',
                        't' => hi = '\t',
                        'r' => hi = '\r',
                        else => hi = e,
                    }
                }
                if (hi < c) return error.RegexInvalido;
                var k: usize = c;
                while (k <= hi) : (k += 1) agregaChar(&cl, @intCast(k), self.ci);
                continue;
            }
            agregaChar(&cl, c, self.ci);
        }
        if (neg) invierte(&cl);
        return self.nuevo(.{ .cls = try self.addCls(cl) });
    }
};

// ---------- Compilador (AST -> programa) ----------

// Rango de longitud (en bytes) de un nodo: `.min` (cota inferior) y `.max`
// (cota superior, `null` = sin tope). Se usa para validar lookbehind: basta con
// que el maximo sea finito (longitud acotada), no hace falta que sea fija.
// Los nodos de ancho cero (anclas, bordes, lookaround) cuentan como 0.
const Long = struct { min: usize, max: ?usize };

fn longRango(n: *Node) Long {
    return switch (n.*) {
        .empty => .{ .min = 0, .max = 0 },
        .ch, .cls, .any => .{ .min = 1, .max = 1 },
        .bol, .eol, .wb, .nwb, .la => .{ .min = 0, .max = 0 },
        .grupo => |g| longRango(g.child),
        .cat => |kids| blk: {
            var mn: usize = 0;
            var mx: ?usize = 0;
            for (kids) |k| {
                const r = longRango(k);
                mn += r.min;
                mx = if (mx == null or r.max == null) null else mx.? + r.max.?;
            }
            break :blk .{ .min = mn, .max = mx };
        },
        .alt => |kids| blk: {
            if (kids.len == 0) break :blk .{ .min = 0, .max = 0 };
            var mn: usize = std.math.maxInt(usize);
            var mx: ?usize = 0;
            for (kids) |k| {
                const r = longRango(k);
                mn = @min(mn, r.min);
                mx = if (mx == null or r.max == null) null else @max(mx.?, r.max.?);
            }
            break :blk .{ .min = mn, .max = mx };
        },
        .star => |r| blk: {
            const c = longRango(r.child);
            break :blk .{ .min = 0, .max = if (c.max != null and c.max.? == 0) 0 else null };
        },
        .plus => |r| blk: {
            const c = longRango(r.child);
            break :blk .{ .min = c.min, .max = if (c.max != null and c.max.? == 0) 0 else null };
        },
        .quest => |r| blk: {
            const c = longRango(r.child);
            break :blk .{ .min = 0, .max = c.max };
        },
        .rep => |r| blk: {
            const c = longRango(r.child);
            const mn = r.min * c.min;
            var mx: ?usize = null;
            if (c.max) |cm| {
                if (r.max) |rm| {
                    mx = cm * rm;
                } else {
                    mx = if (cm == 0) 0 else null;
                }
            }
            break :blk .{ .min = mn, .max = mx };
        },
    };
}

const C = struct {
    gpa: std.mem.Allocator,
    prog: std.ArrayList(Inst),
    subs: std.ArrayList(SubProg) = .empty,
    total: usize = 0,

    fn add(self: *C, i: Inst) !void {
        if (self.prog.items.len >= MAX_PROG) return error.RegexGrande;
        self.total += 1;
        if (self.total > MAX_PROG) return error.RegexGrande;
        try self.prog.append(self.gpa, i);
    }
    fn len(self: *C) usize {
        return self.prog.items.len;
    }

    // Compila `n` como sub-programa aparte (cuerpo de un lookaround) y devuelve
    // su indice en `subs`. El sub-programa termina en `.match`.
    fn emitSub(self: *C, n: *Node) anyerror!u16 {
        const saved = self.prog;
        self.prog = .empty;
        self.emit(n) catch |e| {
            self.prog.deinit(self.gpa);
            self.prog = saved;
            return e;
        };
        self.add(.{ .match = {} }) catch |e| {
            self.prog.deinit(self.gpa);
            self.prog = saved;
            return e;
        };
        const owned = self.prog.toOwnedSlice(self.gpa) catch |e| {
            self.prog = saved;
            return e;
        };
        self.prog = saved;
        self.subs.append(self.gpa, .{ .prog = owned, .long = longRango(n) }) catch |e| {
            self.gpa.free(owned);
            return e;
        };
        return @intCast(self.subs.items.len - 1);
    }

    fn emit(self: *C, n: *Node) anyerror!void {
        switch (n.*) {
            .empty => {},
            .ch => |c| try self.add(.{ .char = c }),
            .cls => |i| try self.add(.{ .cls = i }),
            .any => |nl| try self.add(.{ .any = nl }),
            .bol => |m| try self.add(.{ .bol = m }),
            .eol => |m| try self.add(.{ .eol = m }),
            .wb => try self.add(.{ .wb = {} }),
            .nwb => try self.add(.{ .nwb = {} }),
            .grupo => |g| {
                try self.add(.{ .save = 2 * g.num });
                try self.emit(g.child);
                try self.add(.{ .save = 2 * g.num + 1 });
            },
            .la => |L| {
                const idx = try self.emitSub(L.child);
                if (L.atras and self.subs.items[idx].long.max == null) return error.RegexLookbehind;
                try self.add(.{ .la = .{ .sub = idx, .neg = L.neg, .atras = L.atras } });
            },
            .cat => |kids| for (kids) |k| try self.emit(k),
            .alt => |kids| {
                var jmps: std.ArrayList(u32) = .empty;
                defer jmps.deinit(self.gpa);
                for (kids, 0..) |k, i| {
                    if (i + 1 < kids.len) {
                        const sp = self.len();
                        try self.add(.{ .split = .{ .x = 0, .y = 0 } });
                        const l1 = self.len();
                        try self.emit(k);
                        const j = self.len();
                        try self.add(.{ .jmp = 0 });
                        try jmps.append(self.gpa, @intCast(j));
                        const l2 = self.len();
                        self.prog.items[sp] = .{ .split = .{ .x = @intCast(l1), .y = @intCast(l2) } };
                    } else try self.emit(k);
                }
                const fin = self.len();
                for (jmps.items) |j| self.prog.items[j] = .{ .jmp = @intCast(fin) };
            },
            .star => |r| {
                const l1 = self.len();
                try self.add(.{ .split = .{ .x = 0, .y = 0 } });
                const l2 = self.len();
                try self.emit(r.child);
                try self.add(.{ .jmp = @intCast(l1) });
                const l3 = self.len();
                self.prog.items[l1] = .{ .split = if (r.greedy) .{ .x = @intCast(l2), .y = @intCast(l3) } else .{ .x = @intCast(l3), .y = @intCast(l2) } };
            },
            .plus => |r| {
                const l1 = self.len();
                try self.emit(r.child);
                const sp = self.len();
                try self.add(.{ .split = .{ .x = 0, .y = 0 } });
                const l3 = self.len();
                self.prog.items[sp] = .{ .split = if (r.greedy) .{ .x = @intCast(l1), .y = @intCast(l3) } else .{ .x = @intCast(l3), .y = @intCast(l1) } };
            },
            .quest => |r| {
                const sp = self.len();
                try self.add(.{ .split = .{ .x = 0, .y = 0 } });
                const l1 = self.len();
                try self.emit(r.child);
                const l2 = self.len();
                self.prog.items[sp] = .{ .split = if (r.greedy) .{ .x = @intCast(l1), .y = @intCast(l2) } else .{ .x = @intCast(l2), .y = @intCast(l1) } };
            },
            .rep => |r| {
                var k: usize = 0;
                while (k < r.min) : (k += 1) try self.emit(r.child);
                if (r.max) |mx| {
                    var j: usize = r.min;
                    while (j < mx) : (j += 1) {
                        const sp = self.len();
                        try self.add(.{ .split = .{ .x = 0, .y = 0 } });
                        const l1 = self.len();
                        try self.emit(r.child);
                        const l2 = self.len();
                        self.prog.items[sp] = .{ .split = if (r.greedy) .{ .x = @intCast(l1), .y = @intCast(l2) } else .{ .x = @intCast(l2), .y = @intCast(l1) } };
                    }
                } else {
                    const l1 = self.len();
                    try self.add(.{ .split = .{ .x = 0, .y = 0 } });
                    const l2 = self.len();
                    try self.emit(r.child);
                    try self.add(.{ .jmp = @intCast(l1) });
                    const l3 = self.len();
                    self.prog.items[l1] = .{ .split = if (r.greedy) .{ .x = @intCast(l2), .y = @intCast(l3) } else .{ .x = @intCast(l3), .y = @intCast(l2) } };
                }
            },
        }
    }
};

// ---------- VM (Pike / Thompson) ----------

const Caps = [NSLOT]u32;
const Thread = struct { pc: u32, c: Caps };
const Pend = struct { pc: u32, c: Caps };
const List = struct { t: []Thread, vis: []bool, n: usize = 0 };

// Sub-programa (cuerpo de un lookaround) + rango de longitud (min/max).
const SubProg = struct { prog: []Inst, long: Long };

// Scratch para evaluar un sub-programa (sin slots: solo importa "hay match").
const SList = struct { t: []u32, vis: []bool, n: usize = 0 };
const LaScratch = struct { a: SList, b: SList, st: []u32 };

fn esBorda(hay: []const u8, sp: usize) bool {
    const izq = sp > 0 and esPalabra(hay[sp - 1]);
    const der = sp < hay.len and esPalabra(hay[sp]);
    return izq != der;
}

pub const Regex = struct {
    gpa: std.mem.Allocator,
    prog: []Inst,
    classes: []Cls,
    names: []Nombre, // grupos con nombre (owned)
    subs: []SubProg, // cuerpos de lookaround (owned)
    la: []LaScratch, // scratch por sub-programa (owned)
    l1: List,
    l2: List,
    pend: []Pend,

    pub fn deinit(self: *Regex) void {
        for (self.names) |nm| self.gpa.free(nm.nombre);
        self.gpa.free(self.names);
        for (self.subs) |s| self.gpa.free(s.prog);
        self.gpa.free(self.subs);
        for (self.la) |x| {
            self.gpa.free(x.a.t);
            self.gpa.free(x.a.vis);
            self.gpa.free(x.b.t);
            self.gpa.free(x.b.vis);
            self.gpa.free(x.st);
        }
        self.gpa.free(self.la);
        self.gpa.free(self.prog);
        self.gpa.free(self.classes);
        self.gpa.free(self.l1.t);
        self.gpa.free(self.l1.vis);
        self.gpa.free(self.l2.t);
        self.gpa.free(self.l2.vis);
        self.gpa.free(self.pend);
    }

    // Cierre-epsilon iterativo (pila explicita). Cada rama lleva su propia
    // copia de slots (save): sin retroceso, prioridad por orden de pila.
    fn addThread(self: *Regex, l: *List, pc0: u32, c0: Caps, hay: []const u8, sp: usize) void {
        if (self.pend.len == 0) return;
        var top: usize = 0;
        self.pend[top] = .{ .pc = pc0, .c = c0 };
        top += 1;
        while (top > 0) {
            top -= 1;
            var it = self.pend[top];
            const pc = it.pc;
            if (l.vis[pc]) continue;
            l.vis[pc] = true;
            switch (self.prog[pc]) {
                .jmp => |x| {
                    it.pc = x;
                    if (top < self.pend.len) {
                        self.pend[top] = it;
                        top += 1;
                    }
                },
                .split => |s| if (top + 1 < self.pend.len) {
                    var b = it;
                    b.pc = s.y; // rama de menor prioridad (se procesa despues)
                    self.pend[top] = b;
                    it.pc = s.x; // rama de mayor prioridad (se procesa antes)
                    self.pend[top + 1] = it;
                    top += 2;
                },
                .save => |k| {
                    if (k < NSLOT) it.c[k] = @intCast(sp);
                    it.pc = pc + 1;
                    if (top < self.pend.len) {
                        self.pend[top] = it;
                        top += 1;
                    }
                },
                .bol => |m| if ((sp == 0 or (m and hay[sp - 1] == '\n')) and top < self.pend.len) {
                    it.pc = pc + 1;
                    self.pend[top] = it;
                    top += 1;
                },
                .eol => |m| if ((sp == hay.len or (m and hay[sp] == '\n')) and top < self.pend.len) {
                    it.pc = pc + 1;
                    self.pend[top] = it;
                    top += 1;
                },
                .wb => if (esBorda(hay, sp) and top < self.pend.len) {
                    it.pc = pc + 1;
                    self.pend[top] = it;
                    top += 1;
                },
                .nwb => if ((!esBorda(hay, sp)) and top < self.pend.len) {
                    it.pc = pc + 1;
                    self.pend[top] = it;
                    top += 1;
                },
                .la => |L| if (self.laOk(L, hay, sp) and top < self.pend.len) {
                    it.pc = pc + 1;
                    self.pend[top] = it;
                    top += 1;
                },
                else => if (l.n < l.t.len) {
                    l.t[l.n] = .{ .pc = pc, .c = it.c };
                    l.n += 1;
                },
            }
        }
    }

    // ---- Lookaround ----

    // ¿Se cumple el lookaround L en la posicion `sp`?
    fn laOk(self: *Regex, L: LaInst, hay: []const u8, sp: usize) bool {
        const si: usize = L.sub;
        var m: bool = false;
        if (L.atras) {
            // Lookbehind (longitud acotada): el sub-programa debe EMPEZAR en `s`
            // y TERMINAR exactamente en `sp`. Probamos los `s` posibles segun el
            // rango [min, max] (max ya validado finito al compilar).
            const lo = self.subs[si].long;
            const mx = lo.max orelse 0;
            const mn = lo.min;
            const s_lo: usize = if (sp >= mx) sp - mx else 0;
            const s_hi: usize = if (sp >= mn) sp - mn else 0;
            var s = s_hi;
            while (true) {
                if (self.subMatch(si, hay, s, sp)) {
                    m = true;
                    break;
                }
                if (s == s_lo) break;
                s -= 1;
            }
        } else {
            m = self.subMatch(si, hay, sp, null);
        }
        return if (L.neg) !m else m;
    }

    // Cierre-epsilon del sub-programa (sin slots): agrega pcs alcanzables a `l`.
    fn subSet(self: *Regex, prog: []const Inst, st: []u32, l: *SList, pc0: u32, hay: []const u8, sp: usize) void {
        var top: usize = 0;
        st[top] = pc0;
        top += 1;
        while (top > 0) {
            top -= 1;
            const pc = st[top];
            if (l.vis[pc]) continue;
            l.vis[pc] = true;
            switch (prog[pc]) {
                .jmp => |x| {
                    st[top] = x;
                    top += 1;
                },
                .split => |s| {
                    st[top] = s.y;
                    st[top + 1] = s.x;
                    top += 2;
                },
                .save => {
                    st[top] = pc + 1;
                    top += 1;
                },
                .bol => |m| if (sp == 0 or (m and hay[sp - 1] == '\n')) {
                    st[top] = pc + 1;
                    top += 1;
                },
                .eol => |m| if (sp == hay.len or (m and hay[sp] == '\n')) {
                    st[top] = pc + 1;
                    top += 1;
                },
                .wb => if (esBorda(hay, sp)) {
                    st[top] = pc + 1;
                    top += 1;
                },
                .nwb => if (!esBorda(hay, sp)) {
                    st[top] = pc + 1;
                    top += 1;
                },
                .la => |L| if (self.laOk(L, hay, sp)) {
                    st[top] = pc + 1;
                    top += 1;
                },
                else => if (l.n < l.t.len) {
                    l.t[l.n] = pc;
                    l.n += 1;
                },
            }
        }
    }

    // ¿El sub-programa `si` casa ANCLADO en `sp0` (debe empezar ahi)? Boolean.
    // Si `fin` no es null, solo cuenta si la coincidencia TERMINA exactamente
    // en `fin` (lo usa el lookbehind de longitud variable).
    fn subMatch(self: *Regex, si: usize, hay: []const u8, sp0: usize, fin: ?usize) bool {
        const prog = self.subs[si].prog;
        if (prog.len == 0) return fin == null or fin.? == sp0;
        const sc = &self.la[si];
        sc.a.n = 0;
        sc.b.n = 0;
        @memset(sc.a.vis, false);
        @memset(sc.b.vis, false);
        self.subSet(prog, sc.st, &sc.a, 0, hay, sp0);
        var sp = sp0;
        while (true) {
            sc.b.n = 0;
            @memset(sc.b.vis, false);
            var i: usize = 0;
            while (i < sc.a.n) : (i += 1) {
                const pc = sc.a.t[i];
                switch (prog[pc]) {
                    .char => |c| if (sp < hay.len and hay[sp] == c) self.subSet(prog, sc.st, &sc.b, pc + 1, hay, sp + 1),
                    .cls => |ci| if (sp < hay.len and self.classes[ci].set[hay[sp]]) self.subSet(prog, sc.st, &sc.b, pc + 1, hay, sp + 1),
                    .any => |nl| if (sp < hay.len and (nl or hay[sp] != '\n')) self.subSet(prog, sc.st, &sc.b, pc + 1, hay, sp + 1),
                    .match => {
                        if (fin == null or sp == fin.?) return true;
                    },
                    else => {},
                }
            }
            if (fin != null and sp >= fin.?) return false; // ya no puede terminar en `fin`
            if (sc.b.n == 0) return false;
            if (sp == hay.len) return false;
            std.mem.swap(SList, &sc.a, &sc.b);
            sp += 1;
        }
    }

    // Primer match (leftmost-first) a partir de `from`, con submatches.
    pub fn findFrom(self: *Regex, hay: []const u8, from: usize) ?Match {
        if (from > hay.len or hay.len > std.math.maxInt(u32)) return null;
        self.l1.n = 0;
        @memset(self.l1.vis, false);
        const cero: Caps = @splat(SIN);
        var sp = from;
        var matched = false;
        var mejor: Match = .{ .ini = 0, .fin = 0 };
        while (true) {
            if (!matched) self.addThread(&self.l1, 0, cero, hay, sp);
            self.l2.n = 0;
            @memset(self.l2.vis, false);
            var i: usize = 0;
            while (i < self.l1.n) : (i += 1) {
                const th = self.l1.t[i];
                switch (self.prog[th.pc]) {
                    .char => |c| if (sp < hay.len and hay[sp] == c) self.addThread(&self.l2, th.pc + 1, th.c, hay, sp + 1),
                    .cls => |ci| if (sp < hay.len and self.classes[ci].set[hay[sp]]) self.addThread(&self.l2, th.pc + 1, th.c, hay, sp + 1),
                    .any => |nl| if (sp < hay.len and (nl or hay[sp] != '\n')) self.addThread(&self.l2, th.pc + 1, th.c, hay, sp + 1),
                    .match => {
                        matched = true;
                        mejor = .{ .ini = th.c[0], .fin = th.c[1], .slots = th.c };
                        break;
                    },
                    else => {},
                }
            }
            if (matched and self.l2.n == 0) return mejor;
            if (sp == hay.len) break;
            std.mem.swap(List, &self.l1, &self.l2);
            sp += 1;
        }
        if (matched) return mejor;
        return null;
    }

    pub fn find(self: *Regex, hay: []const u8) ?Match {
        return self.findFrom(hay, 0);
    }

    pub fn isMatch(self: *Regex, hay: []const u8) bool {
        return self.find(hay) != null;
    }

    // Indice (1-based) del grupo con nombre, o null si no existe.
    pub fn indiceNombre(self: *const Regex, nombre: []const u8) ?u8 {
        for (self.names) |nm| {
            if (std.mem.eql(u8, nm.nombre, nombre)) return nm.num;
        }
        return null;
    }

    pub fn iter(self: *Regex, hay: []const u8) Iter {
        return .{ .re = self, .hay = hay };
    }

    // Reemplaza todas las coincidencias; en `rep` expande $0..$20, ${n} y $$.
    pub fn replaceAll(self: *Regex, gpa: std.mem.Allocator, hay: []const u8, rep: []const u8) !Replace {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(gpa);
        var pos: usize = 0;
        var n: usize = 0;
        while (self.findFrom(hay, pos)) |m| {
            try out.appendSlice(gpa, hay[pos..m.ini]);
            try expande(gpa, &out, hay, rep, m, self);
            n += 1;
            if (m.fin > m.ini) {
                pos = m.fin;
            } else {
                if (m.fin >= hay.len) {
                    pos = m.fin;
                    break;
                }
                try out.append(gpa, hay[m.fin]);
                pos = m.fin + 1;
            }
        }
        try out.appendSlice(gpa, hay[pos..]);
        return .{ .out = try out.toOwnedSlice(gpa), .n = n };
    }
};

pub const Replace = struct { out: []u8, n: usize };

fn escribeGrupo(gpa: std.mem.Allocator, out: *std.ArrayList(u8), hay: []const u8, m: Match, g: usize) !void {
    if (m.grupo(g)) |sp| try out.appendSlice(gpa, hay[sp.ini..sp.fin]);
}

fn resuelveNombre(re: ?*const Regex, s: []const u8) ?usize {
    if (re) |r| {
        if (r.indiceNombre(s)) |n| return n;
    }
    return null;
}

pub fn expande(gpa: std.mem.Allocator, out: *std.ArrayList(u8), hay: []const u8, rep: []const u8, m: Match, re: ?*const Regex) !void {
    var i: usize = 0;
    while (i < rep.len) {
        const c = rep[i];
        if (c != '$') {
            try out.append(gpa, c);
            i += 1;
            continue;
        }
        if (i + 1 >= rep.len) {
            try out.append(gpa, '$');
            i += 1;
            continue;
        }
        const d = rep[i + 1];
        if (d == '$') {
            try out.append(gpa, '$');
            i += 2;
            continue;
        }
        if (d == '{') {
            var j = i + 2;
            var num: usize = 0;
            var hayd = false;
            while (j < rep.len and esDigito(rep[j])) {
                num = num * 10 + (rep[j] - '0');
                j += 1;
                hayd = true;
            }
            if (hayd and j < rep.len and rep[j] == '}') {
                try escribeGrupo(gpa, out, hay, m, num);
                i = j + 1;
                continue;
            }
            // ${nombre}
            if (j < rep.len and (esAlfa(rep[j]) or rep[j] == '_')) {
                const ini = j;
                while (j < rep.len and (esAlfa(rep[j]) or esDigito(rep[j]) or rep[j] == '_')) j += 1;
                if (j < rep.len and rep[j] == '}') {
                    if (resuelveNombre(re, rep[ini..j])) |gnum| {
                        try escribeGrupo(gpa, out, hay, m, gnum);
                        i = j + 1;
                        continue;
                    }
                }
            }
            try out.append(gpa, '$');
            i += 1;
            continue;
        }
        if (esDigito(d)) {
            // Digitos codiciosos: `$12` = grupo 12 (para 1..9 no cambia).
            var j = i + 1;
            var num: usize = 0;
            while (j < rep.len and esDigito(rep[j])) {
                num = num * 10 + (rep[j] - '0');
                j += 1;
            }
            try escribeGrupo(gpa, out, hay, m, num);
            i = j;
            continue;
        }
        if (esAlfa(d) or d == '_') {
            // $nombre (identificador [A-Za-z_][A-Za-z0-9_]*)
            var j = i + 1;
            while (j < rep.len and (esAlfa(rep[j]) or esDigito(rep[j]) or rep[j] == '_')) j += 1;
            if (resuelveNombre(re, rep[i + 1 .. j])) |gnum| {
                try escribeGrupo(gpa, out, hay, m, gnum);
                i = j;
                continue;
            }
            // Nombre inexistente: '$' literal (sigue como texto).
            try out.append(gpa, '$');
            i += 1;
            continue;
        }
        try out.append(gpa, '$');
        i += 1;
    }
}

// Iterador de matches (no se cuelga con matches vacios: avanza 1).
pub const Iter = struct {
    re: *Regex,
    hay: []const u8,
    pos: usize = 0,
    fin: bool = false,

    pub fn next(self: *Iter) ?Match {
        if (self.fin) return null;
        const m = self.re.findFrom(self.hay, self.pos) orelse {
            self.fin = true;
            return null;
        };
        if (m.fin > m.ini) {
            self.pos = m.fin;
        } else {
            if (m.fin >= self.hay.len) self.fin = true;
            self.pos = m.fin + 1;
        }
        return m;
    }
};

// ---------- API publica ----------

pub fn compile(gpa: std.mem.Allocator, pat: []const u8, opt: Options) !Regex {
    if (pat.len == 0) return error.PatronVacio;
    if (pat.len > MAX_PAT) return error.PatronLargo;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    var p = P{
        .gpa = gpa,
        .pat = pat,
        .ci = opt.ci,
        .dotall = opt.dotall,
        .multiline = opt.multiline,
        .arena = arena.allocator(),
        .classes = .empty,
    };
    defer p.classes.deinit(gpa);
    const ast = try p.parseAlt();
    if (p.pos != pat.len) return error.RegexInvalido;

    var c = C{ .gpa = gpa, .prog = .empty };
    errdefer c.prog.deinit(gpa);
    errdefer {
        for (c.subs.items) |s| gpa.free(s.prog);
        c.subs.deinit(gpa);
    }
    try c.add(.{ .save = 0 });
    try c.emit(ast);
    try c.add(.{ .save = 1 }); // cierra el match completo
    try c.add(.{ .match = {} });
    const prog = try c.prog.toOwnedSlice(gpa);
    errdefer gpa.free(prog);
    const clases = try gpa.dupe(Cls, p.classes.items);
    errdefer gpa.free(clases);

    // Sub-programas de lookaround + scratch para evaluarlos.
    const subs = try c.subs.toOwnedSlice(gpa);
    errdefer {
        for (subs) |s| gpa.free(s.prog);
        gpa.free(subs);
    }
    const la = try gpa.alloc(LaScratch, subs.len);
    var la_own: usize = 0;
    errdefer {
        for (la[0..la_own]) |x| {
            gpa.free(x.a.t);
            gpa.free(x.a.vis);
            gpa.free(x.b.t);
            gpa.free(x.b.vis);
            gpa.free(x.st);
        }
        gpa.free(la);
    }
    for (subs, 0..) |s, i| {
        const m = s.prog.len;
        const at = try gpa.alloc(u32, m);
        errdefer gpa.free(at);
        const av = try gpa.alloc(bool, m);
        errdefer gpa.free(av);
        const bt = try gpa.alloc(u32, m);
        errdefer gpa.free(bt);
        const bv = try gpa.alloc(bool, m);
        errdefer gpa.free(bv);
        const st = try gpa.alloc(u32, 2 * m + 4);
        errdefer gpa.free(st);
        la[i] = .{ .a = .{ .t = at, .vis = av }, .b = .{ .t = bt, .vis = bv }, .st = st };
        la_own = i + 1;
    }

    const n = prog.len;
    const l1t = try gpa.alloc(Thread, n);
    errdefer gpa.free(l1t);
    const l1v = try gpa.alloc(bool, n);
    errdefer gpa.free(l1v);
    const l2t = try gpa.alloc(Thread, n);
    errdefer gpa.free(l2t);
    const l2v = try gpa.alloc(bool, n);
    errdefer gpa.free(l2v);
    const stack = try gpa.alloc(Pend, 2 * n + 4);
    errdefer gpa.free(stack);

    // Nombres de grupos (copias owned; el patron original puede morir).
    const names = try gpa.alloc(Nombre, p.names.items.len);
    var i_own: usize = 0;
    errdefer {
        for (names[0..i_own]) |nm| gpa.free(nm.nombre);
        gpa.free(names);
    }
    for (p.names.items, 0..) |nm, i| {
        const d = try gpa.dupe(u8, nm.nombre);
        names[i] = .{ .nombre = d, .num = nm.num };
        i_own = i + 1;
    }

    return .{
        .gpa = gpa,
        .prog = prog,
        .classes = clases,
        .names = names,
        .subs = subs,
        .la = la,
        .l1 = .{ .t = l1t, .vis = l1v },
        .l2 = .{ .t = l2t, .vis = l2v },
        .pend = stack,
    };
}

pub fn msgDe(err: anyerror) []const u8 {
    return switch (err) {
        error.PatronVacio => "Invalid params: pattern vacío.",
        error.PatronLargo => "Invalid params: pattern demasiado largo (max 1000).",
        error.RegexGrupo => "regex: '(' sin cerrar.",
        error.RegexClase => "regex: '[' sin cerrar.",
        error.RegexCuant => "regex: cuantificador (* + ? {}) sin nada antes.",
        error.RegexProfundo => "regex: anidamiento demasiado profundo.",
        error.RegexGrande => "regex: patrón demasiado complejo (acorta repeticiones).",
        error.RegexLookbehind => "regex: lookbehind debe tener longitud acotada ((?<=ab), (?<=a{1,3}); no (?<=a+)).",
        error.RegexInvalido => "regex: patrón inválido (¿paréntesis/corchete suelto?).",
        else => "regex: error de patrón.",
    };
}
