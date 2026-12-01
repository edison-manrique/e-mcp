//! Fuente UNICA de identidad y herramientas de mcp-ml.
//!
//! Lo consumen `--registro` (manifiesto firmado), `tools/list` (schemas) y la
//! ayuda. Actualizar version, descripcion o herramientas = editar SOLO aqui;
//! `comandos` y el manifiesto se derivan en comptime (antes iban a mano y se
//! habian desincronizado).

// ---------- Identidad ----------
pub const NOMBRE = "mcp-ml";
pub const SERVIDOR = "mcp-ml";
pub const VERSION = "0.1.0";
pub const DESCRIPCION = "Machine learning: SVD, DMD, SINDy, Koopman, EDP, chaos.";
pub const PROTOCOLO = "2024-11-05";

// ---------- Herramientas (nombre + schema para `tools/list`) ----------
pub const CHAOS = "chaos_lorenz";
pub const SINDY = "sindy";
pub const SINDY_DYN = "sindy_dynamical";
pub const SINDY_LOAD_PREDICT = "sindy_load_predict";
pub const SVD = "svd";
pub const SEQUENCE = "sequence";
pub const DMD = "dmd";
pub const PINV = "pinv";
pub const MODEL_LOAD = "model_load";
pub const KOOPMAN = "koopman";
pub const KOOPMAN_PREDICT = "koopman_predict";
pub const KOOPMAN_LOAD_PREDICT = "koopman_load_predict";
pub const PDEFIND = "pdefind";
pub const AYUDA = "ml_help";

pub const JSON_CHAOS = "{\"name\":\"chaos_lorenz\",\"description\":\"Exponente de Lyapunov del atractor de Lorenz (chaos).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{},\"examples\":[{}],\"additionalProperties\":false}}";
pub const JSON_SINDY = "{\"name\":\"sindy\",\"description\":\"Descubrimiento simbolico (SINDy/STLSQ) desde un CSV (ultima columna = target). Defaults: threshold=0.015, activations=id,sqr. Tokens: id,sin,cos,sqr,cube,exp,expneg,ln,tanh,inv,sqrt,inv_sqr,poly2,poly3.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"data\":{\"type\":\"string\"},\"threshold\":{\"type\":\"number\",\"default\":0.015,\"minimum\":0,\"maximum\":1},\"vars\":{\"type\":\"integer\",\"minimum\":0,\"maximum\":64},\"save\":{\"type\":\"string\"},\"irls\":{\"type\":\"integer\",\"default\":2,\"minimum\":0,\"maximum\":100},\"stlsq_iters\":{\"type\":\"integer\",\"default\":8,\"minimum\":0,\"maximum\":100},\"huber\":{\"type\":\"number\",\"default\":1.345,\"minimum\":0},\"noise_gate\":{\"type\":\"boolean\",\"default\":true},\"snap\":{\"type\":\"boolean\",\"default\":true},\"ridge\":{\"type\":\"number\",\"default\":0,\"minimum\":0},\"activations\":{\"type\":\"string\",\"description\":\"Lista coma-sep. Default id,sqr.\"},\"interactions\":{\"type\":\"boolean\",\"default\":false,\"description\":\"Incluir productos/interacciones (default false).\"}},\"examples\":[{\"data\":\"datos.csv\",\"threshold\":0.015},{\"data\":\"datos.csv\",\"activations\":\"id,sqr\"}],\"required\":[\"data\"],\"additionalProperties\":false}}";
pub const JSON_SINDY_DYN = "{\"name\":\"sindy_dynamical\",\"description\":\"SINDy dinamico desde una trayectoria CSV (1a columna=tiempo, resto=estados). Estima derivadas con Savitzky-Golay y descubre dx_d/dt = f(x). Params: data, window_half (def 15), threshold (0.015), vars, irls (2), stlsq_iters (8), huber (1.345), noise_gate (true), snap (true), interactions (false), ridge (0), activations (id,sqr), save.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"data\":{\"type\":\"string\"},\"window_half\":{\"type\":\"integer\",\"default\":15,\"minimum\":2},\"threshold\":{\"type\":\"number\",\"default\":0.015,\"minimum\":0,\"maximum\":1},\"vars\":{\"type\":\"integer\",\"minimum\":0,\"maximum\":64},\"save\":{\"type\":\"string\"},\"irls\":{\"type\":\"integer\",\"default\":2,\"minimum\":0,\"maximum\":100},\"stlsq_iters\":{\"type\":\"integer\",\"default\":8,\"minimum\":0,\"maximum\":100},\"huber\":{\"type\":\"number\",\"default\":1.345,\"minimum\":0},\"noise_gate\":{\"type\":\"boolean\",\"default\":true},\"snap\":{\"type\":\"boolean\",\"default\":true},\"interactions\":{\"type\":\"boolean\",\"default\":false},\"ridge\":{\"type\":\"number\",\"default\":0,\"minimum\":0},\"activations\":{\"type\":\"string\",\"description\":\"Lista coma-sep. Default id,sqr.\"}},\"examples\":[{\"data\":\"trayectoria.csv\",\"window_half\":21,\"activations\":\"id,sqr\"}],\"required\":[\"data\"],\"additionalProperties\":false}}";
pub const JSON_SINDY_LOAD_PREDICT = "{\"name\":\"sindy_load_predict\",\"description\":\"Predice con un modelo SINDy guardado en JSON (salida de `sindy` o `sindy_dynamical`). Params: model (ruta JSON), data (CSV de entradas, sin target) o x (punto coma-sep).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"model\":{\"type\":\"string\"},\"data\":{\"type\":\"string\"},\"x\":{\"type\":\"string\",\"description\":\"Punto coma-sep; alternativa a data.\"}},\"examples\":[{\"model\":\"modelo.json\",\"x\":\"0.5,1.2\"},{\"model\":\"modelo.json\",\"data\":\"entradas.csv\"}],\"required\":[\"model\"],\"additionalProperties\":false}}";
pub const JSON_SVD = "{\"name\":\"svd\",\"description\":\"SVD de una matriz CSV (m x n, m>=n). Devuelve valores singulares y rango. Params: data (ruta).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"data\":{\"type\":\"string\"}},\"examples\":[{\"data\":\"matriz.csv\"}],\"required\":[\"data\"],\"additionalProperties\":false}}";
pub const JSON_SEQUENCE = "{\"name\":\"sequence\",\"description\":\"Predice el siguiente termino de una serie numerica (SequenceAI). Params: values (coma-separados).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"values\":{\"type\":\"string\"}},\"examples\":[{\"values\":\"0,1,4,9,16\"}],\"required\":[\"values\"],\"additionalProperties\":false}}";
pub const JSON_DMD = "{\"name\":\"dmd\",\"description\":\"DMD sobre snapshots CSV (n_states x n_snapshots). Params: data (ruta), dt (def 1), rank (def 10).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"data\":{\"type\":\"string\"},\"dt\":{\"type\":\"number\",\"default\":1},\"rank\":{\"type\":\"integer\",\"default\":10}},\"examples\":[{\"data\":\"snapshots.csv\",\"dt\":0.1,\"rank\":8}],\"required\":[\"data\"],\"additionalProperties\":false}}";
pub const JSON_PINV = "{\"name\":\"pinv\",\"description\":\"Pseudo-inversa (Moore-Penrose) de una matriz CSV (m x n). Devuelve matriz n x m. Params: data (ruta).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"data\":{\"type\":\"string\"}},\"examples\":[{\"data\":\"matriz.csv\"}],\"required\":[\"data\"],\"additionalProperties\":false}}";
pub const JSON_MODEL_LOAD = "{\"name\":\"model_load\",\"description\":\"Carga un modelo guardado (JSON) desde disco. Params: path (ruta).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"path\":{\"type\":\"string\"}},\"examples\":[{\"path\":\"modelo.json\"}],\"required\":[\"path\"],\"additionalProperties\":false}}";
pub const JSON_KOOPMAN = "{\"name\":\"koopman\",\"description\":\"Operador de Koopman (EDMD) desde CSV (filas: x... y...). Params: data, basis (state|poly2|poly3, def poly2), ridge (def 1e-7), save.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"data\":{\"type\":\"string\"},\"basis\":{\"type\":\"string\",\"enum\":[\"state\",\"poly2\",\"poly3\"],\"default\":\"poly2\"},\"ridge\":{\"type\":\"number\",\"default\":0.0000001},\"save\":{\"type\":\"string\"}},\"examples\":[{\"data\":\"trans.csv\",\"basis\":\"poly2\"}],\"required\":[\"data\"],\"additionalProperties\":false}}";
pub const JSON_KOOPMAN_PREDICT = "{\"name\":\"koopman_predict\",\"description\":\"Predice n pasos con Koopman desde un CSV (primera fila = estado inicial). Params: data (ruta), steps (def 5), basis (def poly2), ridge (def 1e-7).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"data\":{\"type\":\"string\"},\"steps\":{\"type\":\"integer\",\"default\":5},\"basis\":{\"type\":\"string\",\"enum\":[\"state\",\"poly2\",\"poly3\"],\"default\":\"poly2\"},\"ridge\":{\"type\":\"number\",\"default\":0.0000001}},\"examples\":[{\"data\":\"trans.csv\",\"steps\":10}],\"required\":[\"data\"],\"additionalProperties\":false}}";
pub const JSON_KOOPMAN_LOAD_PREDICT = "{\"name\":\"koopman_load_predict\",\"description\":\"Carga un modelo Koopman guardado (JSON) y predice n pasos. Params: path (ruta), x0 (coma-sep), steps (def 5).\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"path\":{\"type\":\"string\"},\"x0\":{\"type\":\"string\"},\"steps\":{\"type\":\"integer\",\"default\":5}},\"examples\":[{\"path\":\"modelo.json\",\"x0\":\"1,2\",\"steps\":5}],\"required\":[\"path\",\"x0\"],\"additionalProperties\":false}}";
pub const JSON_PDEFIND = "{\"name\":\"pdefind\",\"description\":\"Descubre EDP a partir de una matriz espacio-temporal U(t,x) CSV. Params: data (ruta), dt, dx.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"data\":{\"type\":\"string\"},\"dt\":{\"type\":\"number\",\"default\":0.1},\"dx\":{\"type\":\"number\",\"default\":0.5}},\"examples\":[{\"data\":\"u.csv\",\"dt\":0.1,\"dx\":0.5}],\"required\":[\"data\"],\"additionalProperties\":false}}";
pub const JSON_AYUDA = "{\"name\":\"ml_help\",\"description\":\"Ayuda de mcp-ml. Param topic: all|ops|ejemplos|<tool>.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"topic\":{\"type\":\"string\",\"enum\":[\"all\",\"ops\",\"ejemplos\",\"chaos_lorenz\",\"sindy\",\"sindy_dynamical\",\"sindy_load_predict\",\"svd\",\"sequence\",\"dmd\",\"pinv\",\"model_load\",\"koopman\",\"koopman_predict\",\"koopman_load_predict\",\"pdefind\"]}},\"examples\":[{\"topic\":\"sindy\"}],\"additionalProperties\":false}}";

pub const Herramienta = struct {
    nombre: []const u8,
    json: []const u8,
};

/// Orden canonico de `tools/list` y del manifiesto.
pub const HERRAMIENTAS = [_]Herramienta{
    .{ .nombre = CHAOS, .json = JSON_CHAOS },
    .{ .nombre = SINDY, .json = JSON_SINDY },
    .{ .nombre = SINDY_DYN, .json = JSON_SINDY_DYN },
    .{ .nombre = SINDY_LOAD_PREDICT, .json = JSON_SINDY_LOAD_PREDICT },
    .{ .nombre = SVD, .json = JSON_SVD },
    .{ .nombre = SEQUENCE, .json = JSON_SEQUENCE },
    .{ .nombre = DMD, .json = JSON_DMD },
    .{ .nombre = PINV, .json = JSON_PINV },
    .{ .nombre = MODEL_LOAD, .json = JSON_MODEL_LOAD },
    .{ .nombre = KOOPMAN, .json = JSON_KOOPMAN },
    .{ .nombre = KOOPMAN_PREDICT, .json = JSON_KOOPMAN_PREDICT },
    .{ .nombre = KOOPMAN_LOAD_PREDICT, .json = JSON_KOOPMAN_LOAD_PREDICT },
    .{ .nombre = PDEFIND, .json = JSON_PDEFIND },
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
    break :blk s ++ "]}";
};

test "manifiesto y comandos derivados" {
    const std = @import("std");
    try std.testing.expect(std.mem.indexOf(u8, MANIFIESTO, "\"nombre\":\"mcp-ml\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, MANIFIESTO, "\"comandos\":[\"chaos_lorenz\",\"sindy\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, MANIFIESTO, "\"ml_help\"") != null);
    try std.testing.expectEqual(HERRAMIENTAS.len, COMANDOS.len);
}
