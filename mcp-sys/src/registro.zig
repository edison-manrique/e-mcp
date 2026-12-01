//! Fuente UNICA de identidad y herramientas de mcp-sys.
//!
//! Lo consumen `--registro` (manifiesto firmado), `tools/list` (schemas) y la
//! ayuda. Actualizar version, descripcion o herramientas = editar SOLO aqui;
//! `comandos` y el manifiesto se derivan en comptime.

// ---------- Identidad ----------
pub const NOMBRE = "mcp-sys";
pub const SERVIDOR = "sys";
pub const VERSION = "1.16.0";
pub const DESCRIPCION = "Control del SO: exec/job, archivos y busqueda.";
pub const PROTOCOLO = "2024-11-05";

// ---------- Herramientas (nombre + schema para `tools/list`) ----------
pub const EXEC = "exec";
pub const READ = "read";
pub const WRITE = "write";
pub const EDIT = "edit";
pub const LIST = "list";
pub const SYS = "sys";
pub const SEARCH = "search";
pub const JOB = "job";
pub const AYUDA = "sys_help";

pub const JSON_EXEC =
    "{\"name\":\"exec\",\"description\":\"Ejecuta un comando shell con timeout y tope de salida (recorta, no aborta). Parametros: cmd (oblig.), cwd, timeout_ms (100-120000, def. 8000), max_bytes (512-8192, def. 4096), encoding (auto|utf8|oem|raw, def. auto), base64, force.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"cmd\":{\"type\":\"string\"},\"cwd\":{\"type\":\"string\"},\"timeout_ms\":{\"type\":\"integer\",\"minimum\":100,\"maximum\":120000,\"default\":8000},\"max_bytes\":{\"type\":\"integer\",\"minimum\":512,\"maximum\":8192,\"default\":4096},\"encoding\":{\"type\":\"string\",\"enum\":[\"auto\",\"utf8\",\"oem\",\"raw\"],\"default\":\"auto\"},\"base64\":{\"type\":\"boolean\",\"default\":false},\"force\":{\"type\":\"boolean\",\"default\":false}},\"examples\":[{\"cmd\":\"echo hola\"},{\"cmd\":\"netstat -ano\",\"max_bytes\":8192}],\"required\":[\"cmd\"],\"additionalProperties\":false}}";
pub const JSON_READ =
    "{\"name\":\"read\",\"description\":\"Lee un archivo de texto por lineas (paginado, con número de línea). Parametros: path (oblig.), offset (def. 0), limit (1-1000, def. 100), max_bytes (512-8192, def. 4096), numbers (def. true).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"path\":{\"type\":\"string\"},\"offset\":{\"type\":\"integer\",\"minimum\":0,\"default\":0},\"limit\":{\"type\":\"integer\",\"minimum\":1,\"maximum\":1000,\"default\":100},\"max_bytes\":{\"type\":\"integer\",\"minimum\":512,\"maximum\":8192,\"default\":4096},\"numbers\":{\"type\":\"boolean\",\"default\":true}},\"examples\":[{\"path\":\"nota.txt\"},{\"path\":\"a.txt\",\"offset\":10,\"limit\":20}],\"required\":[\"path\"],\"additionalProperties\":false}}";
pub const JSON_WRITE =
    "{\"name\":\"write\",\"description\":\"Crea o modifica un archivo (max 100KB, crea carpetas padre). Parametros: path y content (oblig.), mode (create|overwrite|append, def. overwrite).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"path\":{\"type\":\"string\"},\"content\":{\"type\":\"string\"},\"mode\":{\"type\":\"string\",\"enum\":[\"create\",\"overwrite\",\"append\"],\"default\":\"overwrite\"}},\"examples\":[{\"path\":\"nuevo.txt\",\"content\":\"hola\",\"mode\":\"create\"}],\"required\":[\"path\",\"content\"],\"additionalProperties\":false}}";
pub const JSON_EDIT =
    "{\"name\":\"edit\",\"description\":\"Edición quirúrgica sin reescribir: sub (old→new, primero|todos|occ|unique), ins (inserta new en línea at), del (borra líneas del N o A-B). Con regex=true: en sub old es una expresión regular y new expande $0..$20/$nombre (ej. '$2-$1'); en del, 'del' es un patrón (borra líneas que casan); en ins, 'old' es un patrón (inserta new antes de cada línea que casa).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"path\":{\"type\":\"string\"},\"mode\":{\"type\":\"string\",\"enum\":[\"sub\",\"ins\",\"del\"],\"default\":\"sub\"},\"old\":{\"type\":\"string\"},\"new\":{\"type\":\"string\"},\"replace_all\":{\"type\":\"boolean\",\"default\":false},\"occ\":{\"type\":\"integer\",\"minimum\":1},\"unique\":{\"type\":\"boolean\",\"default\":false},\"regex\":{\"type\":\"boolean\",\"default\":false},\"at\":{\"type\":\"integer\",\"minimum\":1},\"del\":{\"type\":\"string\"}},\"examples\":[{\"path\":\"a.txt\",\"old\":\"x\",\"new\":\"y\",\"occ\":2},{\"path\":\"a.txt\",\"mode\":\"del\",\"del\":\"2-8\"}],\"required\":[\"path\"],\"additionalProperties\":false}}";
pub const JSON_LIST =
    "{\"name\":\"list\",\"description\":\"Lista una carpeta ordenada por nombre, con filtro glob o regex y modo recursivo. Parametros: path (def. .), pattern (glob * y ?, ej. *.zig; o regex si regex=true), regex (def. false), max (1-1000, def. 100), recursive (def. false), depth (0-10, def. 3), exclude (globs coma-separados).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"path\":{\"type\":\"string\",\"default\":\".\"},\"pattern\":{\"type\":\"string\"},\"regex\":{\"type\":\"boolean\",\"default\":false},\"max\":{\"type\":\"integer\",\"minimum\":1,\"maximum\":1000,\"default\":100},\"recursive\":{\"type\":\"boolean\",\"default\":false},\"depth\":{\"type\":\"integer\",\"minimum\":0,\"maximum\":10,\"default\":3},\"exclude\":{\"type\":\"string\"}},\"examples\":[{\"path\":\".\",\"pattern\":\"*.zig\",\"max\":20},{\"path\":\"src\",\"pattern\":\"^test_\",\"regex\":true}],\"additionalProperties\":false}}";
pub const JSON_SYS =
    "{\"name\":\"sys\",\"description\":\"Sistema y operaciones: info, env_get, env_list, stat, mkdir, rm, mv, cp. rm/mv aceptan path (archivo o carpeta); en lote: path=carpeta + pattern/glob + regex, con max y dry_run; mv ademas dest (carpeta), subst ($1..$N) y force. Un op por llamada; procesos via exec (tasklist/ps).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"op\":{\"type\":\"string\",\"enum\":[\"info\",\"env_get\",\"env_list\",\"stat\",\"mkdir\",\"rm\",\"mv\",\"cp\"]},\"path\":{\"type\":\"string\"},\"dest\":{\"type\":\"string\"},\"name\":{\"type\":\"string\"},\"filter\":{\"type\":\"string\"},\"pattern\":{\"type\":\"string\"},\"glob\":{\"type\":\"string\"},\"regex\":{\"type\":\"boolean\",\"default\":false},\"subst\":{\"type\":\"string\"},\"dry_run\":{\"type\":\"boolean\",\"default\":false},\"max\":{\"type\":\"integer\",\"minimum\":1,\"maximum\":1000,\"default\":200},\"force\":{\"type\":\"boolean\",\"default\":false}},\"examples\":[{\"op\":\"info\"},{\"op\":\"rm\",\"path\":\"tmp\",\"glob\":\"*.tmp\",\"dry_run\":true},{\"op\":\"mv\",\"path\":\"fotos\",\"pattern\":\"^img_(\\\\d+)\\\\.jpg$\",\"regex\":true,\"subst\":\"$1-photo.jpg\",\"dry_run\":true}],\"required\":[\"op\"],\"additionalProperties\":false}}";
pub const JSON_SEARCH =
    "{\"name\":\"search\",\"description\":\"Busca texto en un archivo o árbol (grep chico). Parametros: pattern (oblig.), path (def. .), recursive (def. true), glob (*.zig), max (1-500, def. 50), case (def. false), context (0-5, def. 0), word (palabra completa), regex (pattern es regex: . [] () | * + ? {} ^ $ \\\\d \\\\w \\\\s, no ReDoS), exclude (globs coma-separados), mode (content|files). Devuelve file/line/text/match (match = texto exacto). Con mode=files busca por NOMBRE o ruta relativa y devuelve entries [{name,kind,size}].\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"pattern\":{\"type\":\"string\"},\"path\":{\"type\":\"string\",\"default\":\".\"},\"mode\":{\"type\":\"string\",\"enum\":[\"content\",\"files\"],\"default\":\"content\"},\"recursive\":{\"type\":\"boolean\",\"default\":true},\"glob\":{\"type\":\"string\"},\"max\":{\"type\":\"integer\",\"minimum\":1,\"maximum\":500,\"default\":50},\"case\":{\"type\":\"boolean\",\"default\":false},\"context\":{\"type\":\"integer\",\"minimum\":0,\"maximum\":5,\"default\":0},\"word\":{\"type\":\"boolean\",\"default\":false},\"regex\":{\"type\":\"boolean\",\"default\":false},\"exclude\":{\"type\":\"string\"}},\"examples\":[{\"pattern\":\"timeout\",\"glob\":\"*.zig\"},{\"pattern\":\"\\\\.zig$\",\"regex\":true,\"mode\":\"files\"}],\"required\":[\"pattern\"],\"additionalProperties\":false}}";
pub const JSON_JOB =
    "{\"name\":\"job\",\"description\":\"Comandos en segundo plano (no bloquean). op: start (cmd, cwd, timeout_ms, force) | poll (job, max_bytes, lines, encoding, base64) | kill (job) | list | forget (job borra sus logs).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"op\":{\"type\":\"string\",\"enum\":[\"start\",\"poll\",\"kill\",\"list\",\"forget\"]},\"cmd\":{\"type\":\"string\"},\"job\":{\"type\":\"string\"},\"cwd\":{\"type\":\"string\"},\"timeout_ms\":{\"type\":\"integer\",\"minimum\":1000,\"maximum\":3600000,\"default\":300000},\"max_bytes\":{\"type\":\"integer\",\"minimum\":512,\"maximum\":4096,\"default\":4096},\"lines\":{\"type\":\"integer\",\"minimum\":0,\"maximum\":200,\"default\":0},\"encoding\":{\"type\":\"string\",\"enum\":[\"auto\",\"utf8\",\"oem\",\"raw\"],\"default\":\"auto\"},\"base64\":{\"type\":\"boolean\",\"default\":false},\"force\":{\"type\":\"boolean\",\"default\":false}},\"examples\":[{\"op\":\"start\",\"cmd\":\"make -j4\"},{\"op\":\"poll\",\"job\":\"122806213-0\"}],\"required\":[\"op\"],\"additionalProperties\":false}}";
pub const JSON_AYUDA =
    "{\"name\":\"sys_help\",\"description\":\"Ayuda del servidor de sistema en Markdown. Parametro topic: all|exec|fs|sys (y alias de herramienta: rm, mv, list, search...).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"topic\":{\"type\":\"string\",\"enum\":[\"all\",\"exec\",\"fs\",\"sys\",\"read\",\"write\",\"edit\",\"list\",\"search\",\"rm\",\"mv\",\"cp\",\"mkdir\",\"info\",\"env\"]}},\"examples\":[{\"topic\":\"sys\"},{\"topic\":\"rm\"}],\"additionalProperties\":false}}";

pub const Herramienta = struct {
    nombre: []const u8,
    json: []const u8,
};

/// Orden canonico de `tools/list` y del manifiesto.
pub const HERRAMIENTAS = [_]Herramienta{
    .{ .nombre = EXEC, .json = JSON_EXEC },
    .{ .nombre = READ, .json = JSON_READ },
    .{ .nombre = WRITE, .json = JSON_WRITE },
    .{ .nombre = EDIT, .json = JSON_EDIT },
    .{ .nombre = LIST, .json = JSON_LIST },
    .{ .nombre = SYS, .json = JSON_SYS },
    .{ .nombre = SEARCH, .json = JSON_SEARCH },
    .{ .nombre = JOB, .json = JSON_JOB },
    .{ .nombre = AYUDA, .json = JSON_AYUDA },
};

/// Nombres de herramienta derivados (manifiesto). Sin duplicacion manual.
pub const COMANDOS = blk: {
    var out: [HERRAMIENTAS.len][]const u8 = undefined;
    for (HERRAMIENTAS, 0..) |h, i| out[i] = h.nombre;
    break :blk out;
};

/// Manifiesto de `--registro`, generado en comptime desde esta fuente unica.
pub const MANIFIESTO = blk: {
    var s: []const u8 = "{\"registro\":1,\"nombre\":\"" ++ NOMBRE ++
        "\",\"version\":\"" ++ VERSION ++ "\",\"descripcion\":\"" ++ DESCRIPCION ++
        "\",\"tipo\":\"mcp\",\"protocolo\":\"" ++ PROTOCOLO ++ "\",\"comandos\":[";
    for (COMANDOS, 0..) |c, i| {
        if (i > 0) s = s ++ ",";
        s = s ++ "\"" ++ c ++ "\"";
    }
    s = s ++ "],\"ayuda\":\"" ++ NOMBRE ++ " --help [tema]\",\"herramientas\":[";
    for (HERRAMIENTAS, 0..) |h, i| {
        if (i > 0) s = s ++ ",";
        s = s ++ h.json;
    }
    break :blk s ++ "]}";
};

test "manifiesto y comandos derivados" {
    const std = @import("std");
    try std.testing.expect(std.mem.indexOf(u8, MANIFIESTO, "\"nombre\":\"mcp-sys\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, MANIFIESTO, "\"sys_help\"") != null);
    try std.testing.expectEqual(HERRAMIENTAS.len, COMANDOS.len);
}
