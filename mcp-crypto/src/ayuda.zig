// Textos de ayuda (fuente unica: los comparten la herramienta MCP `crypto_help`
// y el CLI `--help-topic`). `topicMd` centraliza el mapeo topic -> Markdown.
//
// Orden por bloques: `all` es un INDICE; cada topic es un bloque corto.
// La version de la cabecera sale de `registro.zig` (fuente unica).

const std = @import("std");
const registro = @import("registro.zig");

pub fn topicMd(topic: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, topic, "all")) return HELP_ALL;
    if (std.mem.eql(u8, topic, "derivar")) return HELP_DERIVAR;
    if (std.mem.eql(u8, topic, "generar")) return HELP_GENERAR;
    if (std.mem.eql(u8, topic, "mnemonico")) return HELP_MNEMONICO;
    if (std.mem.eql(u8, topic, "firmar")) return HELP_FIRMAR;
    if (std.mem.eql(u8, topic, "verificar")) return HELP_VERIFICAR;
    if (std.mem.eql(u8, topic, "vanity")) return HELP_VANITY;
    if (std.mem.eql(u8, topic, "puzzle")) return HELP_PUZZLE;
    if (std.mem.eql(u8, topic, "entropia")) return HELP_ENTROPIA;
    if (std.mem.eql(u8, topic, "cifrar")) return HELP_CIFRAR;
    if (std.mem.eql(u8, topic, "descifrar")) return HELP_DESCIFRAR;
    if (std.mem.eql(u8, topic, "poly1305")) return HELP_POLY1305;
    if (std.mem.eql(u8, topic, "aead")) return HELP_AEAD;
    if (std.mem.eql(u8, topic, "puntos")) return HELP_PUNTOS;
    if (std.mem.eql(u8, topic, "punto_mul")) return HELP_PUNTO_MUL;
    if (std.mem.eql(u8, topic, "punto_add")) return HELP_PUNTO_ADD;
    if (std.mem.eql(u8, topic, "punto_neg")) return HELP_PUNTO_NEG;
    if (std.mem.eql(u8, topic, "punto_sub")) return HELP_PUNTO_SUB;
    if (std.mem.eql(u8, topic, "punto_div")) return HELP_PUNTO_DIV;
    if (std.mem.eql(u8, topic, "hexagono")) return HELP_HEXAGONO;
    if (std.mem.eql(u8, topic, "tipos")) return HELP_TIPOS;
    if (std.mem.eql(u8, topic, "aviso")) return HELP_AVISO;
    return null;
}

pub const TOPICS = "all|derivar|generar|mnemonico|firmar|verificar|vanity|puzzle|entropia|cifrar|descifrar|poly1305|aead|puntos|punto_mul|punto_add|punto_neg|punto_sub|punto_div|hexagono|tipos|aviso";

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
    "# Servidor MCP de Criptografia (mcp-crypto v" ++ registro.VERSION ++ ")\n" ++
    \\
    \\Deriva claves/direcciones BTC y ETH, genera claves aleatorias, genera
    \\mnemonicos BIP-39 (con sus direcciones), busca direcciones vanity y
    \\resuelve puzzles (logaritmo discreto) con Pollard's Kangaroo. Todo con
    \\presupuesto de tiempo para no bloquear la conversacion.
    \\
    \\Entropia: motor ChaCha20 + SHA-256 (KDF con separacion de dominio). Sin
    \\semilla usa el CSPRNG del SO por varias vias + jitter + ASLR (funciona en
    \\VPS/sandbox sin CSPRNG). Una `semilla` de TEXTO LIBRE se hashea (SHA-256),
    \\asi que la misma semilla siempre produce las mismas claves.
    \\
    \\Herramientas:
    \\- `derivar`   clave privada -> direcciones (p2pkh, p2sh, p2wpkh, p2tr, eth),
    \\  pubkeys (comprimida/sin comprimir), WIF y decimal.
    \\- `generar`   N claves privadas aleatorias (o deterministas con semilla).
    \\- `mnemonico` genera N mnemonicos BIP-39 aleatorios y deriva sus direcciones;
    \\  con una frase dada, la valida y deriva SUS direcciones.
    \\- `firmar`    firma Schnorr BIP-340 (x-only) de un mensaje; devuelve la
    \\  pubkey x-only y la firma (r||s). Sin MuSig.
    \\- `verificar` verifica una firma BIP-340 (devuelve `valida`).
    \\- `vanity`    busca direcciones que cumplan un patron (multihilo).
    \\- `puzzle`    DLP con Kangaroo: pubkey + rango -> clave privada.
    \\- `entropia`  diagnostico del motor de entropia (fuentes del SO, KAT).
    \\- `cifrar`    AEAD (XChaCha20-Poly1305 / ChaCha20-Poly1305) o flujo
    \\  (XChaCha20 / ChaCha20). Genera clave y nonce si no los das.
    \\- `descifrar` verifica el tag y descifra; si el tag falla, `valido=false`.
    \\- `poly1305`  MAC de 16 B con clave de 32 B.
    \\- `punto_mul` k*P; `punto_add` A+B; `punto_sub` A-B; `punto_neg` -P;
    \\  `punto_div` P/m (con m^-1 mod N); `hexagono` el hexagono GLV {±P,±λP,±λ²P}.
    \\- `crypto_help` esta ayuda (topic: all|derivar|generar|mnemonico|firmar|verificar|vanity|puzzle|entropia|cifrar|descifrar|poly1305|aead|puntos|punto_mul|punto_add|punto_neg|punto_sub|punto_div|hexagono|tipos|aviso).
    \\
    \\Tipos de direccion: p2pkh (1...), p2sh (3...), p2wpkh (bc1q...),
    \\p2tr (bc1p...), eth (0x...). Ver `crypto_help topic=tipos`.
    \\
    \\Aritmetica de puntos secp256k1 (GLV, microsegundos): ver
    \\`crypto_help topic=puntos`. Acepta pubkeys x-only (64 hex), comprimidas
    \\(66) y sin comprimir (130).
    \\
    \\IMPORTANTE: ver `crypto_help topic=aviso`. El servidor prioriza VELOCIDAD, no
    \\resistencia a canal lateral: usar en entornos seguros. NO custodiar fondos
    \\reales todavia.
    \\
    ;

pub const HELP_DERIVAR =
    \\# derivar
    \\
    \\Dada una clave privada devuelve todo lo derivable:
    \\
    \\```json
    \\{"name":"derivar","arguments":{"clave":"0000000000000000000000000000000000000000000000000000000000000001"}}
    \\```
    \\
    \\- `clave` (obligatorio si no das un mnemónico): hex de 64 (opcional prefijo
    \\  0x), decimal, o WIF (`5...`, `K...`, `L...`).
    \\
    \\También acepta un mnemónico BIP-39 (`mnemonico` o su alias `frase`) y deriva
    \\su clave por la ruta estándar del tipo:
    \\
    \\```json
    \\{"name":"derivar","arguments":{"mnemonico":"abandon abandon ... about","tipo":"p2wpkh"}}
    \\{"name":"derivar","arguments":{"frase":"abaco ... abierto","tipo":"eth","indice":5}}
    \\```
    \\
    \\- `tipo`: elige la RUTA estándar (`p2pkh` m/44', `p2sh` m/49', `p2wpkh`
    \\  m/84', `p2tr` m/86', `eth` m/44'/60'; def. `p2pkh`). Sin efecto con `clave`.
    \\- `ruta`: ruta BIP-32 explícita (ej. `m/84'/0'/0'/0/5`); ignora `tipo` y
    \\  `cuenta`/`cambio`/`indice`.
    \\- `cuenta`/`cambio`/`indice`: componentes BIP-44 (def. 0).
    \\- `passphrase`: frase de paso BIP-39. `idioma`: `en`/`es`; si lo omites se
    \\  AUTODETECTA probando `en` y luego `es` (el detectado sale en la salida).
    \\
    \\Salida: `clave_privada`, `clave_privada_dec`, `pubkey_comprimida`,
    \\`pubkey_sin_comprimir`, `wif_comprimida`, `wif_sin_comprimir` y
    \\`direcciones` {p2pkh, p2sh, p2wpkh, p2tr, eth}. Con mnemónico añade
    \\`mnemonico`, `idioma`, `passphrase` y `ruta`.
    \\
    \\Nota: `direcciones` son las 5 del MISMO par privado derivado. Si el tipo es
    \\`eth`, su `direcciones.p2pkh` es el p2pkh de esa clave ETH, no el árbol
    \\BIP-44 de Bitcoin (para las direcciones por tipo de un mnemónico usa
    \\`mnemonico`).
    \\
    \\Ejemplo (clave=1): p2pkh = 1BgGZ9tcN4rm9KBzDn7KprQz87SZ26SAMH.
    \\
;

pub const HELP_GENERAR =
    \\# generar
    \\
    \\Genera N claves privadas aleatorias y su direccion.
    \\
    \\```json
    \\{"name":"generar","arguments":{"tipo":"eth","cantidad":5}}
    \\```
    \\
    \\- `tipo`: p2pkh | p2sh | p2wpkh | p2tr | eth (def. p2pkh).
    \\- `cantidad`: 1-1000 (def. 1).
    \\- `comprimida`: bool (def. true) -> afecta pubkey y WIF.
    \\- `semilla`: CUALQUIER texto; se hashea con SHA-256 y hace la salida
    \\  determinista y reproducible. Ej: `"mi frase secreta"`, `"🎲"`, `"42"`.
    \\- `semilla_hex`: experto; 32 bytes en hex como material crudo de semilla.
    \\
    \\Sin semilla usa entropia del sistema (ver `crypto_help topic=entropia`). La salida
    \\incluye `semilla.hash` (la semilla derivada) para poder repetirla.
    \\
    \\ATENCION: entropia reforzada pero sin auditoria externa. Ver `crypto_help topic=aviso`.
    \\
;

pub const HELP_MNEMONICO =
    \\# mnemonico
    \\
    \\Genera mnemonicos BIP-39 aleatorios y deriva sus direcciones BIP-44/49/84/86.
    \\Si le das una frase existente, la valida (palabras + checksum) y deriva SUS
    \\direcciones en lugar de generar.
    \\
    \\Genera (aleatorio o determinista):
    \\```json
    \\{"name":"mnemonico","arguments":{"palabras":12,"cantidad":2,"tipo":"todos"}}
    \\{"name":"mnemonico","arguments":{"palabras":24,"tipo":"eth","semilla":"demo"}}
    \\{"name":"mnemonico","arguments":{"palabras":12,"idioma":"es","tipo":"eth"}}
    \\```
    \\
    \\Derivar desde una frase dada:
    \\```json
    \\{"name":"mnemonico","arguments":{"mnemonico":"abandon abandon ... about","tipo":"p2wpkh","indice":5}}
    \\{"name":"mnemonico","arguments":{"mnemonico":"abaco ... abierto","idioma":"es","tipo":"eth"}}
    \\```
    \\
    \\- `palabras`: 12 | 15 | 18 | 21 | 24 (def. 12).
    \\- `idioma`: `en` (def.) o `es`. Elige el diccionario BIP-39 (el español va
    \\  en NFKD, como exige el estándar). Si DERIVAS una frase y lo omites, se
    \\  AUTODETECTA probando `en` y luego `es`; el idioma usado sale en la salida.
    \\  Si lo indicas, es estricto (una frase en otro idioma es un error).
    \\- `cantidad`: 1-20 (def. 1; se ignora si das una frase).
    \\- `passphrase`: frase de paso BIP-39 (opcional).
    \\- `tipo`: `todos` (def.) deriva los 5 tipos; o uno concreto
    \\  (`p2pkh` | `p2sh` | `p2wpkh` | `p2tr` | `eth`, con alias).
    \\- `ruta`: ruta BIP-32 explicita (ej. `m/84'/0'/0'/0/5`). Si la pones, se
    \\  ignora `cuenta`/`cambio`/`indice` y el tipo repite esa misma hoja.
    \\- `cuenta`/`cambio`/`indice`: componentes BIP-44 (def. 0).
    \\- `semilla`: CUALQUIER texto (se hashea con SHA-256) -> reproducible.
    \\  `semilla_hex`: experto; 32 bytes hex como material crudo.
    \\
    \\Rutas estandar por tipo: p2pkh `m/44'/0'/0'/0/i`, p2sh `m/49'/...`,
    \\p2wpkh `m/84'/...`, p2tr `m/86'/...`, eth `m/44'/60'/0'/0/i`.
    \\
    \\Salida: por cada mnemónico, `mnemonico`, `entropia_hex`, `seed_hex` y
    \\`direcciones[]` (tipo, ruta, direccion, clave_privada, wif, pubkey).
    \\
;

pub const HELP_FIRMAR =
    \\# firmar
    \\
    \\Firma Schnorr BIP-340 (clave x-only) de un mensaje con una clave privada.
    \\Rapido y NO constant-time (entorno seguro). Sin MuSig ni agregacion.
    \\
    \\```json
    \\{"name":"firmar","arguments":{"clave":"...","mensaje":"hola"}}
    \\{"name":"firmar","arguments":{"clave":"...","mensaje_hex":"aabb","aux":"00...00"}}
    \\```
    \\
    \\- `clave` (obligatorio): hex de 64 (opcional 0x), decimal o WIF.
    \\- `mensaje`: texto UTF-8 a firmar.
    \\- `mensaje_hex`: alternativa en hex; tiene prioridad sobre `mensaje`.
    \\  Un mensaje vacío es válido (BIP-340 permite longitud 0). El tope es
    \\  1024 bytes (para hashes usa `mensaje_hex`, que no se hashea).
    \\- `aux`: aleatoriedad auxiliar de 32 bytes en hex (el `aux_rand` de BIP-340).
    \\  Si la omites, se genera; `semilla`/`semilla_hex` la hacen reproducible.
    \\
    \\Salida: `esquema` (bip340-schnorr), `pubkey_xonly`, `firma` (64 B = r||s),
    \\`r`, `s`, `mensaje_hex`, `mensaje_len` y `aux` (la usada).
    \\
    \\Nota: BIP-340 firma los BYTES del mensaje tal cual (no los hashea). Si
    \\firmas un hash de 32 bytes, pásalo en `mensaje_hex`.
    \\
;

pub const HELP_VERIFICAR =
    \\# verificar
    \\
    \\Verifica una firma Schnorr BIP-340. Una firma inválida NO es un error:
    \\la herramienta responde `valida:false` (revisa la salida, no el status).
    \\
    \\```json
    \\{"name":"verificar","arguments":{"pubkey":"<64 hex>","firma":"<128 hex>","mensaje":"hola"}}
    \\```
    \\
    \\- `pubkey` (obligatorio): clave x-only de 32 bytes (64 hex) o comprimida
    \\  `02...`/`03...` de 33 bytes (66 hex); en la comprimida se usa solo la X.
    \\- `firma` (obligatorio): 64 bytes en hex (r||s).
    \\- `mensaje` / `mensaje_hex`: igual que en `firmar` (mismos bytes exactos,
    \\  tope 1024 bytes; vacío es válido).
    \\
    \\Salida: `esquema`, `valida` (bool), `pubkey_xonly`, `mensaje_hex`,
    \\`mensaje_len` y `firma` (normalizada).
    \\
    \\Es la inversa de `firmar`: toma su `pubkey_xonly`, `mensaje_hex` y `firma`.
    \\
;

pub const HELP_VANITY =
    \\# vanity
    \\
    \\Busca direcciones que empiecen/terminen/contengan un patron.
    \\
    \\```json
    \\{"name":"vanity","arguments":{"tipo":"p2pkh","patron":"777","cantidad":2,"segundos":20}}
    \\```
    \\
    \\- `patron` (o `patrones[]`, hasta 8): texto a buscar. Se valida contra el
    \\  alfabeto del `tipo`; si un caracter no existe en ese tipo de direccion,
    \\  la llamada falla (ej. `x` en `eth`, `0`/`O`/`I`/`l` en Base58, `1`/`b`/`i`/`o`
    \\  en Bech32).
    \\- `tipo`: `p2pkh` | `p2sh` | `p2wpkh` | `p2tr` | `eth`
    \\  (alias: `btc-p2pkh`, `btc-p2sh`, `btc-p2wpkh`|`btc-segwit`, `btc-p2tr`|`btc-taproot`,
    \\  `ethereum`, `legacy`, `taproot`). No distingue mayusculas.
    \\- `modo`: `prefijo` | `sufijo` | `contiene` (alias `empieza` | `termina`).
    \\- `sensible` (bool): si es true distingue mayusculas; por defecto NO
    \\  (`--insensitivo` para dejarlo explicito en el CLI).
    \\- `cantidad`: maximo de resultados (def. 1).
    \\- `segundos`/`max_time`: presupuesto 1-120 (def. 15).
    \\- `max_intentos`: tope de claves (0 = sin tope).
    \\- `hilos`: 0 = todos los nucleos.
    \\- `semilla`: CUALQUIER texto (se hashea); `semilla_hex`: 32 bytes hex.
    \\  Con la misma semilla y el mismo `hilos` la busqueda se repite igual.
    \\
    \\Salida: `resultados[]` (direccion, clave_privada, wif, pubkey, patron),
    \\`intentos`, `velocidad` (claves/s) y `agotado` (true si no se lleno el cupo).
    \\Si `agotado` es true, vuelve a llamar con mas `segundos`.
    \\
    \\En el CLI hay atajos que fijan modo + patron a la vez:
    \\`--empieza PAT`, `--termina PAT`, `--contiene PAT`.
    \\
;

pub const HELP_PUZZLE =
    \\# puzzle
    \\
    \\Resuelve el logaritmo discreto: dada una clave publica y un rango, halla
    \\la clave privada (Pollard's Kangaroo).
    \\
    \\```json
    \\{"name":"puzzle","arguments":{"pubkey":"02f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9","bits":20,"segundos":60}}
    \\```
    \\
    \\- `pubkey` (obligatorio): 02/03... (33 bytes) o 04... (65 bytes).
    \\- `bits`: rango [2^(bits-1), 2^bits - 1] (convencion de los puzzles).
    \\- `rango`: alternativa explicita "min:max" en hex.
    \\- `segundos`/`max_time`: presupuesto 1-120 (def. 30).
    \\- `max_iteraciones`, `hilos`, `dist_bits`, `jump_size`.
    \\- `semilla`: CUALQUIER texto (se hashea); perturba la tabla de saltos.
    \\
    \\Salida: `encontrada`, `clave_privada` (+ decimal y direcciones si se hallo),
    \\`iteraciones`, `velocidad_it_s`, `puntos_distinguidos`. Si no se hallo,
    \\sube `segundos` o acota el rango.
    \\
;

pub const HELP_PUNTOS =
    \\# puntos (aritmetica secp256k1)
    \\
    \\Herramientas de aritmetica sobre la curva secp256k1 (biblioteca GLV,
    \\respuestas en microsegundos). Aceptan pubkeys en tres formatos y el literal
    \\`generador` (= G):
    \\
    \\- x-only (64 hex): se levanta la Y; `y_impar` elige la paridad (def. par).
    \\- comprimida (66 hex): `02...`/`03...`.
    \\- sin comprimir (130 hex): `04...` (tambien 128 hex = x||y).
    \\
    \\Escalares: hex de hasta 64 digitos (opcional 0x) o decimal, en `1..N-1`.
    \\
    \\OJO con la ambiguedad hex/decimal: si el valor solo tiene digitos 0-9 se
    \\lee como DECIMAL. Para forzar hexadecimal prefija `0x` (`10` = diez;
    \\`0x10` = dieciseis). La salida incluye `escalar_hex`/`divisor_hex` para
    \\confirmar como se interpreto.
    \\
    \\- `punto_mul`  R = k*P  (k*G si omites pubkey).
    \\- `punto_add`  R = A + B.
    \\- `punto_sub`  R = A - B.
    \\- `punto_neg`  R = -P.
    \\- `punto_div`  R = (m^-1 mod N)*P  (P/m).
    \\- `hexagono`   {X, beta*X, beta^2*X} y 6 vertices GLV.
    \\
    \\Identidades garantizadas:
    \\- `(P/m)*m = P` (N es primo; m en 1..N-1). Con m=2 es la mitad; con m=3, el
    \\  punto que triplicado da P. La division NO exige que m divida al escalar de P.
    \\- `P + (-P) = infinito` (la salida lo marca con `infinito:true`).
    \\- En el hexagono: `X(lambda*P) = beta*X`, `X(lambda^2*P) = beta^2*X`,
    \\  `phi(P) = lambda*P`, y las 6 Y alternan paridad.
    \\
    \\Sigue con `crypto_help topic=<herramienta>` para el detalle y ejemplos.
    \\
;

pub const HELP_PUNTO_MUL =
    \\# punto_mul
    \\
    \\Multiplica un punto por un escalar: `R = k*P` (usa la tabla precomputada de
    \\G si P es el generador). Es el bloque basico de la aritmetica de clave publica.
    \\
    \\```json
    \\{"name":"punto_mul","arguments":{"escalar":"2"}}
    \\{"name":"punto_mul","arguments":{"pubkey":"02f9308a...","escalar":"deadbeef"}}
    \\```
    \\
    \\- `pubkey`: punto (x-only/33/65) o `generador` (def.).
    \\- `escalar`: k en hex (hasta 64 digitos) o decimal, `1..N-1`. Si solo tiene
    \\  digitos 0-9 se lee como decimal; prefija `0x` para forzar hex.
    \\- `y_impar`: solo para x-only; elige la Y impar (def. par, como BIP-340).
    \\
    \\Salida: `escalar` (+ `escalar_hex`) y `resultado` con `pubkey_comprimida`,
    \\`pubkey_sin_comprimir`, `x`/`y` (decimal), `x_hex`/`y_hex`, `paridad_y` y
    \\`on_curve` (o `infinito:true`).
    \\
    \\En el CLI: `--punto-mul --escalar 2 [--pubkey 02...]`.
    \\
;

pub const HELP_PUNTO_ADD =
    \\# punto_add
    \\
    \\Suma de puntos: `R = A + B`. Si A = -B, `resultado.infinito` es true.
    \\
    \\```json
    \\{"name":"punto_add","arguments":{"pubkey_a":"02...","pubkey_b":"03..."}}
    \\```
    \\
    \\- `pubkey_a`, `pubkey_b`: punto (x-only/33/65). `y_impar` para x-only.
    \\- Salida: `resultado` (mismo formato que `punto_mul`).
    \\
    \\En el CLI: `--punto-add` (alias `--punto-suma`) con `--pubkey-a`/`--pubkey-b`.
    \\
;

pub const HELP_PUNTO_SUB =
    \\# punto_sub
    \\
    \\Resta de puntos: `R = A - B` (= A + (-B)). Si A = B, `resultado.infinito`
    \\es true.
    \\
    \\```json
    \\{"name":"punto_sub","arguments":{"pubkey_a":"02...","pubkey_b":"02..."}}
    \\```
    \\
    \\- `pubkey_a` (minuendo) y `pubkey_b` (sustraendo).
    \\- Salida: `resultado`.
    \\
    \\En el CLI: `--punto-sub` (alias `--punto-resta`).
    \\
;

pub const HELP_PUNTO_NEG =
    \\# punto_neg
    \\
    \\Negacion de un punto: `R = -P`. Cambia la paridad de Y; la X es la misma.
    \\
    \\```json
    \\{"name":"punto_neg","arguments":{"pubkey":"02..."}}
    \\```
    \\
    \\Salida: `resultado`. En el CLI: `--punto-neg --pubkey 02...`.
    \\
;

pub const HELP_PUNTO_DIV =
    \\# punto_div
    \\
    \\Division de un punto por un escalar: `R = P/m = (m^-1 mod N)*P`.
    \\
    \\```json
    \\{"name":"punto_div","arguments":{"pubkey":"02...","divisor":2}}
    \\```
    \\
    \\- `divisor` (o `m`): `1..N-1` en hex o decimal (def. 2). Si solo tiene
    \\  digitos 0-9 se lee como decimal; prefija `0x` para forzar hex.
    \\- Como N es primo, m^-1 existe SIEMPRE: la division no exige que m divida al
    \\  escalar de P. Con `divisor:2` obtienes el punto que, doblado, da P; con
    \\  `divisor:3`, el que triplicado da P.
    \\
    \\Salida: `divisor` (+ `divisor_hex`), `verificado` (bool: comprueba que
    \\`(P/m)*m = P`) y `resultado`.
    \\
    \\En el CLI: `--punto-div --pubkey 02... --divisor 2`.
    \\
;

pub const HELP_HEXAGONO =
    \\# hexagono
    \\
    \\El hexagono del endomorfismo GLV de un punto P = k*G:
    \\
    \\- 3 abscisas: `X`, `beta*X` y `beta^2*X` (beta = raiz cubica de 1 mod P).
    \\- 6 vertices: `+P`, `-P`, `+lambda*P`, `-lambda*P`, `+lambda^2*P`,
    \\  `-lambda^2*P` (lambda = raiz cubica de 1 mod N).
    \\
    \\```json
    \\{"name":"hexagono","arguments":{"escalar":"1"}}
    \\{"name":"hexagono","arguments":{"pubkey":"02f9308a...","escalar":"deadbeef"}}
    \\{"name":"hexagono","arguments":{"pubkey":"02..."}}
    \\```
    \\
    \\- `escalar` (k): el punto base es k*G y se anaden los 6 escalares. Si solo
    \\  tiene digitos 0-9 se lee como decimal; prefija `0x` para forzar hex.
    \\- `pubkey`: el punto base; opcional si das `escalar`.
    \\- Si das AMBOS, deben coincidir (P = k*G) o es error.
    \\
    \\Salida: `vertices[]` (etiqueta, escalar si procede, `resultado`), `x[]`
    \\(las 3 abscisas en hex y decimal), `relaciones` (comprobaciones: X(lambdaP)
    \\= beta*X, X(lambda^2 P) = beta^2*X, phi(P)=lambda*P, paridades alternas) y
    \\`constantes` (beta, lambda, N).
    \\
    \\En el CLI: `--hexagono --escalar 1`.
    \\
;

pub const HELP_AEAD =
    \\# AEAD: ChaCha20-Poly1305 y XChaCha20-Poly1305
    \\
    \\Cifrado autenticado (RFC 8439). El tag Poly1305 detecta cualquier
    \\alteración del ciphertext o del AAD. ChaCha20/XChaCha20 solos NO autentican.
    \\
    \\| algoritmo | nonce | uso |
    \\|---|---|---|
    \\| `xchacha20poly1305` | 24 B | recomendado (nonce aleatorio seguro) |
    \\| `chacha20poly1305` | 12 B | estándar RFC 8439 |
    \\| `xchacha20` | 24 B | flujo sin autenticar |
    \\| `chacha20` | 12 B | flujo sin autenticar |
    \\
    \\En archivos, el cifrado ChaCha20 se reparte entre varios cores cuando el
    \\dato es grande; Poly1305 se calcula secuencialmente sobre el ciphertext.
    \\`hilos=0` elige automaticamente; `hilos=1` fuerza un solo core.
    \\
    \\Si omites `clave` (32 B) y/o `nonce`, se generan con el motor de entropía
    \\y se devuelven en la respuesta. `nonce` NUNCA debe repetirse con la misma
    \\clave en AEAD.
    \\
    \\```json
    \\{"name":"cifrar","arguments":{"algoritmo":"xchacha20poly1305","texto":"hola","aad":"cabecera"}}
    \\{"name":"descifrar","arguments":{"algoritmo":"xchacha20poly1305","clave":"...","nonce":"...","combinado_hex":"...","aad":"cabecera"}}
    \\```
;

pub const HELP_CIFRAR =
    \\# cifrar
    \\
    \\Cifra `texto` (UTF-8), `texto_hex` (binario) o un archivo con `ruta`.
    \\
    \\Modo archivo: escribe un contenedor MCPC (algoritmo + nonce + ciphertext
    \\+ tag AEAD) en `salida` (por defecto `<ruta>.enc`). La clave NO se guarda.
    \\`hilos`: 0 = auto (multicore solo si el dato es grande), 1 = un core.
    \\
    \\## Parámetros
    \\- `algoritmo`: `xchacha20poly1305` (def), `chacha20poly1305`, `xchacha20`, `chacha20`.
    \\- `clave`: 32 bytes hex (64 dígitos). Si falta, se genera.
    \\- `nonce`: 12 B (24 hex) o 24 B (48 hex) según algoritmo. Si falta, se genera.
    \\- `aad` / `aad_hex`: datos asociados (solo AEAD).
    \\- `ruta`: archivo de entrada; no lo mezcles con texto/texto_hex.
    \\- `salida`: archivo de salida; por defecto `<ruta>.enc`.
    \\- `hilos`: 0 = auto, 1 = un core, >1 = maximo de hilos.
    \\
    \\## Qué devuelve
    \\`clave_hex`, `nonce_hex`, `ciphertext_hex`, `bytes`; en AEAD también
    \\`tag` y `combinado_hex` (ciphertext ‖ tag).
    \\
    \\## Errores
    \\- Clave/nonce con longitud incorrecta.
    \\- Texto > 4096 bytes.
    \\
    \\```json
    \\{"name":"cifrar","arguments":{"algoritmo":"chacha20poly1305","texto":"mensaje"}}
    \\{"name":"cifrar","arguments":{"ruta":"C:\\\\datos\\\\informe.pdf","hilos":0}}
    \\```
;

pub const HELP_DESCIFRAR =
    \\# descifrar
    \\
    \\Verifica el tag y descifra. Acepta `combinado_hex` (ct ‖ tag) o
    \\`ciphertext_hex` + `tag` (16 B hex).
    \\
    \\## Parámetros
    \\- `algoritmo`: el mismo usado al cifrar.
    \\- `clave`: 32 bytes hex.
    \\- `ruta`: archivo cifrado MCPC; algoritmo y nonce se leen de la cabecera.
    \\- `salida`: archivo de salida; por defecto quita `.enc` o usa `<ruta>.dec`.
    \\- `hilos`: 0 = auto, 1 = un core, >1 = maximo de hilos.
    \\En modo archivo, el tag se verifica en una primera pasada y NO se escribe
    \\plaintext si es invalido.
    \\- `nonce`: 12 B o 24 B según algoritmo.
    \\- `aad` / `aad_hex`: deben coincidir exactamente con los del cifrado.
    \\
    \\## Qué devuelve
    \\`valido` (solo AEAD), `texto_hex`, `bytes` y `texto` si es UTF-8 válido.
    \\Si el tag no cuadra: `{"valido":false}` y NO se entrega plaintext.
    \\
    \\## Errores
    \\- Falta `combinado_hex` o (`ciphertext_hex` + `tag`).
    \\- Longitud de tag/clave/nonce incorrecta.
    \\
    \\```json
    \\{"name":"descifrar","arguments":{"algoritmo":"xchacha20poly1305","clave":"...","nonce":"...","combinado_hex":"...","aad":"cabecera"}}
    \\{"name":"descifrar","arguments":{"ruta":"C:\\\\datos\\\\informe.pdf.enc","clave":"..."}}
    \\```
;

pub const HELP_POLY1305 =
    \\# poly1305
    \\
    \\MAC de 16 bytes (RFC 8439) con clave de 32 bytes (`r ‖ s`).
    \\
    \\## Parámetros
    \\- `clave`: 32 bytes hex (64 dígitos); si falta se genera.
    \\- `mensaje` (UTF-8) o `mensaje_hex` (binario, prioritario).
    \\
    \\## Qué devuelve
    \\`tag` (32 hex), `bytes` y `clave_hex`.
    \\
    \\```json
    \\{"name":"poly1305","arguments":{"clave":"85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b","mensaje":"Cryptographic Forum Research Group"}}
    \\```
;

pub const HELP_TIPOS =
    \\# tipos de direccion
    \\
    \\- `p2pkh`  Bitcoin Legacy        -> empieza con "1"      (alias: btc-p2pkh, btc, legacy)
    \\- `p2sh`   Bitcoin SegWit compat -> empieza con "3"      (alias: btc-p2sh, p2sh-p2wpkh)
    \\- `p2wpkh` Bitcoin Native SegWit -> empieza con "bc1q"   (alias: btc-p2wpkh, segwit, bech32)
    \\- `p2tr`   Bitcoin Taproot       -> empieza con "bc1p"   (alias: btc-p2tr, taproot)
    \\- `eth`    Ethereum EIP-55       -> empieza con "0x"     (alias: ethereum, eip55)
    \\
    \\Los alias no distinguen mayusculas (`ETH`, `BTC-P2PKH` son validos).
    \\
    \\Alfabeto del patron por tipo (se valida antes de buscar):
    \\- p2pkh/p2sh (Base58): `1-9 A-Z a-z`; PROHIBIDOS `0 O I l`.
    \\- p2wpkh/p2tr (Bech32): `qpzry9x8gf2tvdw0s3jn54khce6mua7l`; no existen `1 b i o`.
    \\- eth (hex): `0-9 a-f`; el prefijo `0x` se anade solo (no lo escribas).
    \\
    \\Modos (`modo`): `prefijo` (empieza), `sufijo` (termina), `contiene`.
    \\
;

pub const HELP_ENTROPIA =
    \\# entropia
    \\
    \\Diagnostico del motor de entropia (sin parametros). Devuelve:
    \\
    \\- `motor`: esquema usado (ChaCha20 + SHA-256 con KDF de dominio).
    \\- `kat_sha256`: self-test de SHA-256 (vector "abc"); debe ser true.
    \\- `csprng_so`: hay alguna fuente de entropia del sistema disponible.
    \\- `fuentes`: p. ej. `os=getrandom,jitter,aslr` (que vias aportaron bytes).
    \\- `muestras/unicos/bit_min/bit_max`: prueba de humo (16 bloques frescos;
    \\  sin duplicados y sin posiciones de bit "clavadas").
    \\- `ok`: veredicto global de la prueba de humo.
    \\
    \\Sirve para saber si un VPS/sandbox expone CSPRNG del sistema. Aunque no lo
    \\haga, el motor sigue aportando entropia por jitter, ASLR y estado del proceso.
    \\
    \\```json
    \\{"name":"entropia","arguments":{}}
    \\```
    \\
;

pub const HELP_AVISO =
    \\# aviso de seguridad
    \\
    \\Este servidor prioriza VELOCIDAD por diseno, no seguridad: no hay bloques
    \\constant-time ni defensas contra ataques de canal lateral. Debe ejecutarse
    \\en un entorno confiable (el entorno se asume seguro).
    \\
    \\- La entropia esta reforzada (ChaCha20 + SHA-256, fuentes del SO, jitter y
    \\  ASLR; con forward secrecy por re-clave), pero NO ha sido auditada.
    \\- Sin `semilla` las claves son aleatorias; con `semilla` son deterministas
    \\  y reproducibles (la semilla de texto se hashea con SHA-256).
    \\- `vanity` y `puzzle` consumen todos los nucleos durante `segundos`.
    \\- `firmar`/`verificar` implementan Schnorr BIP-340 (sin MuSig); la `aux`
    \\  es el `aux_rand` estandar del BIP.
    \\- NO usar estas claves para custodiar fondos reales todavia.
    \\
;

pub const USAGE_CLI =
    \\Uso: mcp-crypto [--derivar --clave HEX | --generar | --mnemonico | --firmar | --verificar | --vanity | --puzzle | --entropia | --cifrar | --descifrar | --poly1305 | --punto-mul | --punto-add | --punto-sub | --punto-neg | --punto-div | --hexagono] [opciones]
    \\     mcp-crypto --help [tema]      Ayuda general o de un tema
    \\     mcp-crypto --version          Version
    \\     mcp-crypto --registro         Manifiesto JSON firmado
    \\
    \\Sin argumentos: servidor MCP por stdio.
    \\Con argumentos: ejecuta una vez e imprime JSON (para orquestadores).
    \\
    \\Temas: all|derivar|generar|mnemonico|firmar|verificar|vanity|puzzle|entropia|cifrar|descifrar|poly1305|aead|puntos|punto_mul|punto_add|punto_neg|punto_sub|punto_div|hexagono|tipos|aviso
    \\  mcp-crypto --help <tema>   (equivale a --help-topic <tema>; all = indice)
    \\
    \\Opciones: --tipo (p2pkh|p2sh|p2wpkh|p2tr|eth, todos, o btc-p2pkh, ethereum...) --cantidad
    \\--comprimida/--no-comprimida
    \\--patron PA --patrones a,b --modo prefijo|sufijo|contiene
    \\--empieza PA --termina PA --contiene PA   (atajos: fijan modo y patron)
    \\--sensible/--mayusculas --insensitivo/--minusculas
    \\--segundos/--max-time --max-intentos --max-iteraciones --hilos
    \\--semilla (cualquier texto; se hashea) --semilla-hex (32B hex) --pubkey
    \\--rango --bits --clave
    \\--punto-mul/--punto-add(--punto-suma)/--punto-sub(--punto-resta)/--punto-neg/
    \\--punto-div --hexagono  (puntos secp256k1)
    \\--pubkey-a PA --pubkey-b PA --escalar K --divisor M --y-impar
    \\  (escalares/divisores: solo digitos = decimal; prefija 0x para forzar hex)
    \\  (pubkeys: x-only 64 hex, comprimida 66 o sin comprimir 130; o 'generador')
    \\--frase "w1 w2 ..." (mnemonico: en --derivar deriva su clave; en --mnemonico
    \\  deriva sus direcciones) --palabras 12|15|18|21|24
    \\--passphrase PA --idioma en|es --ruta "m/84'/0'/0'/0/0" --cuenta N --cambio N --indice N
    \\--mensaje "txt" --mensaje-hex HEX --aux HEX32 (Schnorr) --firma HEX64
    \\--algoritmo xchacha20poly1305|chacha20poly1305|xchacha20|chacha20
    \\--archivo RUTA --salida RUTA --hilos N   (cifrar/descifrar archivos)
    \\--nonce HEX (12B chacha / 24B xchacha) --texto "txt" --texto-hex HEX
    \\--combinado-hex HEX (ciphertext||tag) --ciphertext-hex HEX --tag HEX16
    \\--aad "txt" --aad-hex HEX   (solo AEAD)
    \\--entropia  --help [TEMA]  --help-topic TEMA  --version  --registro
    \\
    \\CLI <-> MCP (mismos datos, distinto nombre):
    \\  --clave              -> clave
    \\  --frase              -> mnemonico / frase
    \\  --mensaje-hex        -> mensaje_hex
    \\  --semilla-hex        -> semilla_hex
    \\  --max-time           -> max_time (alias de segundos)
    \\  --mayusculas         -> sensible:true
    \\  --minusculas         -> sensible:false
    \\  --prefijo/--sufijo   -> modo:prefijo / modo:sufijo
    \\  --texto-hex          -> texto_hex
    \\  --archivo            -> ruta
    \\  --salida             -> salida
    \\  --combinado-hex      -> combinado_hex
    \\  --ciphertext-hex     -> ciphertext_hex
    \\  --aad-hex            -> aad_hex
    \\
    \\Ejemplos:
    \\  mcp-crypto --derivar --clave 0000000000000000000000000000000000000000000000000000000000000001
    \\  mcp-crypto --derivar --frase "abandon ... about" --tipo p2wpkh --indice 5
    \\  mcp-crypto --generar --tipo eth --cantidad 5
    \\  mcp-crypto --generar --semilla "mi frase secreta" --cantidad 3
    \\  mcp-crypto --mnemonico --palabras 12 --cantidad 2
    \\  mcp-crypto --mnemonico --palabras 12 --idioma es
    \\  mcp-crypto --mnemonico --frase "abandon ... about" --tipo eth --indice 5
    \\  mcp-crypto --firmar --clave 0000...0003 --mensaje "hola"
    \\  mcp-crypto --firmar --clave 0000...0003 --mensaje-hex 0000...00 --aux 0000...00
    \\  mcp-crypto --verificar --pubkey <64 hex> --firma <128 hex> --mensaje "hola"
    \\  mcp-crypto --vanity --empieza 777 --cantidad 2 --segundos 20
    \\  mcp-crypto --vanity --tipo btc-segwit --contiene abc --segundos 20
    \\  mcp-crypto --vanity --tipo ethereum --termina dead --insensitivo --segundos 20
    \\  mcp-crypto --puzzle --pubkey 02... --bits 20 --segundos 60
    \\  mcp-crypto --entropia
    \\  mcp-crypto --cifrar --texto "hola mundo"
    \\  mcp-crypto --cifrar --algoritmo chacha20poly1305 --texto "hola" --aad "meta"
    \\  mcp-crypto --cifrar --archivo informe.pdf --hilos 0
    \\  mcp-crypto --descifrar --archivo informe.pdf.enc --clave <64 hex>
    \\  mcp-crypto --descifrar --clave <64 hex> --nonce <48 hex> --combinado-hex <hex>
    \\  mcp-crypto --poly1305 --clave <64 hex> --texto "mensaje"
    \\  mcp-crypto --punto-mul --escalar 2
    \\  mcp-crypto --punto-add --pubkey-a 02... --pubkey-b 03...
    \\  mcp-crypto --punto-sub --pubkey-a 02... --pubkey-b 02...
    \\  mcp-crypto --punto-neg --pubkey 02...
    \\  mcp-crypto --punto-div --pubkey 02... --divisor 2
    \\  mcp-crypto --hexagono --escalar 1
    \\
;
