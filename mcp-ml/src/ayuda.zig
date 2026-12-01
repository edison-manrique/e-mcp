// Textos de ayuda (fuente unica: los comparten la herramienta MCP `ml_help`
// y el CLI `--help-topic`). Orden por bloques: `all` es indice, `ops` lista
// operaciones, `ejemplos` son casos copiables. La version sale de `registro.zig`.

const std = @import("std");
const registro = @import("registro.zig");

pub const TOPICS = "all|ops|ejemplos|chaos_lorenz|sindy|sindy_dynamical|sindy_load_predict|svd|sequence|dmd|pinv|model_load|koopman|koopman_predict|koopman_load_predict|pdefind";

pub fn topicMd(topic: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, topic, "all")) return HELP_ALL;
    if (std.mem.eql(u8, topic, "ops")) return HELP_OPS;
    if (std.mem.eql(u8, topic, "ejemplos")) return HELP_EX;
    if (std.mem.eql(u8, topic, "chaos_lorenz")) return HELP_ALL;
    if (std.mem.eql(u8, topic, "sindy") or std.mem.eql(u8, topic, "sindy_dynamical") or
        std.mem.eql(u8, topic, "sindy_load_predict") or
        std.mem.eql(u8, topic, "svd") or
        std.mem.eql(u8, topic, "sequence") or std.mem.eql(u8, topic, "dmd") or
        std.mem.eql(u8, topic, "pinv") or std.mem.eql(u8, topic, "model_load") or
        std.mem.eql(u8, topic, "koopman") or std.mem.eql(u8, topic, "koopman_predict") or
        std.mem.eql(u8, topic, "koopman_load_predict") or std.mem.eql(u8, topic, "pdefind")) return HELP_EX;
    return null;
}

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
    "# Motor ML MCP (mcp-ml v" ++ registro.VERSION ++ ")\n" ++
    \\
    \\Scientific Machine Learning: SINDy, SVD, DMD, Koopman, PDE-FIND,
    \\secuencias y caos. Zig sin dependencias, 1 proceso por llamada.
    \\
    \\## Herramientas
    \\
    \\| Herramienta | Para que sirve | Parametros |
    \\|---|---|---|
    \\| `chaos_lorenz` | Lyapunov de Lorenz | (sin params) |
    \\| `sindy` | Regresion simbolica SINDy/STLSQ | `data` (CSV), `threshold`, `vars`, `irls`, `stlsq_iters`, `huber`, `noise_gate`, `snap`, `interactions`, `save`, `ridge`, `activations` |
    \\| `sindy_dynamical` | SINDy de trayectorias con SG | `data` (t,x...), `window_half`, `threshold`, `vars`, `irls`, `stlsq_iters`, `huber`, `noise_gate`, `snap`, `interactions`, `ridge`, `activations`, `save` |
    \\| `sindy_load_predict` | Predice con modelo SINDy guardado | `model` (JSON), `data` (CSV) o `x` (punto) |
    \\| `svd` | SVD de matriz CSV (m>=n) | `data` |
    \\| `sequence` | Predice siguiente termino | `values` (coma-sep) |
    \\| `dmd` | DMD sobre snapshots | `data`, `dt`, `rank` |
    \\| `pinv` | Pseudo-inversa Moore-Penrose | `data` |
    \\| `koopman` | Operador Koopman (EDMD) | `data`, `basis`, `ridge`, `save` |
    \\| `koopman_predict` | Predice n pasos | `data`, `steps`, `basis`, `ridge` |
    \\| `koopman_load_predict` | Carga modelo Koopman y predice | `path`, `x0`, `steps` |
    \\| `pdefind` | Descubre EDP (PDE-FIND) | `data`, `dt`, `dx` |
    \\| `model_load` | Carga modelo guardado | `path` |
    \\| `ml_help` | Esta ayuda | `topic: all\|ops\|ejemplos` |
    \\
    \\## Uso rapido
    \\
    \\- SINDy: `{"name":"sindy","arguments":{"data":"datos.csv","threshold":0.01}}`
    \\- SVD: `{"name":"svd","arguments":{"data":"matriz.csv"}}`
    \\- Secuencia: `{"name":"sequence","arguments":{"values":"0,1,4,9,16"}}`
    \\
    \\## Notas
    \\
    \\- Entrada CSV: ultima columna = target (sindy), o matriz completa (svd/pinv/dmd/pdefind).
    \\- Sin red; errores con `isError` y tip accionable.
    ;

pub const HELP_OPS =
    \\# Operaciones de mcp-ml
    \\
    \\## chaos_lorenz
    \\Exponente de Lyapunov del atractor de Lorenz (sin params).
    \\
    \\## sindy
    \\Regresion simbolica SINDy/STLSQ. Params: data (CSV), threshold (0.015), vars, irls (2), stlsq_iters (8), huber (1.345, 0=auto), noise_gate (true), snap (true), interactions (false), ridge (0), activations (default id,sqr), save (ruta).
    \\Tokens de activaciones: id,sin,cos,sqr,cube,exp,expneg,ln,tanh,inv,sqrt,inv_sqr,poly2,poly3.
    \\El CSV admite coma, punto y coma o tabulador; cabecera opcional, comentarios con # y BOM UTF-8.
    \\
    \\## sindy_dynamical
    \\SINDy de trayectorias dx/dt = f(x). CSV: 1a columna = tiempo, resto = estados. Estima derivadas con Savitzky-Golay (window_half, def 15). Params: data, window_half, threshold, vars, irls, stlsq_iters, huber, noise_gate, snap, interactions, ridge, activations, save.
    \\
    \\## sindy_load_predict
    \\Predice con un modelo SINDy guardado (JSON de sindy o sindy_dynamical). Params: model (ruta), data (CSV de entradas, sin target) o x (punto coma-sep). Modelos dinamicos devuelven un vector de derivadas por fila.
    \\
    \\## svd
    \\SVD de matriz CSV m x n (m>=n). Devuelve valores singulares y rango.
    \\
    \\## sequence
    \\Predice el siguiente termino de una serie (coma-separados).
    \\
    \\## dmd
    \\DMD sobre snapshots n x m. Params: data, dt (1), rank (10, >=1).
    \\
    \\## pinv
    \\Pseudo-inversa Moore-Penrose de matriz CSV. Devuelve matriz n x m.
    \\
    \\## koopman
    \\Operador Koopman/EDMD. Params: data, basis (state|poly2|poly3), ridge (1e-7), save.
    \\
    \\## koopman_predict
    \\Predice n pasos. Params: data, steps (5), basis (poly2), ridge (1e-7).
    \\
    \\## koopman_load_predict
    \\Carga un modelo Koopman guardado y predice. Params: path, x0 (coma-sep), steps (5).
    \\
    \\## pdefind
    \\Descubre EDP. Params: data, dt (1), dx (1).
    \\
    \\## model_load
    \\Carga modelo guardado JSON. Params: path.
    \\
    \\## ml_help
    \\Ayuda en Markdown. Param topic: all|ops|ejemplos.
;

pub const HELP_EX =
    \\# Ejemplos de mcp-ml
    \\
    \\```json
    \\{"name":"sindy","arguments":{"data":"datos.csv","threshold":0.01}}
    \\{"name":"sindy_dynamical","arguments":{"data":"trayectoria.csv","window_half":21,"activations":"id,sqr"}}
    \\{"name":"sindy_load_predict","arguments":{"model":"modelo.json","x":"0.5,1.2"}}
    \\{"name":"svd","arguments":{"data":"matriz.csv"}}
    \\{"name":"sequence","arguments":{"values":"0,1,4,9,16"}}
    \\{"name":"dmd","arguments":{"data":"snapshots.csv","dt":0.1}}
    \\{"name":"pinv","arguments":{"data":"matriz.csv"}}
    \\{"name":"koopman","arguments":{"data":"trans.csv","basis":"poly2"}}
    \\{"name":"koopman_predict","arguments":{"data":"trans.csv","steps":10}}
    \\{"name":"koopman_load_predict","arguments":{"path":"modelo.json","x0":"1,2","steps":5}}
    \\{"name":"pdefind","arguments":{"data":"u.csv","dt":0.1,"dx":0.5}}
    \\```
;

pub const USAGE_CLI =
    \\Uso: mcp-ml [opciones]
    \\     mcp-ml --help [tema]      Ayuda general o de un tema
    \\     mcp-ml --version          Version
    \\     mcp-ml --registro         Manifiesto JSON firmado
    \\
    \\Temas: all|ops|ejemplos|chaos_lorenz|sindy|sindy_dynamical|sindy_load_predict|svd|sequence|dmd|pinv|model_load|koopman|koopman_predict|koopman_load_predict|pdefind
    \\  mcp-ml --help <tema>   (equivale a --help-topic <tema>; all = indice)
    \\
    \\  --chaos                    Lyapunov de Lorenz
    \\  --sindy --data PATH [--threshold N] [--vars N] [--save PATH]
    \\    [--irls N] [--stlsq-iters N] [--huber N] [--noise-gate BOOL] [--snap BOOL]
    \\    [--ridge-sindy N] [--activations LISTA] [--interactions BOOL]
    \\  --sindy-dynamical --data PATH [--window-half N] [--threshold N] [--save PATH]
    \\    [--irls N] [--stlsq-iters N] [--huber N] [--noise-gate BOOL] [--snap BOOL]
    \\    [--ridge-sindy N] [--activations LISTA] [--interactions BOOL]
    \\  --sindy-load PATH --data ENTRADAS.csv   (o --x0 "a,b,...")
    \\  --svd --data PATH
    \\  --sequence --values "a,b,c,..."
    \\  --dmd --data PATH [--dt N] [--rank N]
    \\  --pinv --data PATH
    \\  --koopman --data PATH [--basis state|poly2|poly3] [--ridge N] [--save PATH]
    \\  --koopman-predict --data PATH [--steps N] [--basis ...] [--ridge N]
    \\  --pdefind --data PATH [--dt N] [--dx N]
    \\  --koopman-load PATH --x0 "a,b,..." [--steps N]
    \\  --model-load PATH
    \\  --help-topic T   all|ops|ejemplos|<tool> : imprime la ayuda y sale
    \\  --help [T], -h   Ayuda general o del tema T (ej. `mcp-ml --help sindy`)
    \\  --version, -V    Version del binario
    \\  --registro       Manifiesto JSON firmado
    \\
    \\CLI <-> MCP (mismos datos, distinto nombre):
    \\  --chaos                  -> chaos_lorenz
    \\  --sindy                  -> sindy
    \\  --sindy-dynamical        -> sindy_dynamical
    \\  --sindy-load             -> sindy_load_predict
    \\  --svd                    -> svd
    \\  --sequence               -> sequence
    \\  --dmd                    -> dmd
    \\  --pinv                   -> pinv
    \\  --koopman                -> koopman
    \\  --koopman-predict        -> koopman_predict
    \\  --koopman-load           -> koopman_load_predict
    \\  --pdefind                -> pdefind
    \\  --data/--save/--model-load -> data / save / path
;
