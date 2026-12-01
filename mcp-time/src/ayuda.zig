// Textos de ayuda (fuente unica: los comparten la herramienta MCP `time_help`
// y el CLI `--help-topic`). `topicMd` centraliza el mapeo topic -> Markdown.
//
// Orden por bloques: `all` es un INDICE (tabla de herramientas + uso rapido);
// cada topic es un bloque corto y autocontenido. Ninguna rama es un manual.
//
// `v` de la cabecera sale de `registro.zig` (fuente unica de la version).

const std = @import("std");
const registro = @import("registro.zig");

pub fn topicMd(topic: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, topic, "all")) return HELP_ALL;
    if (std.mem.eql(u8, topic, "time")) return HELP_TIME;
    if (std.mem.eql(u8, topic, "fecha")) return HELP_FECHA;
    if (std.mem.eql(u8, topic, "dif")) return HELP_DIF;
    if (std.mem.eql(u8, topic, "laborable")) return HELP_LABORABLE;
    if (std.mem.eql(u8, topic, "detalle")) return HELP_DETALLE;
    if (std.mem.eql(u8, topic, "epoca")) return HELP_EPOCA;
    if (std.mem.eql(u8, topic, "formato")) return HELP_FORMATO;
    if (std.mem.eql(u8, topic, "zones")) return HELP_ZONES;
    return null;
}

pub const TOPICS = "all|time|fecha|dif|laborable|detalle|epoca|formato|zones";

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
    "# Servidor MCP de Tiempo (mcp-time v" ++ registro.VERSION ++ ")\n" ++
    \\
    \\Hora y fecha exactas, conversión de fechas en español, lenguaje natural,
    \\días laborables, semana ISO, epoch y formato strftime. Zonas con horario
    \\de verano (DST) por reglas. Sin dependencias ni internet.
    \\
    \\## Herramientas
    \\
    \\| Herramienta | Para qué sirve | Parámetros |
    \\|---|---|---|
    \\| `time` | Hora actual en cualquier zona | `zone`, `format`, `patron` |
    \\| `fecha` | Convierte y suma/resta fechas (español + natural) | `fecha`, `suma`, `zone`, `format`, `patron` |
    \\| `dif` | Diferencia entre dos fechas | `desde`, `hasta`, `en`, `zone` |
    \\| `laborable` | Días laborables (contar/sumar/es) | `modo`, `desde`, `hasta`, `fecha`, `dias`, `pais`, `feriados`, `zone` |
    \\| `detalle` | Día de la semana, semana ISO, día del año, trimestre | `fecha`, `zone` |
    \\| `epoca` | Unix, Julian Day, MJD, Excel, RFC3339, ISO ordinal | `fecha`, `zone` |
    \\| `formato` | Formato strftime personalizado | `patron`, `fecha`, `zone` |
    \\| `time_help` | Esta ayuda | `topic` |
    \\| `get_lima_time` | Alias de `time` con Lima | `format`, `patron` |
    \\
    \\## Uso rápido
    \\
    \\- Ahora en Lima: `{"zone":"Lima"}`
    \\- ¿Qué día fue hace 100 días? `{"name":"fecha","arguments":{"suma":"-100 dias"}}`
    \\- Próximo viernes: `{"name":"fecha","arguments":{"fecha":"próximo viernes"}}`
    \\- Días laborables: `{"name":"laborable","arguments":{"modo":"contar","desde":"2026-01-01","hasta":"2026-02-01"}}`
    \\- Epoch: `{"name":"epoca","arguments":{"fecha":"2026-10-16"}}`
    \\- Formato: `{"name":"formato","arguments":{"patron":"%A %d de %B de %Y"}}`
    \\
    \\## Zonas
    \\
    \\Ciudad (`Tokyo`), IANA (`Asia/Tokyo`) u offset (`UTC-5`, `UTC+5:30`, `+9`).
    \\Las zonas con nombre aplican DST por reglas (EE.UU., UE, Chile, Australia,
    \\Nueva Zelanda, Egipto, México histórico). Pide `time_help` con `topic=zones`.
    \\
    \\## Notas
    \\
    \\- Acepta tildes o no, y mayúsculas/minúsculas indistintamente.
    \\- Años válidos 1-9999 (gregoriano proléptico). Meses/años se suman por
    \\  calendario (31 ene + 1 mes = 28 feb).
    \\- La hora sale del reloj del sistema; asegura NTP sincronizado.
    ;

pub const HELP_TIME =
    \\# Herramienta `time`
    \\
    \\Hora y fecha exactas en la zona pedida (con DST).
    \\
    \\- `zone` (opcional, def. `Lima`): `Lima`, `Tokyo`, `Madrid`, `America/Lima`,
    \\  `UTC-5`, `UTC+5:30`, `+9`. `zone=help` da un resumen.
    \\- `format` (opcional, def. `all`): `all` | `iso` | `human` | `unix`.
    \\- `patron` (opcional): formato strftime. Ej. `%A %d de %B de %Y %H:%M`.
    \\
    \\Devuelve (format=all): `iso`, `human`, `weekday`, `timezone`, `utc_offset`,
    \\`dst` (bool), `unix_sec`, `unix_ms` (y `format` si se pide `patron`).
;

pub const HELP_FECHA =
    \\# Herramientas `fecha` y `dif`
    \\
    \\## `fecha`: convierte y desplaza
    \\
    \\- `fecha` (def. `ahora`): `ahora|hoy|ayer|mañana|anteayer`, unix
    \\  (`1792126800`, `@...`, negativo), ISO, `D/M/A`, `D de mes de A`,
    \\  eventos (`segunda guerra mundial`, `apollo 11`, `halley`, `año 2400`).
    \\- Lenguaje natural: `próximo viernes`, `el lunes que viene`, `este sábado`,
    \\  `último lunes de mayo`, `primer día de febrero`, `fin de mes`,
    \\  `en 3 semanas`, `hace 2 meses`, `mañana a las 9`, `medianoche`, `mediodía`.
    \\- `suma` (opcional): `100 dias`, `-3 horas`, `1 mes`, `2 horas, 30 minutos`
    \\  o ISO-8601 `P1Y2M3DT4H`. Unidades: s, min, h, dias, semanas, meses, años.
    \\- `zone`, `format`, `patron` como en `time`. Responde + `relacion` y `suma`.
    \\
    \\## `dif`: diferencia
    \\
    \\- `desde` (obligatorio), `hasta` (def. `ahora`): mismos formatos.
    \\- `en` (def. `dias`): `segundos|minutos|horas|dias|semanas` para `total`.
    \\- Devuelve `total`, `desglose`, `desde_rel`, `hasta_rel`.
    \\
    \\```json
    \\{"name":"fecha","arguments":{"fecha":"próximo viernes"}}
    \\{"name":"fecha","arguments":{"suma":"-100 dias"}}
    \\{"name":"dif","arguments":{"desde":"01/01/2026","hasta":"25/12/2026"}}
    \\```
;

pub const HELP_DIF =
    \\# Herramienta `dif`
    \\
    \\Diferencia entre dos fechas (pasado/presente/futuro).
    \\
    \\- `desde` (obligatorio), `hasta` (def. `ahora`): los mismos formatos que `fecha`.
    \\- `en` (def. `dias`): `segundos|minutos|horas|dias|semanas` para `total`.
    \\- `zone` (def. `Lima`).
    \\
    \\Devuelve `desde`, `hasta` (ISO), `total` (en `en`), `en`, `desglose`
    \\("100 días"), `desde_rel` y `hasta_rel`.
;

pub const HELP_LABORABLE =
    \\# Herramienta `laborable`
    \\
    \\Días laborables: lunes a viernes menos feriados.
    \\
    \\- `modo`: `contar` | `sumar` | `es`.
    \\  - `contar`: `desde` (obligatorio), `hasta` (def. `ahora`) -> nº de laborables.
    \\  - `sumar`: `fecha` (def. `ahora`), `dias` (entero, puede ser negativo) -> fecha resultante.
    \\  - `es`: `fecha` (def. `ahora`) -> ¿es laborable? + motivo.
    \\- `pais` (opcional): `pe|us|mx|es|cl|ar` (feriados nacionales principales).
    \\- `feriados` (opcional): lista de `"MM-DD"` (anuales) o fechas exactas.
    \\- `zone` (def. `Lima`).
    \\
    \\```json
    \\{"name":"laborable","arguments":{"modo":"contar","desde":"2026-01-01","hasta":"2026-02-01","pais":"pe"}}
    \\{"name":"laborable","arguments":{"modo":"sumar","fecha":"2026-01-02","dias":1}}
    \\```
;

pub const HELP_DETALLE =
    \\# Herramienta `detalle`
    \\
    \\Desglose de una fecha (en la zona pedida).
    \\
    \\- `fecha` (def. `ahora`), `zone` (def. `Lima`).
    \\
    \\Devuelve: `iso`, `human`, `weekday`/`weekday_num`, `day_of_year`,
    \\`iso_week` (YYYY-Www-D), `iso_year`/`iso_week_num`/`iso_weekday`,
    \\`quarter`, `month`/`month_num`, `days_in_month`, `is_leap`,
    \\`is_weekend`, `timezone`, `utc_offset`, `dst`, `unix_sec`, `unix_ms`.
;

pub const HELP_EPOCA =
    \\# Herramienta `epoca`
    \\
    \\Estándares de fecha para interoperabilidad.
    \\
    \\- `fecha` (def. `ahora`), `zone` (def. `Lima`).
    \\
    \\Devuelve: `iso`, `rfc3339`, `unix_sec`, `unix_ms`, `unix_us`, `unix_ns`,
    \\`julian_day`, `mjd`, `excel_serial`, `iso_ordinal` (YYYY-DDD), `iso_week`.
;

pub const HELP_FORMATO =
    \\# Herramienta `formato`
    \\
    \\Formatea una fecha con un patrón tipo strftime (en español).
    \\
    \\- `patron` (obligatorio), `fecha` (def. `ahora`), `zone` (def. `Lima`).
    \\
    \\Specs: `%Y` año, `%y` 2 dígitos, `%m` mes, `%d` día, `%e` día (espacio),
    \\`%H %M %S` hora, `%j` día del año, `%V %G %u` ISO, `%A %a` día semana,
    \\`%B %b` mes, `%p` AM/PM, `%z` offset, `%s` unix, `%q` trimestre,
    \\`%F`=Y-m-d, `%T`=H:M:S, `%R`=H:M, `%D`=m/d/y, `%%` el signo.
    \\
    \\```json
    \\{"name":"formato","arguments":{"patron":"%A %d de %B de %Y, %H:%M"}}
    \\```
;

pub const HELP_ZONES =
    \\# Zonas soportadas
    \\
    \\Escribe ciudad, IANA u offset. Ejemplos: `Lima`, `America/Lima`, `Tokyo`,
    \\`Madrid`, `New York`, `UTC`, `UTC-5`, `GMT+9`, `UTC+5:30`, `+9`, `-3:30`.
    \\
    \\## Tabla (con DST por reglas)
    \\
    \\| Zona | Ciudad | Estándar | Verano |
    \\|---|---|---|---|
    \\| UTC | UTC | +00:00 | — |
    \\| America/Lima | Lima | -05:00 | — |
    \\| America/Bogota | Bogota | -05:00 | — |
    \\| America/Mexico_City | Ciudad de Mexico | -06:00 | (abolido 2022) |
    \\| America/New_York | Nueva York | -05:00 | -04:00 |
    \\| America/Chicago | Chicago | -06:00 | -05:00 |
    \\| America/Denver | Denver | -07:00 | -06:00 |
    \\| America/Los_Angeles | Los Angeles | -08:00 | -07:00 |
    \\| America/Sao_Paulo | Sao Paulo | -03:00 | — |
    \\| America/Buenos_Aires | Buenos Aires | -03:00 | — |
    \\| America/Santiago | Santiago | -04:00 | -03:00 |
    \\| America/Caracas | Caracas | -04:00 | — |
    \\| Pacific/Honolulu | Honolulu | -10:00 | — |
    \\| Europe/London | Londres | +00:00 | +01:00 |
    \\| Europe/Madrid | Madrid | +01:00 | +02:00 |
    \\| Europe/Paris | Paris | +01:00 | +02:00 |
    \\| Europe/Berlin | Berlin | +01:00 | +02:00 |
    \\| Europe/Moscow | Moscu | +03:00 | — |
    \\| Africa/Cairo | El Cairo | +02:00 | +03:00 |
    \\| Africa/Lagos | Lagos | +01:00 | — |
    \\| Africa/Johannesburg | Johannesburgo | +02:00 | — |
    \\| Asia/Dubai | Dubai | +04:00 | — |
    \\| Asia/Karachi | Karachi | +05:00 | — |
    \\| Asia/Kolkata | Nueva Delhi | +05:30 | — |
    \\| Asia/Dhaka | Daca | +06:00 | — |
    \\| Asia/Bangkok | Bangkok | +07:00 | — |
    \\| Asia/Singapore | Singapur | +08:00 | — |
    \\| Asia/Shanghai | Shanghai | +08:00 | — |
    \\| Asia/Tokyo | Tokio | +09:00 | — |
    \\| Asia/Seoul | Seul | +09:00 | — |
    \\| Australia/Sydney | Sidney | +10:00 | +11:00 |
    \\| Pacific/Auckland | Auckland | +12:00 | +13:00 |
    \\
    \\Offsets genéricos `UTC±H` (0-14) y `UTC±H:MM` (00/15/30/45) siempre exactos.
    \\Las reglas DST cubren ~1981-2100; fuera de ese rango se usa hora estándar.
;

pub const USAGE_CLI =
    \\Uso: world-time [opciones]
    \\     world-time --help [tema]   Ayuda general o de un tema
    \\     world-time --version       Version
    \\     world-time --registro      Manifiesto JSON firmado
    \\
    \\Temas: all|time|fecha|dif|laborable|detalle|epoca|formato|zones
    \\  world-time --help <tema>   (equivale a --help-topic <tema>; all = indice)
    \\
    \\  --zone Z, -z Z        Zona: ciudad, IANA u offset (def. Lima)
    \\  --format F, -f F      all|iso|human|unix (def. all)
    \\  --patron P            Formato strftime (ej. "%A %d de %B")
    \\  --fecha F             Base: ahora|ayer|ISO|D/M/A|natural|unix
    \\  --suma S              Desplazamiento: "-100 dias", "P1Y2M3D"
    \\  --desde A --hasta B   Diferencia (hasta def. ahora)
    \\  --en U                segundos|minutos|horas|dias|semanas (def. dias)
    \\  --modo M              contar|sumar|es (días laborables)
    \\  --dias N              Entero (modo=sumar)
    \\  --pais P              pe|us|mx|es|cl|ar (feriados)
    \\  --feriados L          Lista separada por comas: "MM-DD,2026-07-28"
    \\  --detalle             Desglose de la fecha (semana ISO, día del año, ...)
    \\  --epoca               Estándares (unix, Julian, Excel, ...)
    \\  --formato             Aplica solo el --patron (sin el resto del objeto fecha)
    \\  --help-topic T        all|time|fecha|dif|laborable|detalle|epoca|formato|zones
    \\  --help [T], -h        Ayuda general o del tema T (ej. `world-time --help laborable`)
    \\  --version, -V         Version del binario
    \\  --registro            Manifiesto JSON firmado
    \\
    \\CLI <-> MCP (mismos datos, distinto nombre):
    \\  --zone / -z    -> zone
    \\  --format / -f  -> format
    \\  --patron       -> patron
    \\  --fecha        -> fecha
    \\  --suma         -> suma
    \\  --desde/hasta  -> desde / hasta
    \\  --modo/dias    -> modo / dias
    \\  --pais         -> pais
    \\
    \\Ejemplos:
    \\  world-time --zone Tokyo --format iso
    \\  world-time --fecha "próximo viernes" --patron "%A %d/%m/%Y"
    \\  world-time --modo contar --desde 2026-01-01 --hasta 2026-02-01 --pais pe
    \\  world-time --epoca --fecha 2026-10-16
;
