//! Fuente UNICA de identidad y herramientas de mcp-math.
//!
//! Lo consumen `--registro` (manifiesto), `initialize` (serverInfo),
//! `tools/list` (schemas) y `ayuda.zig`.

// ---------- Identidad ----------
pub const NOMBRE = "mcp-math";
pub const SERVIDOR = "mcp-math";
pub const VERSION = "1.1.0";
pub const DESCRIPCION = "Motor matematico: expresiones, big, primos, campo primo y curvas.";
pub const PROTOCOLO = "2024-11-05";

// ---------- Herramientas (nombre + schema para `tools/list`) ----------
pub const CALC = "calc";
pub const AYUDA = "math_help";
pub const BIG = "big";
pub const PRIME_CHECK = "prime_check";
pub const PRIME_COUNT = "prime_count";

pub const JSON_CALC =
    "{\"name\":\"calc\",\"description\":\"Calculo matematico avanzado. Parametros: expr (ej. 2^10+sqrt(16)), digits (decimales 0-15, opcional), frac (true: agrega fraccion exacta p/q). Trigonometria en radianes.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"expr\":{\"type\":\"string\",\"description\":\"Expresion a evaluar\"},\"digits\":{\"type\":\"integer\",\"minimum\":0,\"maximum\":15,\"description\":\"Decimales de redondeo\"},\"frac\":{\"type\":\"boolean\",\"default\":false,\"description\":\"Agregar fraccion exacta simplificada\"}},\"examples\":[{\"expr\":\"2^10 + sqrt(16)\"},{\"expr\":\"10/3\",\"digits\":4},{\"expr\":\"1/2 + 1/3\",\"frac\":true}],\"required\":[\"expr\"],\"additionalProperties\":false}}";

pub const JSON_AYUDA =
    "{\"name\":\"math_help\",\"description\":\"Ayuda de calculo en Markdown. Parametro topic: all|ops|ejemplos|calc|big|primos.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"topic\":{\"type\":\"string\",\"enum\":[\"all\",\"ops\",\"ejemplos\",\"calc\",\"big\",\"primos\"]}},\"examples\":[{\"topic\":\"primos\"}],\"additionalProperties\":false}}";

pub const JSON_PRIME_CHECK =
    "{\"name\":\"prime_check\",\"description\":\"Verifica deterministamente si un entero u64 es primo (Miller-Rabin 7 bases + Pollard's Rho + ley diofantica 6k +/- 1). Opcional: factorize=true devuelve todos los factores primos, next_prime=true devuelve el siguiente primo >= n.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"n\":{\"type\":[\"string\",\"integer\"],\"description\":\"Entero u64 (0..18446744073709551615, decimal o 0x hex)\"},\"factorize\":{\"type\":\"boolean\",\"default\":false,\"description\":\"Incluir factorizacion prima completa\"},\"next_prime\":{\"type\":\"boolean\",\"default\":false,\"description\":\"Incluir el menor primo >= n\"}},\"examples\":[{\"n\":\"2305843009213693951\"},{\"n\":360,\"factorize\":true,\"next_prime\":true}],\"required\":[\"n\"],\"additionalProperties\":false}}";

pub const JSON_PRIME_COUNT =
    "{\"name\":\"prime_count\",\"description\":\"Cuenta cuantos primos hay en [1, n] (funcion pi(n)) usando criba segmentada paralela Cantor-Primorial Wheel-30 (cache L1 16KB). Soporta hasta n = 10^10.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"n\":{\"type\":[\"string\",\"integer\"],\"description\":\"Limite superior u64 (0..10000000000)\"}},\"examples\":[{\"n\":1000000}],\"required\":[\"n\"],\"additionalProperties\":false}}";

pub const JSON_BIG =
    "{\"name\":\"big\",\"description\":\"Enteros arbitrarios, decimales de alta precision, primos (isprime, primecount), campo primo y curvas elipticas (secp256k1 o personalizada y^2=x^3+a*x+b con p|ca|cb|cn|gx|gy). op: add|sub|mul|div|mod|pow|powmod|invmod|gcd|sqrt|neg|abs|cmp|isprime|primecount|fadd|fsub|fmul|fdiv|fsqrt|madd|msub|mmul|mdiv|mpow|msqrt|econcurve|ecadd|ecneg|ecmul|ecgen|ecdecomp|ecenum|ecord. Campos: a, b, m, e, px, py, qx, qy, k, p, ca, cb, cn, gx, gy, prec, out.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"op\":{\"type\":\"string\"},\"a\":{\"type\":\"string\"},\"b\":{\"type\":\"string\"},\"m\":{\"type\":\"string\"},\"e\":{\"type\":\"string\"},\"px\":{\"type\":\"string\"},\"py\":{\"type\":\"string\"},\"qx\":{\"type\":\"string\"},\"qy\":{\"type\":\"string\"},\"k\":{\"type\":\"string\"},\"p\":{\"type\":\"string\"},\"ca\":{\"type\":\"string\"},\"cb\":{\"type\":\"string\"},\"cn\":{\"type\":\"string\"},\"gx\":{\"type\":\"string\"},\"gy\":{\"type\":\"string\"},\"prec\":{\"type\":\"integer\",\"minimum\":1,\"maximum\":500},\"out\":{\"type\":\"string\",\"enum\":[\"dec\",\"hex\",\"both\"],\"default\":\"dec\"}},\"examples\":[{\"op\":\"powmod\",\"a\":\"2\",\"e\":\"10\",\"m\":\"1000\"},{\"op\":\"isprime\",\"a\":\"2305843009213693951\"},{\"op\":\"primecount\",\"a\":\"1000000\"},{\"op\":\"ecmul\",\"px\":\"3\",\"py\":\"6\",\"k\":\"2\",\"p\":\"43\",\"ca\":\"0\",\"cb\":\"7\"}],\"required\":[\"op\"],\"additionalProperties\":false}}";

pub const Herramienta = struct {
    nombre: []const u8,
    json: []const u8,
};

pub const HERRAMIENTAS = [_]Herramienta{
    .{ .nombre = CALC, .json = JSON_CALC },
    .{ .nombre = BIG, .json = JSON_BIG },
    .{ .nombre = PRIME_CHECK, .json = JSON_PRIME_CHECK },
    .{ .nombre = PRIME_COUNT, .json = JSON_PRIME_COUNT },
    .{ .nombre = AYUDA, .json = JSON_AYUDA },
};

pub const COMANDOS = blk: {
    var out: [HERRAMIENTAS.len][]const u8 = undefined;
    for (HERRAMIENTAS, 0..) |h, i| out[i] = h.nombre;
    break :blk out;
};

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
    try std.testing.expect(std.mem.indexOf(u8, MANIFIESTO, "\"nombre\":\"mcp-math\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, MANIFIESTO, "\"isprime\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, MANIFIESTO, "\"primecount\"") != null);
}
