//! Textos de ayuda de mcp-runner (fuente unica: la herramienta MCP
//! `runner_help` y el CLI `--help`).
//!
//! Orden por bloques: `all` es un INDICE (tabla + uso rapido); `run_code`
//! detalla esa herramienta. Ningun bloque es un manual.
//! La version de la cabecera sale de `registro.zig` (fuente unica).

const std = @import("std");
const registro = @import("registro.zig");

pub fn topicMd(topic: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, topic, "all")) return HELP_ALL;
    if (std.mem.eql(u8, topic, "run_code")) return HELP_RUN_CODE;
    return null;
}

pub const TOPICS = "all|run_code";

/// Sugerencia barata para `argumento desconocido`: prefijo comun mas largo
/// (ignora los guiones iniciales; exige >=2 caracteres utiles).
pub fn sugerir(arg: []const u8, flags: []const []const u8) ?[]const u8 {
    if (std.mem.indexOf(u8, arg, "help") != null) return "--help";
    const a = if (std.mem.startsWith(u8, arg, "--")) arg[2..] else arg;
    if (a.len == 0) return null;
    var best: ?[]const u8 = null;
    var best_len: usize = 0;
    for (flags) |f| {
        const b = if (std.mem.startsWith(u8, f, "--")) f[2..] else f;
        if (b.len == 0) continue;
        var n: usize = 0;
        while (n < a.len and n < b.len and a[n] == b[n]) : (n += 1) {}
        if (n >= 2 and n > best_len) {
            best_len = n;
            best = f;
        }
    }
    return best;
}

pub const HELP_ALL =
    "# Servidor MCP Runner (mcp-runner v" ++ registro.VERSION ++ ")\n" ++
    \\
    \\Compila y ejecuta codigo en varios lenguajes dentro de un disco RAM
    \\para no desgastar el SSD. Zig sin dependencias, 1 proceso por llamada.
    \\
    \\## Herramientas
    \\
    \\| Herramienta | Para que sirve | Parametros |
    \\|---|---|---|
    \\| `run_code` | Compila y ejecuta codigo | `code`, `file`, `lang`, `ramdisk`, `max_bytes`, `timeout_ms` |
    \\| `runner_help` | Esta ayuda | `topic: all\|run_code` |
    \\
    \\## Uso rapido
    \\
    \\- Python: `{"name":"run_code","arguments":{"lang":"python","code":"print(2+2)"}}`
    \\- Zig: `{"name":"run_code","arguments":{"lang":"zig","file":"C:/x/main.zig"}}`
    \\
    \\## Notas
    \\
    \\- `code` o `file` (uno es obligatorio). `lang` se infiere por extension.
    \\- Todo se escribe/compila en `ramdisk` (def. `R:\runner`).
    \\- La salida se recorta segun `max_bytes`; `timeout_ms` acota la ejecucion.
    \\- Pide `runner_help` con `topic=run_code` para el detalle.
    ;

pub const HELP_RUN_CODE =
    \\# Herramienta `run_code`
    \\
    \\Compila y ejecuta un fragmento o archivo de codigo y devuelve su salida.
    \\
    \\## Parametros
    \\
    \\- `code` (texto): codigo fuente. Alternativa a `file`.
    \\- `file` (texto): ruta a un archivo fuente (se infiere `lang` por extension).
    \\- `lang` (def. `rust`): `rust` | `zig` | `c` | `cpp` | `python` | `ts` | `js`.
    \\- `ramdisk` (def. `R:\runner`): carpeta de trabajo (ideal: disco RAM).
    \\- `max_bytes` (0 = todos): tope de salida devuelta (recorta, no aborta).
    \\- `timeout_ms` (0 = sin tope extra): acota la compilacion/ejecucion.
    \\
    \\## Que devuelve
    \\
    \\La salida combinada del programa (stdout/stderr) y, si aplica, el codigo de
    \\salida. En timeout o error de compilacion devuelve `isError` con el motivo.
    \\
    \\## Ejemplos copiables
    \\
    \\```json
    \\{"name":"run_code","arguments":{"lang":"python","code":"print(sum(range(10)))"}}
    \\{"name":"run_code","arguments":{"lang":"zig","file":"C:/proj/main.zig","timeout_ms":30000}}
    \\```
    \\
    \\## Notas
    \\
    \\- Usa `file` para programas largos (el codigo inline se escribe al ramdisk).
    \\- El arbol de procesos se mata completo al vencer `timeout_ms` (sin huerfanos).
;

pub const USAGE_CLI =
    \\Uso: mcp-runner --code "..." [--lang rust|zig|c|cpp|python|ts|js]
    \\              [--file RUTA] [--ramdisk R:\runner]
    \\              [--max-bytes N] [--timeout-ms N]
    \\     mcp-runner --help [tema]      Ayuda general o de un tema
    \\     mcp-runner --version          Version
    \\     mcp-runner --registro         Manifiesto JSON firmado
    \\
    \\Temas: all|run_code
    \\  mcp-runner --help <tema>   (equivale a --help-topic <tema>; all = indice)
    \\
    \\  --code S        Codigo fuente a compilar/ejecutar
    \\  --file RUTA     Archivo fuente (alternativa a --code; infiere el lenguaje)
    \\  --lang L        rust|zig|c|cpp|python|ts|js (def. rust)
    \\  --ramdisk DIR   Carpeta de trabajo (def. R:\runner)
    \\  --max-bytes N   0 = todos (recorta, no aborta)
    \\  --timeout-ms N  Tope de tiempo de compilacion/ejecucion
    \\  --help-topic T  all|run_code : imprime la ayuda y sale
    \\  --help [T], -h  Ayuda general o del tema T (ej. `mcp-runner --help run_code`)
    \\  --version, -V   Version del binario
    \\  --registro      Manifiesto JSON firmado
    \\
    \\CLI <-> MCP (mismos datos, distinto nombre):
    \\  --code        -> code
    \\  --file        -> file
    \\  --lang        -> lang
    \\  --ramdisk     -> ramdisk
    \\  --max-bytes   -> max_bytes
    \\  --timeout-ms  -> timeout_ms
    \\
    \\Ejemplo:
    \\  mcp-runner --lang python --code "print(2+2)"
;
