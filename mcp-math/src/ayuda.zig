const std = @import("std");

pub const TOPICS = "all|ops|ejemplos|calc|big|primos";

pub const USAGE_CLI =
    \\mcp-math — Motor matematico MCP y CLI
    \\
    \\Uso:
    \\  math                       Servidor MCP por stdio (JSON-RPC 2.0)
    \\  math --expr "<expr>"       Evalua una expresion (--digits N, --frac)
    \\  math --op <op> [campos]    Ejecuta operacion big/primos/campo/EC
    \\  math --isprime <n>         Verifica primalidad determinista (u64) + divisor
    \\  math --primecount <n>      Cuenta primos pi(n) con Cantor-Primorial Wheel-30
    \\  math --registro            Imprime el manifiesto JSON de registro
    \\  math --help [tema]         Ayuda (temas: all|ops|ejemplos|calc|big|primos)
    \\  math --version             Muestra nombre y version
;

const MD_CALC =
    \\## `calc` — Evaluador de expresiones
    \\
    \\- Operadores: `+`, `-`, `*`, `/`, `%`, `^` (potencia), parentesis `(...)`
    \\- Funciones: `sqrt`, `abs`, `sin`, `cos`, `tan`, `asin`, `acos`, `atan`, `ln`, `log`, `exp`, `floor`, `ceil`, `round`, `min`, `max`
    \\- Constantes: `pi`, `e`
    \\- Opciones: `digits` (0..15), `frac` (`true` agrega fraccion exacta `p/q`)
;

const MD_OPS =
    \\## Operaciones de `big`
    \\
    \\- **Enteros arbitrarios**: `add`, `sub`, `mul`, `div`, `mod`, `pow`, `powmod`, `invmod`, `gcd`, `sqrt`, `neg`, `abs`, `cmp`
    \\- **Primos (u64)**:
    \\  - `isprime` (`a`): Miller-Rabin determinista + Pollard's Rho + ley diofantica `6k +/- 1`
    \\  - `primecount` (`a`): Criba segmentada paralela Cantor-Primorial Wheel-30 (hasta `10^10`)
    \\- **Flotantes de alta precision** (`prec` 1..500): `fadd`, `fsub`, `fmul`, `fdiv`, `fsqrt`
    \\- **Campo finito F_p** (`m`): `madd`, `msub`, `mmul`, `mdiv`, `mpow`, `msqrt`
    \\- **Curvas elipticas**: `econcurve`, `ecadd`, `ecneg`, `ecmul`, `ecgen`, `ecdecomp`, `ecenum`, `ecord`
;

const MD_EJEMPLOS =
    \\## Ejemplos
    \\
    \\- `math --expr "2^10 + sqrt(144)" --digits 4`
    \\- `math --op isprime --a 2305843009213693951`
    \\- `math --op primecount --a 1000000`
    \\- `math --op powmod --a 2 --e 10 --m 1000`
    \\- `math --op ecmul --px 3 --py 6 --k 2 --p 43 --ca 0 --cb 7`
;

const MD_PRIMOS =
    \\## `prime_check` y `prime_count` — Motor de Primos
    \\
    \\- **`prime_check`** (`n`, `factorize`, `next_prime`): Miller-Rabin determinista (7 bases de Jaeschke para todo `u64`) + Pollard's Rho + ley diofantica `6k +/- 1`.
    \\- **`prime_count`** (`n`): Criba segmentada paralela Cantor-Primorial Wheel-30 (`mod 30`, cache L1 16 KB, hasta `10^10`).
    \\- Tambien disponibles en `big` via `op="isprime"` y `op="primecount"`.
;

const MD_ALL =
    \\# mcp-math — Ayuda
    \\
++ MD_CALC ++ "\n\n" ++ MD_OPS ++ "\n\n" ++ MD_PRIMOS ++ "\n\n" ++ MD_EJEMPLOS;

pub fn topicMd(topic: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, topic, "all")) return MD_ALL;
    if (std.mem.eql(u8, topic, "calc")) return MD_CALC;
    if (std.mem.eql(u8, topic, "ops") or std.mem.eql(u8, topic, "big")) return MD_OPS;
    if (std.mem.eql(u8, topic, "primos")) return MD_PRIMOS;
    if (std.mem.eql(u8, topic, "ejemplos")) return MD_EJEMPLOS;
    return null;
}

pub fn sugerir(arg: []const u8, flags: []const []const u8) ?[]const u8 {
    var best: ?[]const u8 = null;
    var best_score: usize = 0;
    for (flags) |f| {
        const len = @min(arg.len, f.len);
        var common: usize = 0;
        for (0..len) |i| {
            if (arg[i] == f[i]) common += 1 else break;
        }
        if (common > best_score and common >= 3) {
            best_score = common;
            best = f;
        }
    }
    return best;
}
