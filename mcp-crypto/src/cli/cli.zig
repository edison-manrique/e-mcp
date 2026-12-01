// CLI efímero: 1 llamada = 1 proceso, imprime JSON y termina.
// Sin argumentos el binario es servidor MCP (ver main.zig). Con argumentos
// ejecuta una vez (ideal para orquestadores). Errores -> stderr, código != 0.

const std = @import("std");
const Io = std.Io;
const jsonw = @import("../core/jsonw.zig");
const bc = @import("../bc/tool.zig");
const ayuda = @import("../ayuda.zig");
const registro = @import("../registro.zig");

const FLAGS = [_][]const u8{
    "--help",      "--help-topic",  "--version",        "--derivar",         "--generar",
    "--mnemonico", "--firmar",      "--verificar",      "--mensaje",         "--mensaje-hex",
    "--aux",       "--firma",       "--frase",          "--palabras",        "--passphrase",
    "--idioma",    "--ruta",        "--cuenta",         "--cambio",          "--indice",
    "--vanity",    "--puzzle",      "--entropia",       "--clave",           "--tipo",
    "--cantidad",  "--comprimida",  "--no-comprimida",  "--patron",          "--patrones",
    "--empieza",   "--prefijo",     "--termina",        "--sufijo",          "--contiene",
    "--modo",      "--sensible",    "--mayusculas",     "--insensitivo",     "--minusculas",
    "--segundos",  "--max-time",    "--max-intentos",   "--max-iteraciones", "--hilos",
    "--semilla",   "--semilla-hex", "--pubkey",         "--rango",           "--bits",
    "--dist-bits", "--jump-size",   "--punto-mul",      "--punto-add",       "--punto-suma",
    "--punto-neg", "--punto-sub",   "--punto-resta",    "--punto-div",       "--hexagono",
    "--escalar",   "--divisor",     "--pubkey-a",       "--pubkey-b",        "--y-impar",
    "--cifrar",    "--descifrar",   "--poly1305",       "--algoritmo",       "--nonce",
    "--texto",     "--texto-hex",   "--ciphertext-hex", "--combinado-hex",   "--aad",
    "--aad-hex",   "--tag",         "--archivo",        "--salida",
};

const clave = bc.clave;
const vanity = bc.vanity;
const puzzle = bc.puzzle;
const punto = bc.punto;
const aead = bc.aead;
const entropia = bc.entropy;
const BigInt256 = bc.secp.BigInt256;

const Opts = struct {
    clave: ?[]const u8 = null,
    tipo: []const u8 = "p2pkh",
    cantidad: i64 = 1,
    comprimida: bool = true,
    patron: ?[]const u8 = null,
    patrones: ?[]const u8 = null,
    patron_de_modo: bool = false,
    modo: []const u8 = "prefijo",
    sensible: bool = false,
    segundos: ?i64 = null,
    max_intentos: i64 = 0,
    max_iteraciones: i64 = 0,
    hilos: i64 = 0,
    semilla: ?[]const u8 = null,
    semilla_hex: ?[]const u8 = null,
    pubkey: ?[]const u8 = null,
    rango: ?[]const u8 = null,
    bits: ?i64 = null,
    dist_bits: i64 = 0,
    jump_size: i64 = 0,
    mnemonico: ?[]const u8 = null,
    tipo_dado: bool = false,
    palabras: ?i64 = null,
    passphrase: ?[]const u8 = null,
    idioma: ?[]const u8 = null,
    ruta: ?[]const u8 = null,
    cuenta: i64 = 0,
    cambio: i64 = 0,
    indice: i64 = 0,
    mensaje: ?[]const u8 = null,
    mensaje_hex: ?[]const u8 = null,
    aux: ?[]const u8 = null,
    firma: ?[]const u8 = null,
    pubkey_a: ?[]const u8 = null,
    pubkey_b: ?[]const u8 = null,
    escalar: ?[]const u8 = null,
    divisor: ?[]const u8 = null,
    y_impar: bool = false,
    algoritmo: []const u8 = "xchacha20poly1305",
    algoritmo_set: bool = false,
    nonce: ?[]const u8 = null,
    archivo: ?[]const u8 = null,
    salida: ?[]const u8 = null,
    texto: ?[]const u8 = null,
    texto_hex: ?[]const u8 = null,
    ciphertext_hex: ?[]const u8 = null,
    combinado_hex: ?[]const u8 = null,
    aad: ?[]const u8 = null,
    aad_hex: ?[]const u8 = null,
    tag: ?[]const u8 = null,
};

const Modo = enum { ninguno, derivar, generar, mnemonico, firmar, verificar, vanity, puzzle, entropia, cifrar, descifrar, poly1305, punto_mul, punto_add, punto_neg, punto_sub, punto_div, hexagono };

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn fail(io: Io, msg: []const u8) u8 {
    var buf: [1024]u8 = undefined;
    var fw = Io.File.stderr().writer(io, &buf);
    const e = &fw.interface;
    e.writeAll("error: ") catch {};
    e.writeAll(msg) catch {};
    e.writeAll("\n") catch {};
    e.flush() catch {};
    return 2;
}

/// Error de patrón con el alfabeto del tipo concreto (mejor que el genérico).
fn failPatron(io: Io, tipo: clave.Tipo, e: anyerror) u8 {
    var buf: [320]u8 = undefined;
    const msg = switch (e) {
        error.InvalidBase58Char, error.InvalidBech32Char, error.InvalidHexChar => std.fmt.bufPrint(
            &buf,
            "Patrón inválido para {s}: usa {s}.",
            .{ clave.tipoNombre(tipo), clave.alfabetoTipo(tipo) },
        ) catch bc.msgFor(e),
        else => bc.msgFor(e),
    };
    return fail(io, msg);
}

fn emit(io: Io, gpa: std.mem.Allocator, json: []const u8) u8 {
    _ = gpa;
    var buf: [4096]u8 = undefined;
    var fw = Io.File.stdout().writer(io, &buf);
    const o = &fw.interface;
    o.writeAll(json) catch return 2;
    o.writeAll("\n") catch return 2;
    o.flush() catch return 2;
    return 0;
}

fn splitCsv(s: []const u8, out: [][]const u8) usize {
    var n: usize = 0;
    var start: usize = 0;
    var i: usize = 0;
    while (i <= s.len) : (i += 1) {
        if (i == s.len or s[i] == ',') {
            const part = std.mem.trim(u8, s[start..i], " \t");
            if (n < out.len and part.len > 0) {
                out[n] = part;
                n += 1;
            }
            start = i + 1;
        }
    }
    return n;
}

pub fn run(io: Io, gpa: std.mem.Allocator, args: []const []const u8) !u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    if (args.len == 0) return 2;

    var mode: Modo = .ninguno;
    var o = Opts{};
    var help_all = false;
    var help_topic: ?[]const u8 = null;

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (eq(a, "--help") or eq(a, "-h") or eq(a, "help")) {
            if (i + 1 < args.len and args[i + 1].len > 0 and args[i + 1][0] != '-') {
                if (ayuda.topicMd(args[i + 1]) != null) {
                    help_topic = args[i + 1];
                    i += 1;
                } else {
                    help_all = true;
                }
            } else {
                help_all = true;
            }
        } else if (eq(a, "--version") or eq(a, "-V")) {
            var vbuf: [128]u8 = undefined;
            const v = std.fmt.bufPrint(&vbuf, "{s} {s}", .{ registro.NOMBRE, registro.VERSION }) catch return 2;
            return emit(io, arena, v);
        } else if (eq(a, "--help-topic")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --help-topic");
            help_topic = args[i];
        } else if (eq(a, "--derivar")) {
            mode = .derivar;
        } else if (eq(a, "--generar")) {
            mode = .generar;
        } else if (eq(a, "--mnemonico")) {
            mode = .mnemonico;
        } else if (eq(a, "--firmar")) {
            mode = .firmar;
        } else if (eq(a, "--verificar")) {
            mode = .verificar;
        } else if (eq(a, "--mensaje")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --mensaje");
            o.mensaje = args[i];
        } else if (eq(a, "--mensaje-hex") or eq(a, "--mensaje_hex")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --mensaje-hex");
            o.mensaje_hex = args[i];
        } else if (eq(a, "--aux")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --aux");
            o.aux = args[i];
        } else if (eq(a, "--firma")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --firma");
            o.firma = args[i];
        } else if (eq(a, "--frase")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --frase");
            o.mnemonico = args[i];
        } else if (eq(a, "--palabras")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --palabras");
            o.palabras = std.fmt.parseInt(i64, args[i], 10) catch return fail(io, "palabras invalidas");
        } else if (eq(a, "--passphrase")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --passphrase");
            o.passphrase = args[i];
        } else if (eq(a, "--idioma")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --idioma");
            o.idioma = args[i];
        } else if (eq(a, "--ruta")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --ruta");
            o.ruta = args[i];
        } else if (eq(a, "--cuenta")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --cuenta");
            o.cuenta = std.fmt.parseInt(i64, args[i], 10) catch return fail(io, "cuenta invalida");
        } else if (eq(a, "--cambio")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --cambio");
            o.cambio = std.fmt.parseInt(i64, args[i], 10) catch return fail(io, "cambio invalido");
        } else if (eq(a, "--indice")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --indice");
            o.indice = std.fmt.parseInt(i64, args[i], 10) catch return fail(io, "indice invalido");
        } else if (eq(a, "--vanity")) {
            mode = .vanity;
        } else if (eq(a, "--puzzle")) {
            mode = .puzzle;
        } else if (eq(a, "--entropia") or eq(a, "--entropy")) {
            mode = .entropia;
        } else if (eq(a, "--cifrar")) {
            mode = .cifrar;
        } else if (eq(a, "--descifrar")) {
            mode = .descifrar;
        } else if (eq(a, "--poly1305")) {
            mode = .poly1305;
        } else if (eq(a, "--algoritmo")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --algoritmo");
            o.algoritmo = args[i];
            o.algoritmo_set = true;
        } else if (eq(a, "--archivo")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --archivo");
            o.archivo = args[i];
        } else if (eq(a, "--salida")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --salida");
            o.salida = args[i];
        } else if (eq(a, "--nonce")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --nonce");
            o.nonce = args[i];
        } else if (eq(a, "--texto")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --texto");
            o.texto = args[i];
        } else if (eq(a, "--texto-hex") or eq(a, "--texto_hex")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --texto-hex");
            o.texto_hex = args[i];
        } else if (eq(a, "--ciphertext-hex") or eq(a, "--ciphertext_hex")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --ciphertext-hex");
            o.ciphertext_hex = args[i];
        } else if (eq(a, "--combinado-hex") or eq(a, "--combinado_hex")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --combinado-hex");
            o.combinado_hex = args[i];
        } else if (eq(a, "--aad")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --aad");
            o.aad = args[i];
        } else if (eq(a, "--aad-hex") or eq(a, "--aad_hex")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --aad-hex");
            o.aad_hex = args[i];
        } else if (eq(a, "--tag")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --tag");
            o.tag = args[i];
        } else if (eq(a, "--clave")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --clave");
            o.clave = args[i];
        } else if (eq(a, "--tipo")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --tipo");
            o.tipo = args[i];
            o.tipo_dado = true;
        } else if (eq(a, "--cantidad")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --cantidad");
            o.cantidad = std.fmt.parseInt(i64, args[i], 10) catch return fail(io, "cantidad invalida");
        } else if (eq(a, "--comprimida")) {
            o.comprimida = true;
        } else if (eq(a, "--no-comprimida")) {
            o.comprimida = false;
        } else if (eq(a, "--patron")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --patron");
            o.patron = args[i];
        } else if (eq(a, "--patrones")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --patrones");
            o.patrones = args[i];
        } else if (eq(a, "--empieza") or eq(a, "--prefijo")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --empieza");
            o.patron = args[i];
            o.patron_de_modo = true;
            o.modo = "prefijo";
        } else if (eq(a, "--termina") or eq(a, "--sufijo")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --termina");
            o.patron = args[i];
            o.patron_de_modo = true;
            o.modo = "sufijo";
        } else if (eq(a, "--contiene")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --contiene");
            o.patron = args[i];
            o.patron_de_modo = true;
            o.modo = "contiene";
        } else if (eq(a, "--modo")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --modo");
            o.modo = args[i];
        } else if (eq(a, "--sensible") or eq(a, "--mayusculas")) {
            o.sensible = true;
        } else if (eq(a, "--insensitivo") or eq(a, "--minusculas")) {
            o.sensible = false;
        } else if (eq(a, "--segundos") or eq(a, "--max-time") or eq(a, "--max_time")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --segundos");
            o.segundos = std.fmt.parseInt(i64, args[i], 10) catch return fail(io, "segundos invalidos");
        } else if (eq(a, "--max-intentos") or eq(a, "--max_intentos")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --max-intentos");
            o.max_intentos = std.fmt.parseInt(i64, args[i], 10) catch return fail(io, "max-intentos invalido");
        } else if (eq(a, "--max-iteraciones") or eq(a, "--max_iteraciones")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --max-iteraciones");
            o.max_iteraciones = std.fmt.parseInt(i64, args[i], 10) catch return fail(io, "max-iteraciones invalido");
        } else if (eq(a, "--hilos")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --hilos");
            o.hilos = std.fmt.parseInt(i64, args[i], 10) catch return fail(io, "hilos invalidos");
        } else if (eq(a, "--semilla")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --semilla");
            o.semilla = args[i];
        } else if (eq(a, "--semilla-hex") or eq(a, "--semilla_hex")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --semilla-hex");
            o.semilla_hex = args[i];
        } else if (eq(a, "--pubkey")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --pubkey");
            o.pubkey = args[i];
        } else if (eq(a, "--rango")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --rango");
            o.rango = args[i];
        } else if (eq(a, "--bits")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --bits");
            o.bits = std.fmt.parseInt(i64, args[i], 10) catch return fail(io, "bits invalidos");
        } else if (eq(a, "--dist-bits") or eq(a, "--dist_bits")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --dist-bits");
            o.dist_bits = std.fmt.parseInt(i64, args[i], 10) catch return fail(io, "dist-bits invalido");
        } else if (eq(a, "--jump-size") or eq(a, "--jump_size")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --jump-size");
            o.jump_size = std.fmt.parseInt(i64, args[i], 10) catch return fail(io, "jump-size invalido");
        } else if (eq(a, "--punto-mul") or eq(a, "--punto_mul")) {
            mode = .punto_mul;
        } else if (eq(a, "--punto-add") or eq(a, "--punto-suma") or eq(a, "--punto_add") or eq(a, "--punto_suma")) {
            mode = .punto_add;
        } else if (eq(a, "--punto-neg") or eq(a, "--punto_neg")) {
            mode = .punto_neg;
        } else if (eq(a, "--punto-sub") or eq(a, "--punto-resta") or eq(a, "--punto_sub") or eq(a, "--punto_resta")) {
            mode = .punto_sub;
        } else if (eq(a, "--punto-div") or eq(a, "--punto_div")) {
            mode = .punto_div;
        } else if (eq(a, "--hexagono") or eq(a, "--hexágono")) {
            mode = .hexagono;
        } else if (eq(a, "--escalar") or eq(a, "--k")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --escalar");
            o.escalar = args[i];
        } else if (eq(a, "--divisor") or eq(a, "--m")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --divisor");
            o.divisor = args[i];
        } else if (eq(a, "--pubkey-a") or eq(a, "--pubkey_a")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --pubkey-a");
            o.pubkey_a = args[i];
        } else if (eq(a, "--pubkey-b") or eq(a, "--pubkey_b")) {
            i += 1;
            if (i >= args.len) return fail(io, "falta el valor de --pubkey-b");
            o.pubkey_b = args[i];
        } else if (eq(a, "--y-impar") or eq(a, "--y_impar")) {
            o.y_impar = true;
        } else {
            var sbuf: [512]u8 = undefined;
            const sug = ayuda.sugerir(a, FLAGS[0..]);
            const msg = if (sug) |s|
                std.fmt.bufPrint(&sbuf, "argumento desconocido: {s} (¿quisiste decir {s}?; usa --help)", .{ a, s }) catch "argumento desconocido (usa --help)"
            else
                std.fmt.bufPrint(&sbuf, "argumento desconocido: {s} (usa --help)", .{a}) catch "argumento desconocido (usa --help)";
            return fail(io, msg);
        }
    }

    if (help_all) {
        _ = emit(io, arena, ayuda.USAGE_CLI);
        return 0;
    }
    if (help_topic) |tp| {
        const md = ayuda.topicMd(tp) orelse {
            var tbuf: [512]u8 = undefined;
            const msg = std.fmt.bufPrint(&tbuf, "tema desconocido: {s} (temas: {s})", .{ tp, ayuda.TOPICS }) catch "tema desconocido";
            return fail(io, msg);
        };
        _ = emit(io, arena, md);
        return 0;
    }

    // `--frase` sin modo implica el modo mnemonico.
    if (mode == .ninguno and o.mnemonico != null) mode = .mnemonico;

    return switch (mode) {
        .ninguno => fail(io, "elige --derivar, --generar, --mnemonico, --firmar, --verificar, --vanity, --puzzle, --entropia, --cifrar, --descifrar, --poly1305, --punto-mul/--punto-add/--punto-sub/--punto-neg/--punto-div o --hexagono (o --help)"),
        .derivar => doDerivar(io, arena, &o),
        .generar => doGenerar(io, arena, &o),
        .mnemonico => doMnemonico(io, arena, &o),
        .firmar => doFirmar(io, arena, &o),
        .verificar => doVerificar(io, arena, &o),
        .vanity => doVanity(io, arena, &o),
        .puzzle => doPuzzle(io, arena, &o),
        .entropia => doEntropia(io, arena),
        .cifrar => doCifrar(io, arena, &o),
        .descifrar => doDescifrar(io, arena, &o),
        .poly1305 => doPoly1305(io, arena, &o),
        .punto_mul => doPuntoMul(io, arena, &o),
        .punto_add => doPuntoAdd(io, arena, &o),
        .punto_neg => doPuntoNeg(io, arena, &o),
        .punto_sub => doPuntoSub(io, arena, &o),
        .punto_div => doPuntoDiv(io, arena, &o),
        .hexagono => doHexagono(io, arena, &o),
    };
}

fn doEntropia(io: Io, arena: std.mem.Allocator) u8 {
    const s = bc.entropy.salud(io);
    var ftxt: [192]u8 = undefined;
    const fuentes = s.fuentes.lista(&ftxt);

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writeEntropia(&aw.writer, s, fuentes) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn parseHexExact(comptime n: usize, s: []const u8) ![n]u8 {
    const t = bc.hex.trim0x(std.mem.trim(u8, s, " \t\r\n"));
    if (t.len != 2 * n) return error.LongitudInvalida;
    var out: [n]u8 = undefined;
    for (0..n) |i| {
        const hi = bc.hex.hexVal(t[2 * i]) orelse return error.HexInvalido;
        const lo = bc.hex.hexVal(t[2 * i + 1]) orelse return error.HexInvalido;
        out[i] = (hi << 4) | lo;
    }
    return out;
}

fn parseHexAlloc(arena: std.mem.Allocator, s: []const u8, max: usize) ![]const u8 {
    const t = bc.hex.trim0x(std.mem.trim(u8, s, " \t\r\n"));
    if (t.len % 2 != 0) return error.HexInvalido;
    const n = t.len / 2;
    if (n > max) return error.EntradaInvalida;
    const out = try arena.alloc(u8, n);
    for (0..n) |i| {
        const hi = bc.hex.hexVal(t[2 * i]) orelse return error.HexInvalido;
        const lo = bc.hex.hexVal(t[2 * i + 1]) orelse return error.HexInvalido;
        out[i] = (hi << 4) | lo;
    }
    return out;
}

fn textoAlloc(arena: std.mem.Allocator, s: []const u8, max: usize) ![]const u8 {
    if (s.len > max) return error.EntradaInvalida;
    const out = try arena.alloc(u8, s.len);
    @memcpy(out, s);
    return out;
}

fn fillRandom(io: Io, out: []u8) void {
    var sem: entropia.Origen = undefined;
    entropia.resolver(io, &sem, null, null);
    var rng = bc.secp.rng.ChaCha20Rng.init(.{
        .manual_seed_hex = sem.semillaHex(),
        .extra_entropy = sem.extraEntropia(),
        .thread_id = 0,
    });
    rng.fillBytes(out);
}

fn doCifrar(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const algo = aead.parseAlgoritmo(o.algoritmo) orelse return fail(io, bc.msgFor(error.AlgoritmoInvalido));
    if (o.hilos < 0 or o.hilos > bc.MAX_HILOS) return fail(io, bc.msgFor(error.HilosInvalidos));
    const hilos: usize = @intCast(o.hilos);

    var key_gen = false;
    const key = if (o.clave) |s|
        parseHexExact(32, s) catch |e| return fail(io, bc.msgFor(e))
    else blk: {
        var k: [32]u8 = undefined;
        fillRandom(io, &k);
        key_gen = true;
        break :blk k;
    };

    const aad = if (o.aad_hex) |s|
        parseHexAlloc(arena, s, bc.MAX_AEAD_BYTES) catch |e| return fail(io, bc.msgFor(e))
    else if (o.aad) |s|
        textoAlloc(arena, s, bc.MAX_AEAD_BYTES) catch |e| return fail(io, bc.msgFor(e))
    else
        "";
    if (!aead.esAead(algo) and aad.len > 0) return fail(io, bc.msgFor(error.AadSinAead));

    if (o.archivo) |ruta| {
        if (o.texto != null or o.texto_hex != null) return fail(io, "usa --archivo o --texto/--texto-hex, no ambos");
        const salida = if (o.salida) |s|
            if (s.len > 0) s else bc.filecrypto.salidaPorDefecto(arena, ruta, true) catch return fail(io, "sin memoria")
        else
            bc.filecrypto.salidaPorDefecto(arena, ruta, true) catch return fail(io, "sin memoria");
        var n12: [12]u8 = undefined;
        var n24: [24]u8 = undefined;
        var nonce_gen = false;
        const nonce: []const u8 = if (aead.esX(algo)) blk: {
            if (o.nonce) |s| {
                n24 = parseHexExact(24, s) catch |e| return fail(io, bc.msgFor(e));
            } else {
                fillRandom(io, &n24);
                nonce_gen = true;
            }
            break :blk n24[0..24];
        } else blk: {
            if (o.nonce) |s| {
                n12 = parseHexExact(12, s) catch |e| return fail(io, bc.msgFor(e));
            } else {
                fillRandom(io, &n12);
                nonce_gen = true;
            }
            break :blk n12[0..12];
        };
        const res = bc.filecrypto.cifrarArchivo(io, arena, ruta, salida, algo, &key, nonce, aad, hilos) catch |e| return fail(io, bc.msgFor(e));
        var aw: Io.Writer.Allocating = .init(arena);
        defer aw.deinit();
        jsonw.writeCifrarArchivo(&aw.writer, &res, key_gen, nonce_gen) catch |e| return fail(io, bc.msgFor(e));
        return emit(io, arena, aw.written());
    }

    const pt = if (o.texto_hex) |s|
        parseHexAlloc(arena, s, bc.MAX_AEAD_BYTES) catch |e| return fail(io, bc.msgFor(e))
    else if (o.texto) |s|
        textoAlloc(arena, s, bc.MAX_AEAD_BYTES) catch |e| return fail(io, bc.msgFor(e))
    else
        return fail(io, "falta --texto, --texto-hex o --archivo");

    const ct = arena.alloc(u8, pt.len) catch return fail(io, "sin memoria");
    var tag: [16]u8 = undefined;
    var n12: [12]u8 = undefined;
    var n24: [24]u8 = undefined;
    var nonce_gen = false;

    if (aead.esX(algo)) {
        if (o.nonce) |s| {
            n24 = parseHexExact(24, s) catch |e| return fail(io, bc.msgFor(e));
        } else {
            fillRandom(io, &n24);
            nonce_gen = true;
        }
        if (aead.esAead(algo)) {
            aead.xchacha20poly1305_encrypt(&key, &n24, aad, pt, ct, &tag) catch |e| return fail(io, bc.msgFor(e));
        } else {
            aead.xchacha20_xor(&key, &n24, 0, pt, ct) catch |e| return fail(io, bc.msgFor(e));
        }
    } else {
        if (o.nonce) |s| {
            n12 = parseHexExact(12, s) catch |e| return fail(io, bc.msgFor(e));
        } else {
            fillRandom(io, &n12);
            nonce_gen = true;
        }
        if (aead.esAead(algo)) {
            aead.chacha20poly1305_encrypt(&key, &n12, aad, pt, ct, &tag) catch |e| return fail(io, bc.msgFor(e));
        } else {
            aead.chacha20_xor(&key, &n12, 0, pt, ct) catch |e| return fail(io, bc.msgFor(e));
        }
    }

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    const nonce: []const u8 = if (aead.esX(algo)) &n24 else &n12;
    jsonw.writeCifrar(&aw.writer, aead.nombreAlgoritmo(algo), &key, nonce, aad, ct, if (aead.esAead(algo)) &tag else null, key_gen, nonce_gen) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doDescifrar(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    if (o.hilos < 0 or o.hilos > bc.MAX_HILOS) return fail(io, bc.msgFor(error.HilosInvalidos));
    const hilos: usize = @intCast(o.hilos);

    const key = if (o.clave) |s|
        parseHexExact(32, s) catch |e| return fail(io, bc.msgFor(e))
    else
        return fail(io, "falta --clave");

    const aad = if (o.aad_hex) |s|
        parseHexAlloc(arena, s, bc.MAX_AEAD_BYTES) catch |e| return fail(io, bc.msgFor(e))
    else if (o.aad) |s|
        textoAlloc(arena, s, bc.MAX_AEAD_BYTES) catch |e| return fail(io, bc.msgFor(e))
    else
        "";

    if (o.archivo) |ruta| {
        if (o.combinado_hex != null or o.ciphertext_hex != null or o.tag != null or o.texto != null or o.texto_hex != null) {
            return fail(io, "usa --archivo o los campos hex/texto, no ambos");
        }
        const salida = if (o.salida) |s|
            if (s.len > 0) s else bc.filecrypto.salidaPorDefecto(arena, ruta, false) catch return fail(io, "sin memoria")
        else
            bc.filecrypto.salidaPorDefecto(arena, ruta, false) catch return fail(io, "sin memoria");
        var algo_esp: ?aead.Algoritmo = null;
        if (o.algoritmo_set) {
            algo_esp = aead.parseAlgoritmo(o.algoritmo) orelse return fail(io, bc.msgFor(error.AlgoritmoInvalido));
        }
        var nonce_esp: ?[]const u8 = null;
        if (o.nonce) |s| {
            nonce_esp = parseHexAlloc(arena, s, aead.XNONCE_BYTES) catch |e| return fail(io, bc.msgFor(e));
        }
        const res = bc.filecrypto.descifrarArchivo(io, arena, ruta, salida, &key, algo_esp, nonce_esp, aad, hilos) catch |e| return fail(io, bc.msgFor(e));
        var aw: Io.Writer.Allocating = .init(arena);
        defer aw.deinit();
        jsonw.writeDescifrarArchivo(&aw.writer, &res) catch |e| return fail(io, bc.msgFor(e));
        return emit(io, arena, aw.written());
    }

    const algo = aead.parseAlgoritmo(o.algoritmo) orelse return fail(io, bc.msgFor(error.AlgoritmoInvalido));
    if (!aead.esAead(algo) and aad.len > 0) return fail(io, bc.msgFor(error.AadSinAead));

    var ct: []const u8 = undefined;
    var tag: [16]u8 = undefined;
    if (aead.esAead(algo)) {
        if (o.combinado_hex) |s| {
            const all = parseHexAlloc(arena, s, bc.MAX_AEAD_BYTES + 16) catch |e| return fail(io, bc.msgFor(e));
            if (all.len < 16) return fail(io, bc.msgFor(error.TagInvalido));
            ct = all[0 .. all.len - 16];
            @memcpy(&tag, all[all.len - 16 ..]);
        } else {
            ct = if (o.ciphertext_hex) |s|
                parseHexAlloc(arena, s, bc.MAX_AEAD_BYTES) catch |e| return fail(io, bc.msgFor(e))
            else
                return fail(io, "falta --combinado-hex o --ciphertext-hex");
            const tag_s = o.tag orelse return fail(io, "falta --tag (16 bytes hex)");
            tag = parseHexExact(16, tag_s) catch |e| return fail(io, bc.msgFor(e));
        }
    } else {
        ct = if (o.ciphertext_hex) |s|
            parseHexAlloc(arena, s, bc.MAX_AEAD_BYTES) catch |e| return fail(io, bc.msgFor(e))
        else
            return fail(io, "falta --ciphertext-hex");
    }

    const pt = arena.alloc(u8, ct.len) catch return fail(io, "sin memoria");
    var n12: [12]u8 = undefined;
    var n24: [24]u8 = undefined;
    var valido: ?bool = null;

    if (aead.esX(algo)) {
        const s = o.nonce orelse return fail(io, "falta --nonce (24 bytes hex)");
        n24 = parseHexExact(24, s) catch |e| return fail(io, bc.msgFor(e));
        if (aead.esAead(algo)) {
            valido = aead.xchacha20poly1305_decrypt(&key, &n24, aad, ct, &tag, pt) catch |e| return fail(io, bc.msgFor(e));
        } else {
            aead.xchacha20_xor(&key, &n24, 0, ct, pt) catch |e| return fail(io, bc.msgFor(e));
        }
    } else {
        const s = o.nonce orelse return fail(io, "falta --nonce (12 bytes hex)");
        n12 = parseHexExact(12, s) catch |e| return fail(io, bc.msgFor(e));
        if (aead.esAead(algo)) {
            valido = aead.chacha20poly1305_decrypt(&key, &n12, aad, ct, &tag, pt) catch |e| return fail(io, bc.msgFor(e));
        } else {
            aead.chacha20_xor(&key, &n12, 0, ct, pt) catch |e| return fail(io, bc.msgFor(e));
        }
    }

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    if (valido != null and !valido.?) {
        jsonw.writeDescifrar(&aw.writer, aead.nombreAlgoritmo(algo), false, "") catch |e| return fail(io, bc.msgFor(e));
    } else {
        jsonw.writeDescifrar(&aw.writer, aead.nombreAlgoritmo(algo), valido, pt) catch |e| return fail(io, bc.msgFor(e));
    }
    return emit(io, arena, aw.written());
}

fn doPoly1305(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const key = if (o.clave) |s|
        parseHexExact(32, s) catch |e| return fail(io, bc.msgFor(e))
    else
        return fail(io, "falta --clave");
    const msg = if (o.texto_hex) |s|
        parseHexAlloc(arena, s, bc.MAX_AEAD_BYTES) catch |e| return fail(io, bc.msgFor(e))
    else if (o.texto) |s|
        textoAlloc(arena, s, bc.MAX_AEAD_BYTES) catch |e| return fail(io, bc.msgFor(e))
    else
        return fail(io, "falta --texto o --texto-hex");

    const tag = aead.poly1305_mac(&key, msg);
    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writePoly1305(&aw.writer, &key, msg.len, &tag, false) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doDerivar(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const tipo = clave.parseTipo(o.tipo) orelse return fail(io, bc.msgFor(error.TipoInvalido));

    var idioma_arg: ?bc.mnemo.Idioma = null;
    if (o.idioma) |s| idioma_arg = bc.mnemo.parseIdioma(s) orelse return fail(io, bc.msgFor(error.IdiomaInvalido));

    if (o.cuenta < 0 or o.cuenta > bc.mnemo.MAX_INDICE) return fail(io, bc.msgFor(error.RangoInvalido));
    if (o.cambio < 0 or o.cambio > bc.mnemo.MAX_INDICE) return fail(io, bc.msgFor(error.RangoInvalido));
    if (o.indice < 0 or o.indice > bc.mnemo.MAX_INDICE) return fail(io, bc.msgFor(error.RangoInvalido));
    const cuenta: u32 = @intCast(o.cuenta);
    const cambio: u32 = @intCast(o.cambio);
    const indice: u32 = @intCast(o.indice);
    if (o.ruta) |r| if (r.len == 0 or r.len > bc.mnemo.MAX_RUTA) return fail(io, bc.msgFor(error.RutaInvalida));

    var priv: [32]u8 = undefined;
    var origen: ?jsonw.OrigenMnem = null;
    var ruta_buf: [bc.mnemo.MAX_RUTA]u8 = undefined;

    if (o.mnemonico) |frase| {
        if (frase.len == 0 or frase.len > bc.mnemo.MAX_MNEMONICO) return fail(io, bc.msgFor(error.MnemonicoInvalido));
        const passphrase = o.passphrase orelse "";
        if (passphrase.len > bc.mnemo.MAX_PASSPHRASE) return fail(io, bc.msgFor(error.PassphraseInvalida));

        var ebuf: [32]u8 = undefined;
        const dec = bc.mnemo.decodificarFrase(frase, idioma_arg, &ebuf) catch |e| return fail(io, bc.msgFor(e));
        const ruta_txt: []const u8 = if (o.ruta) |r|
            r
        else
            bc.mnemo.rutaEstandar(tipo, cuenta, cambio, indice, &ruta_buf) orelse return fail(io, bc.msgFor(error.RutaInvalida));

        const seed = bc.mnemo.seedDeFrase(frase, passphrase);
        bc.mnemo.privadaDeRuta(&seed, ruta_txt, &priv) catch |e| return fail(io, bc.msgFor(e));
        origen = .{ .frase = frase, .idioma = dec.idioma, .passphrase = passphrase.len > 0, .ruta = ruta_txt };
    } else {
        const s = o.clave orelse return fail(io, "falta --clave (o --frase \"w1 w2 ...\" para un mnemónico)");
        priv = clave.parseClave(s) catch |e| return fail(io, bc.msgFor(e));
    }

    const c = clave.derivarTodo(&priv) catch |e| return fail(io, bc.msgFor(e));

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writeDerivar(&aw.writer, &c, origen) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doGenerar(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const tipo = clave.parseTipo(o.tipo) orelse return fail(io, bc.msgFor(error.TipoInvalido));
    if (o.cantidad < 1 or o.cantidad > bc.MAX_CANTIDAD) return fail(io, bc.msgFor(error.CantidadInvalida));
    const cantidad: usize = @intCast(o.cantidad);
    if (o.semilla) |s| if (s.len > bc.MAX_SEMILLA) return fail(io, bc.msgFor(error.LongitudInvalida));

    var sem: bc.entropy.Origen = undefined;
    bc.entropy.resolver(io, &sem, o.semilla, o.semilla_hex);

    var rng = bc.secp.rng.ChaCha20Rng.init(.{
        .manual_seed_hex = sem.semillaHex(),
        .extra_entropy = sem.extraEntropia(),
        .thread_id = 0,
    });
    const items = arena.alloc(clave.Ligera, cantidad) catch return fail(io, "sin memoria");
    for (items) |*it| {
        const sc = rng.generateScalar256();
        var b: [32]u8 = undefined;
        sc.toBytes(&b);
        clave.derivarLigera(&b, tipo, o.comprimida, it) catch |e| return fail(io, bc.msgFor(e));
    }

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writeGenerar(&aw.writer, items, clave.tipoNombre(tipo), o.comprimida, sem.info) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doMnemonico(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const sel = bc.mnemo.seleccion(if (o.tipo_dado) o.tipo else "todos") orelse return fail(io, bc.msgFor(error.TipoInvalido));
    const passphrase = o.passphrase orelse "";
    if (passphrase.len > bc.mnemo.MAX_PASSPHRASE) return fail(io, bc.msgFor(error.PassphraseInvalida));

    var idioma_arg: ?bc.mnemo.Idioma = null;
    if (o.idioma) |s| idioma_arg = bc.mnemo.parseIdioma(s) orelse return fail(io, bc.msgFor(error.IdiomaInvalido));
    // Generación: por defecto `en`. Derivación: autodetecta si no lo dices.
    const idioma: bc.mnemo.Idioma = idioma_arg orelse .en;

    if (o.cuenta < 0 or o.cuenta > bc.mnemo.MAX_INDICE) return fail(io, bc.msgFor(error.RangoInvalido));
    if (o.cambio < 0 or o.cambio > bc.mnemo.MAX_INDICE) return fail(io, bc.msgFor(error.RangoInvalido));
    if (o.indice < 0 or o.indice > bc.mnemo.MAX_INDICE) return fail(io, bc.msgFor(error.RangoInvalido));
    const cuenta: u32 = @intCast(o.cuenta);
    const cambio: u32 = @intCast(o.cambio);
    const indice: u32 = @intCast(o.indice);

    const ruta = o.ruta;
    if (ruta) |r| if (r.len == 0 or r.len > bc.mnemo.MAX_RUTA) return fail(io, bc.msgFor(error.RutaInvalida));

    var tipos: [bc.mnemo.TODOS.len]clave.Tipo = undefined;
    var n_tipos: usize = 0;
    if (sel.todos) {
        for (bc.mnemo.TODOS) |t| {
            tipos[n_tipos] = t;
            n_tipos += 1;
        }
    } else {
        tipos[0] = sel.uno;
        n_tipos = 1;
    }
    const tipo_txt: []const u8 = if (sel.todos) "todos" else clave.tipoNombre(sel.uno);

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();

    // (a) Derivar desde una frase dada.
    if (o.mnemonico) |frase| {
        if (frase.len == 0 or frase.len > bc.mnemo.MAX_MNEMONICO) return fail(io, bc.msgFor(error.MnemonicoInvalido));
        var ebuf: [32]u8 = undefined;
        const dec = bc.mnemo.decodificarFrase(frase, idioma_arg, &ebuf) catch |e| return fail(io, bc.msgFor(e));
        const ent = dec.entropia;
        const seed = bc.mnemo.seedDeFrase(frase, passphrase);

        const dirs = arena.alloc(bc.mnemo.Derivada, n_tipos) catch return fail(io, "sin memoria");
        for (tipos[0..n_tipos], 0..) |t, k| {
            if (ruta) |r|
                bc.mnemo.derivarRuta(&seed, r, t, &dirs[k]) catch |e| return fail(io, bc.msgFor(e))
            else
                bc.mnemo.derivarEstandar(&seed, t, cuenta, cambio, indice, &dirs[k]) catch |e| return fail(io, bc.msgFor(e));
        }

        const palabras = bc.mnemo.palabrasDeEntropia(ent.len) orelse 12;
        const items = [_]jsonw.ItemMnem{.{ .frase = frase, .entropia = ent, .seed = &seed, .dirs = dirs }};
        jsonw.writeMnemonico(&aw.writer, palabras, passphrase.len > 0, tipo_txt, dec.idioma, null, &items) catch |e| return fail(io, bc.msgFor(e));
        return emit(io, arena, aw.written());
    }

    // (b) Generar N mnemónicos aleatorios (o deterministas con semilla).
    const palabras_i = o.palabras orelse 12;
    if (palabras_i < 0) return fail(io, bc.msgFor(error.PalabrasInvalidas));
    const palabras: u32 = @intCast(palabras_i);
    const eb = bc.mnemo.entropiaBytes(palabras) orelse return fail(io, bc.msgFor(error.PalabrasInvalidas));

    if (o.cantidad < 1 or o.cantidad > bc.mnemo.MAX_CANTIDAD) return fail(io, "Cantidad inválida para mnemónico (1-20).");
    const cant: usize = @intCast(o.cantidad);
    if (o.semilla) |s| if (s.len > bc.MAX_SEMILLA) return fail(io, bc.msgFor(error.LongitudInvalida));

    var sem: bc.entropy.Origen = undefined;
    bc.entropy.resolver(io, &sem, o.semilla, o.semilla_hex);

    var rng = bc.secp.rng.ChaCha20Rng.init(.{
        .manual_seed_hex = sem.semillaHex(),
        .extra_entropy = sem.extraEntropia(),
        .thread_id = 0,
    });

    const frases = arena.alloc([bc.mnemo.MAX_MNEMONICO]u8, cant) catch return fail(io, "sin memoria");
    const ents = arena.alloc([32]u8, cant) catch return fail(io, "sin memoria");
    const seeds = arena.alloc([64]u8, cant) catch return fail(io, "sin memoria");
    const all_dirs = arena.alloc(bc.mnemo.Derivada, cant * n_tipos) catch return fail(io, "sin memoria");
    const items = arena.alloc(jsonw.ItemMnem, cant) catch return fail(io, "sin memoria");

    for (0..cant) |i| {
        rng.fillBytes(ents[i][0..eb]);
        const frase = bc.mnemo.fraseDeEntropiaIdioma(idioma, ents[i][0..eb], &frases[i]) catch |e| return fail(io, bc.msgFor(e));
        seeds[i] = bc.mnemo.seedDeFrase(frase, passphrase);
        const base = i * n_tipos;
        for (tipos[0..n_tipos], 0..) |t, k| {
            if (ruta) |r|
                bc.mnemo.derivarRuta(&seeds[i], r, t, &all_dirs[base + k]) catch |e| return fail(io, bc.msgFor(e))
            else
                bc.mnemo.derivarEstandar(&seeds[i], t, cuenta, cambio, indice, &all_dirs[base + k]) catch |e| return fail(io, bc.msgFor(e));
        }
        items[i] = .{
            .frase = frase,
            .entropia = ents[i][0..eb],
            .seed = &seeds[i],
            .dirs = all_dirs[base .. base + n_tipos],
        };
    }

    jsonw.writeMnemonico(&aw.writer, palabras, passphrase.len > 0, tipo_txt, idioma, sem.info, items) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doFirmar(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const s = o.clave orelse return fail(io, "falta --clave");
    const priv = clave.parseClave(s) catch |e| return fail(io, bc.msgFor(e));

    var msgbuf: [bc.firma.MAX_MENSAJE]u8 = undefined;
    const msg = bc.firma.mensajeBytes(o.mensaje, o.mensaje_hex, &msgbuf) catch |e| return fail(io, bc.msgFor(e));

    var aux: [32]u8 = undefined;
    var info: ?bc.entropy.Info = null;
    if (o.aux) |aux_s| {
        aux = bc.firma.parseHexExact(32, aux_s) catch |e| return fail(io, bc.msgFor(e));
    } else {
        if (o.semilla) |sv| if (sv.len > bc.MAX_SEMILLA) return fail(io, bc.msgFor(error.LongitudInvalida));
        var sem: bc.entropy.Origen = undefined;
        bc.entropy.resolver(io, &sem, o.semilla, o.semilla_hex);
        var rng = bc.secp.rng.ChaCha20Rng.init(.{
            .manual_seed_hex = sem.semillaHex(),
            .extra_entropy = sem.extraEntropia(),
            .thread_id = 0,
        });
        rng.fillBytes(&aux);
        info = sem.info;
    }

    const res = bc.firma.firmar(msg, &priv, &aux) catch |e| return fail(io, bc.msgFor(e));

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writeFirmar(&aw.writer, res, &aux, msg, info) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doVerificar(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const pk_s = o.pubkey orelse return fail(io, "falta --pubkey");
    const pubkey = bc.firma.parseXOnly(pk_s) catch |e| return fail(io, bc.msgFor(e));

    const firma_s = o.firma orelse return fail(io, "falta --firma");
    const firma = bc.firma.parseHexExact(64, firma_s) catch |e| return fail(io, bc.msgFor(e));

    var msgbuf: [bc.firma.MAX_MENSAJE]u8 = undefined;
    const msg = bc.firma.mensajeBytes(o.mensaje, o.mensaje_hex, &msgbuf) catch |e| return fail(io, bc.msgFor(e));

    const valida = bc.firma.verificar(msg, &pubkey, &firma);

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writeVerificar(&aw.writer, valida, &pubkey, msg, &firma) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doVanity(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const tipo = clave.parseTipo(o.tipo) orelse return fail(io, bc.msgFor(error.TipoInvalido));
    const modo = clave.parseModo(o.modo) orelse return fail(io, bc.msgFor(error.ModoInvalido));

    if (o.patrones != null and o.patron_de_modo)
        return fail(io, "--patrones no se combina con --empieza/--termina/--contiene; usa --modo");

    var pat_buf: [bc.MAX_PATRONES][]const u8 = undefined;
    var n: usize = 0;
    if (o.patrones) |csv| {
        n = splitCsv(csv, &pat_buf);
    } else if (o.patron) |p| {
        pat_buf[0] = p;
        n = 1;
    }
    if (n == 0) return fail(io, bc.msgFor(error.SinPatrones));

    if (o.cantidad < 1 or o.cantidad > bc.MAX_CANTIDAD) return fail(io, bc.msgFor(error.CantidadInvalida));
    const cantidad: u32 = @intCast(o.cantidad);

    const seg_i = o.segundos orelse bc.DEF_SEGUNDOS_VANITY;
    if (seg_i < 1 or seg_i > bc.MAX_SEGUNDOS) return fail(io, bc.msgFor(error.TiempoInvalido));

    if (o.hilos < 0 or o.hilos > bc.MAX_HILOS) return fail(io, bc.msgFor(error.HilosInvalidos));
    if (o.semilla) |s| if (s.len > bc.MAX_SEMILLA) return fail(io, bc.msgFor(error.LongitudInvalida));

    var sem: bc.entropy.Origen = undefined;
    bc.entropy.resolver(io, &sem, o.semilla, o.semilla_hex);

    const pet = vanity.Pet{
        .tipo = tipo,
        .patrones = pat_buf[0..n],
        .modo = modo,
        .sensible = o.sensible,
        .cantidad = cantidad,
        .segundos = @intCast(seg_i),
        .max_intentos = @intCast(@max(0, o.max_intentos)),
        .hilos = @intCast(o.hilos),
        .semilla_hex = sem.semillaHex(),
        .extra_entropy = sem.extraEntropia(),
    };

    const out = arena.alloc(vanity.Hallazgo, cantidad) catch return fail(io, "sin memoria");
    const res = vanity.buscar(io, arena, &pet, out) catch |e| return failPatron(io, tipo, e);

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    const patron_txt: []const u8 = if (n == 1) pat_buf[0] else "<multi>";
    const modo_txt: []const u8 = switch (modo) {
        .starts_with => "prefijo",
        .ends_with => "sufijo",
        .contains => "contiene",
    };
    jsonw.writeVanity(&aw.writer, clave.tipoNombre(tipo), patron_txt, modo_txt, cantidad, res, out[0..res.encontrados], pat_buf[0..n], sem.info) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doPuzzle(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const pk_s = o.pubkey orelse return fail(io, "falta --pubkey");
    const target = clave.parsePubkey(pk_s) catch |e| return fail(io, bc.msgFor(e));

    var min: BigInt256 = undefined;
    var max: BigInt256 = undefined;
    var bits: ?u32 = null;

    if (o.rango) |r| {
        const idx = std.mem.indexOfScalar(u8, r, ':') orelse return fail(io, bc.msgFor(error.RangoInvalido));
        const a = std.mem.trim(u8, r[0..idx], " \t");
        const b = std.mem.trim(u8, r[idx + 1 ..], " \t");
        min = bc.hex.parseBigIntAny(a) catch |e| return fail(io, bc.msgFor(e));
        max = bc.hex.parseBigIntAny(b) catch |e| return fail(io, bc.msgFor(e));
        if (min.isGreaterOrEqual(max)) return fail(io, bc.msgFor(error.RangoInvalido));
    } else if (o.bits) |b| {
        if (b < 2 or b > 256) return fail(io, bc.msgFor(error.RangoInvalido));
        bits = @intCast(b);
        const rr = clave.rangoDeBits(bits.?) catch |e| return fail(io, bc.msgFor(e));
        min = rr.min;
        max = rr.max;
    } else {
        return fail(io, "falta --bits o --rango");
    }

    const seg_i = o.segundos orelse bc.DEF_SEGUNDOS_PUZZLE;
    if (seg_i < 1 or seg_i > bc.MAX_SEGUNDOS) return fail(io, bc.msgFor(error.TiempoInvalido));
    if (o.hilos < 0 or o.hilos > bc.MAX_HILOS) return fail(io, bc.msgFor(error.HilosInvalidos));
    if (o.semilla) |s| if (s.len > bc.MAX_SEMILLA) return fail(io, bc.msgFor(error.LongitudInvalida));

    var sem: bc.entropy.Origen = undefined;
    bc.entropy.resolver(io, &sem, o.semilla, o.semilla_hex);

    const pet = puzzle.Pet{
        .target = target,
        .min = min,
        .max = max,
        .segundos = @intCast(seg_i),
        .max_iteraciones = @intCast(@max(0, o.max_iteraciones)),
        .hilos = @intCast(o.hilos),
        .dist_bits = @intCast(@max(0, o.dist_bits)),
        .jump_size = @intCast(@max(0, o.jump_size)),
        .semilla_hex = sem.hexSiempre(),
    };

    const res = puzzle.resolver(io, arena, &pet) catch |e| return fail(io, bc.msgFor(e));

    var cvar: clave.Clave = undefined;
    var have_c = false;
    if (res.encontrada) {
        cvar = clave.derivarTodo(&res.clave) catch undefined;
        have_c = true;
    }

    var hmin: [64]u8 = undefined;
    var hmax: [64]u8 = undefined;
    const smin = bc.hex.bigToHexTrim(min, &hmin);
    const smax = bc.hex.bigToHexTrim(max, &hmax);
    var rt: [140]u8 = undefined;
    const rango_txt = std.fmt.bufPrint(&rt, "{s}:{s}", .{ smin, smax }) catch "?";

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writePuzzle(&aw.writer, rango_txt, bits, res, if (have_c) &cvar else null, sem.info) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

// ---------- aritmética de puntos (secp256k1) ----------

const PuntoSel = union(enum) { ok: bc.secp.Point, err: u8 };

/// Texto -> punto. Acepta el literal "G"/"generador".
fn puntoDe(io: Io, txt: []const u8, y_impar: bool) PuntoSel {
    if (std.ascii.eqlIgnoreCase(txt, "g") or std.ascii.eqlIgnoreCase(txt, "generador"))
        return .{ .ok = bc.secp.Point.G };
    const af = punto.parsePunto(txt, y_impar) catch |e| return .{ .err = fail(io, bc.msgFor(e)) };
    return .{ .ok = punto.aPoint(af) };
}

fn doPuntoMul(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const base = if (o.pubkey) |s| switch (puntoDe(io, s, o.y_impar)) {
        .ok => |p| p,
        .err => |c| return c,
    } else bc.secp.Point.G;

    const esc_s = o.escalar orelse return fail(io, "falta --escalar");
    const k = punto.parseEscalar(esc_s) catch |e| return fail(io, bc.msgFor(e));

    var info: punto.Info = undefined;
    punto.infoDe(punto.multiplicar(base, k), &info);

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writePuntoMul(&aw.writer, &info, k) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doPuntoAdd(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const a_s = o.pubkey_a orelse return fail(io, "falta --pubkey-a");
    const b_s = o.pubkey_b orelse return fail(io, "falta --pubkey-b");
    const a = switch (puntoDe(io, a_s, o.y_impar)) {
        .ok => |p| p,
        .err => |c| return c,
    };
    const b = switch (puntoDe(io, b_s, o.y_impar)) {
        .ok => |p| p,
        .err => |c| return c,
    };

    var info: punto.Info = undefined;
    punto.infoDe(punto.sumar(a, b), &info);

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writePuntoOp(&aw.writer, "punto_add", &info) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doPuntoSub(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const a_s = o.pubkey_a orelse return fail(io, "falta --pubkey-a");
    const b_s = o.pubkey_b orelse return fail(io, "falta --pubkey-b");
    const a = switch (puntoDe(io, a_s, o.y_impar)) {
        .ok => |p| p,
        .err => |c| return c,
    };
    const b = switch (puntoDe(io, b_s, o.y_impar)) {
        .ok => |p| p,
        .err => |c| return c,
    };

    var info: punto.Info = undefined;
    punto.infoDe(punto.restar(a, b), &info);

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writePuntoOp(&aw.writer, "punto_sub", &info) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doPuntoNeg(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const s = o.pubkey orelse return fail(io, "falta --pubkey");
    const a = switch (puntoDe(io, s, o.y_impar)) {
        .ok => |p| p,
        .err => |c| return c,
    };

    var info: punto.Info = undefined;
    punto.infoDe(punto.negar(a), &info);

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writePuntoOp(&aw.writer, "punto_neg", &info) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doPuntoDiv(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    const s = o.pubkey orelse return fail(io, "falta --pubkey");
    const a = switch (puntoDe(io, s, o.y_impar)) {
        .ok => |p| p,
        .err => |c| return c,
    };

    const div_s = o.divisor orelse "2";
    const m = punto.parseEscalar(div_s) catch |e| return fail(io, bc.msgFor(e));

    const r = punto.dividir(a, m);
    const verificado = punto.iguales(punto.multiplicar(r, m), a);
    var info: punto.Info = undefined;
    punto.infoDe(r, &info);

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writePuntoDiv(&aw.writer, &info, m, verificado) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}

fn doHexagono(io: Io, arena: std.mem.Allocator, o: *const Opts) u8 {
    var k: ?bc.secp.Scalar256 = null;
    if (o.escalar) |s| k = punto.parseEscalar(s) catch |e| return fail(io, bc.msgFor(e));

    var base: bc.secp.Point = undefined;
    if (o.pubkey) |s| {
        base = switch (puntoDe(io, s, o.y_impar)) {
            .ok => |p| p,
            .err => |c| return c,
        };
        if (k) |kk| {
            if (!punto.iguales(base, punto.multiplicarG(kk))) return fail(io, bc.msgFor(error.PuntoInvalido));
        }
    } else if (k) |kk| {
        base = punto.multiplicarG(kk);
    } else {
        return fail(io, "falta --pubkey o --escalar (al menos uno)");
    }

    const hexa = punto.hexagono(base, k);

    var aw: Io.Writer.Allocating = .init(arena);
    defer aw.deinit();
    jsonw.writeHexagono(&aw.writer, &hexa) catch |e| return fail(io, bc.msgFor(e));
    return emit(io, arena, aw.written());
}
