// Escritores JSON de resultados. Solo presentación: la lógica de claves,
// vanity y kangaroo vive en `bc/`.
//
// Nota: en Zig 0.16 un `std.json.Stringify` solo puede emitir UN valor (después
// se marca como "completo" y vuelve a escribir aborta). Como aquí intercalamos
// muchos strings dentro de un objeto armado a mano, usamos `writeJsonString`.

const std = @import("std");
const Io = std.Io;
const bc = @import("../bc/tool.zig");

const clave = bc.clave;
const vanity = bc.vanity;
const puzzle = bc.puzzle;

pub const Error = Io.Writer.Error;

const HEX_LO = "0123456789abcdef";

fn writeHex(out: *Io.Writer, b: []const u8) !void {
    var buf: [140]u8 = undefined;
    const n: usize = @min(b.len, buf.len / 2);
    for (0..n) |i| {
        buf[2 * i] = HEX_LO[b[i] >> 4];
        buf[2 * i + 1] = HEX_LO[b[i] & 0x0f];
    }
    const n2: usize = n * 2;
    try out.writeAll(buf[0..n2]);
}

fn writeAddr(out: *Io.Writer, b: []const u8) !void {
    try out.writeAll(b);
}

/// Hex sin límite de tamaño (para mensajes largos).
fn writeHexAll(out: *Io.Writer, b: []const u8) !void {
    var buf: [256]u8 = undefined;
    var i: usize = 0;
    while (i < b.len) {
        const n = @min(b.len - i, buf.len / 2);
        for (0..n) |k| {
            buf[2 * k] = HEX_LO[b[i + k] >> 4];
            buf[2 * k + 1] = HEX_LO[b[i + k] & 0x0f];
        }
        try out.writeAll(buf[0 .. n * 2]);
        i += n;
    }
}

/// String JSON con comillas y escapes mínimos (los bytes UTF-8 pasan tal cual).
pub fn writeJsonString(out: *Io.Writer, s: []const u8) !void {
    try out.writeAll("\"");
    for (s) |c| {
        switch (c) {
            '"' => try out.writeAll("\\\""),
            '\\' => try out.writeAll("\\\\"),
            '\n' => try out.writeAll("\\n"),
            '\r' => try out.writeAll("\\r"),
            '\t' => try out.writeAll("\\t"),
            0x08 => try out.writeAll("\\b"),
            0x0c => try out.writeAll("\\f"),
            else => {
                if (c < 0x20) {
                    const hx = "0123456789abcdef";
                    const esc = [_]u8{ '\\', 'u', '0', '0', hx[c >> 4], hx[c & 0x0f] };
                    try out.writeAll(&esc);
                } else {
                    try out.writeAll(&[_]u8{c});
                }
            },
        }
    }
    try out.writeAll("\"");
}

/// Objeto de punto para las herramientas de aritmética (punto_*).
/// Infinito no tiene encoding: `{"infinito":true}`.
pub fn writePuntoObj(out: *Io.Writer, info: *const bc.punto.Info) !void {
    if (info.infinito) {
        try out.writeAll("{\"infinito\":true}");
        return;
    }
    try out.writeAll("{\"infinito\":false,\"pubkey_comprimida\":\"");
    try writeHex(out, info.pubComp());
    try out.writeAll("\",\"pubkey_sin_comprimir\":\"");
    try writeHex(out, info.pubUncomp());
    try out.writeAll("\",\"x\":\"");
    try out.writeAll(info.xDec());
    try out.writeAll("\",\"y\":\"");
    try out.writeAll(info.yDec());
    try out.writeAll("\",\"x_hex\":\"");
    try out.writeAll(&info.x_hex);
    try out.writeAll("\",\"y_hex\":\"");
    try out.writeAll(&info.y_hex);
    try out.writeAll("\",\"paridad_y\":\"");
    try out.writeAll(if (info.comp[0] == 0x03) "impar" else "par");
    try out.writeAll("\",\"on_curve\":");
    try out.writeAll(if (info.on_curve) "true" else "false");
    try out.writeAll("}");
}

/// Operación binaria simple (punto_add / punto_sub) o unaria (punto_neg).
pub fn writePuntoOp(out: *Io.Writer, operacion: []const u8, info: *const bc.punto.Info) !void {
    try out.writeAll("{\"operacion\":");
    try writeJsonString(out, operacion);
    try out.writeAll(",\"resultado\":");
    try writePuntoObj(out, info);
    try out.writeAll("}");
}

/// punto_mul: R = k·P.
pub fn writePuntoMul(out: *Io.Writer, info: *const bc.punto.Info, k: bc.secp.Scalar256) !void {
    var dec: [78]u8 = undefined;
    var hx: [64]u8 = undefined;
    try out.writeAll("{\"operacion\":\"punto_mul\",\"escalar\":\"");
    try out.writeAll(bc.punto.scalarDec(k, &dec));
    try out.writeAll("\",\"escalar_hex\":\"");
    try out.writeAll(bc.punto.scalarHex(k, &hx));
    try out.writeAll("\",\"resultado\":");
    try writePuntoObj(out, info);
    try out.writeAll("}");
}

/// punto_div: R = (m⁻¹ mod N)·P, con `verificado` = (R·m == P).
pub fn writePuntoDiv(out: *Io.Writer, info: *const bc.punto.Info, m: bc.secp.Scalar256, verificado: bool) !void {
    var dec: [78]u8 = undefined;
    var hx: [64]u8 = undefined;
    try out.writeAll("{\"operacion\":\"punto_div\",\"divisor\":\"");
    try out.writeAll(bc.punto.scalarDec(m, &dec));
    try out.writeAll("\",\"divisor_hex\":\"");
    try out.writeAll(bc.punto.scalarHex(m, &hx));
    try out.writeAll("\",\"verificado\":");
    try out.writeAll(if (verificado) "true" else "false");
    try out.writeAll(",\"resultado\":");
    try writePuntoObj(out, info);
    try out.writeAll("}");
}

/// hexagono: 3 X {X, βX, β²X}, 6 vértices y las relaciones del GLV.
pub fn writeHexagono(out: *Io.Writer, h: *const bc.punto.Hexagono) !void {
    try out.writeAll("{\"tipo\":\"hexagono\",\"vertices\":[");
    for (0..6) |i| {
        if (i > 0) try out.writeAll(",");
        const v = &h.vertices[i];
        try out.writeAll("{\"etiqueta\":");
        try writeJsonString(out, v.etiqueta);
        if (v.tiene_escalar) {
            try out.writeAll(",\"escalar\":\"");
            try out.writeAll(v.escalar_dec[0..v.escalar_dec_len]);
            try out.writeAll("\",\"escalar_hex\":\"");
            try out.writeAll(&v.escalar_hex);
            try out.writeAll("\"");
        }
        try out.writeAll(",\"resultado\":");
        try writePuntoObj(out, &v.info);
        try out.writeAll("}");
    }
    try out.writeAll("],\"x\":[");
    for (0..3) |i| {
        if (i > 0) try out.writeAll(",");
        const e = &h.x[i];
        try out.writeAll("{\"etiqueta\":");
        try writeJsonString(out, e.etiqueta);
        try out.writeAll(",\"hex\":\"");
        try out.writeAll(&e.hex);
        try out.writeAll("\",\"dec\":\"");
        try out.writeAll(e.dec[0..e.dec_len]);
        try out.writeAll("\"}");
    }
    try out.writeAll("],\"relaciones\":{\"x_lambdaP_igual_betaX\":");
    try out.writeAll(if (h.x_lambdaP_igual_betaX) "true" else "false");
    try out.writeAll(",\"x_lambda2P_igual_beta2X\":");
    try out.writeAll(if (h.x_lambda2P_igual_beta2X) "true" else "false");
    try out.writeAll(",\"phi_igual_lambda\":");
    try out.writeAll(if (h.phi_igual_lambda) "true" else "false");
    try out.writeAll(",\"paridades_opuestas\":");
    try out.writeAll(if (h.paridades_opuestas) "true" else "false");

    try out.writeAll("},\"constantes\":{\"beta_hex\":\"");
    var hb: [64]u8 = undefined;
    var db: [78]u8 = undefined;
    try out.writeAll(bc.punto.bigHex(bc.punto.BETA, &hb));
    try out.writeAll("\",\"beta\":\"");
    try out.writeAll(bc.punto.bigDec(bc.punto.BETA, &db));
    try out.writeAll("\",\"lambda_hex\":\"");
    try out.writeAll(bc.punto.scalarHex(bc.punto.LAMBDA, &hb));
    try out.writeAll("\",\"lambda\":\"");
    try out.writeAll(bc.punto.scalarDec(bc.punto.LAMBDA, &db));
    try out.writeAll("\",\"n_hex\":\"");
    try out.writeAll(bc.punto.scalarHex(bc.secp.Scalar256.N, &hb));
    try out.writeAll("\",\"n\":\"");
    try out.writeAll(bc.punto.scalarDec(bc.secp.Scalar256.N, &db));
    try out.writeAll("\"}}");
}

/// Resultado de `cifrar`: siempre incluye el ciphertext; en AEAD añade el tag
/// suelto y el formato combinado (ct ‖ tag).
pub fn writeCifrar(
    out: *Io.Writer,
    algoritmo: []const u8,
    key: *const [32]u8,
    nonce: []const u8,
    aad: []const u8,
    ciphertext: []const u8,
    tag: ?*const [16]u8,
    clave_generada: bool,
    nonce_generado: bool,
) !void {
    try out.writeAll("{\"algoritmo\":");
    try writeJsonString(out, algoritmo);
    try out.writeAll(",\"clave_hex\":\"");
    try writeHexAll(out, key);
    try out.writeAll("\",\"nonce_hex\":\"");
    try writeHexAll(out, nonce);
    try out.writeAll("\",\"bytes\":");
    try out.print("{d}", .{ciphertext.len});
    try out.writeAll(",\"ciphertext_hex\":\"");
    try writeHexAll(out, ciphertext);
    try out.writeAll("\"");
    if (tag) |t| {
        try out.writeAll(",\"tag\":\"");
        try writeHexAll(out, t);
        try out.writeAll("\",\"combinado_hex\":\"");
        try writeHexAll(out, ciphertext);
        try writeHexAll(out, t);
        try out.writeAll("\"");
    }
    try out.writeAll(",\"aad_hex\":\"");
    try writeHexAll(out, aad);
    try out.writeAll("\",\"clave_generada\":");
    try out.writeAll(if (clave_generada) "true" else "false");
    try out.writeAll(",\"nonce_generado\":");
    try out.writeAll(if (nonce_generado) "true" else "false");
    try out.writeAll("}");
}

/// Resultado de `cifrar` en modo archivo. No incluye el ciphertext: solo la
/// ruta de salida y los metadatos necesarios para descifrar.
pub fn writeCifrarArchivo(out: *Io.Writer, r: *const bc.filecrypto.ResultadoCifrado, clave_generada: bool, nonce_generado: bool) !void {
    try out.writeAll("{\"modo\":\"archivo\",\"algoritmo\":");
    try writeJsonString(out, r.algoritmo);
    try out.writeAll(",\"ruta\":");
    try writeJsonString(out, r.ruta);
    try out.writeAll(",\"salida\":");
    try writeJsonString(out, r.salida);
    try out.writeAll(",\"clave_hex\":\"");
    try writeHexAll(out, &r.clave);
    try out.writeAll("\",\"nonce_hex\":\"");
    try writeHexAll(out, r.nonce[0..r.nonce_len]);
    try out.writeAll("\",\"bytes\":");
    try out.print("{d}", .{r.bytes});
    try out.writeAll(",\"bytes_archivo\":");
    try out.print("{d}", .{r.bytes_archivo});
    try out.writeAll(",\"hilos\":");
    try out.print("{d}", .{r.hilos});
    try out.writeAll(",\"paralelo\":");
    try out.writeAll(if (r.paralelo) "true" else "false");
    if (r.tag) |t| {
        try out.writeAll(",\"tag\":\"");
        try writeHexAll(out, &t);
        try out.writeAll("\"");
    }
    try out.writeAll(",\"clave_generada\":");
    try out.writeAll(if (clave_generada) "true" else "false");
    try out.writeAll(",\"nonce_generado\":");
    try out.writeAll(if (nonce_generado) "true" else "false");
    try out.writeAll("}");
}

/// Resultado de `descifrar` en modo archivo.
pub fn writeDescifrarArchivo(out: *Io.Writer, r: *const bc.filecrypto.ResultadoDescifrado) !void {
    try out.writeAll("{\"modo\":\"archivo\",\"algoritmo\":");
    try writeJsonString(out, r.algoritmo);
    try out.writeAll(",\"ruta\":");
    try writeJsonString(out, r.ruta);
    if (r.salida) |s| {
        try out.writeAll(",\"salida\":");
        try writeJsonString(out, s);
    }
    if (r.valido) |v| {
        try out.writeAll(",\"valido\":");
        try out.writeAll(if (v) "true" else "false");
        if (!v) try out.writeAll(",\"error\":\"tag invalido\"");
    }
    try out.writeAll(",\"nonce_hex\":\"");
    try writeHexAll(out, r.nonce[0..r.nonce_len]);
    try out.writeAll("\",\"bytes\":");
    try out.print("{d}", .{r.bytes});
    try out.writeAll(",\"bytes_archivo\":");
    try out.print("{d}", .{r.bytes_archivo});
    try out.writeAll(",\"hilos\":");
    try out.print("{d}", .{r.hilos});
    try out.writeAll(",\"paralelo\":");
    try out.writeAll(if (r.paralelo) "true" else "false");
    try out.writeAll("}");
}

/// Resultado de `descifrar`. Si `valido == false` no se escribe plaintext.
pub fn writeDescifrar(out: *Io.Writer, algoritmo: []const u8, valido: ?bool, plaintext: []const u8) !void {
    try out.writeAll("{\"algoritmo\":");
    try writeJsonString(out, algoritmo);
    if (valido) |v| {
        try out.writeAll(",\"valido\":");
        try out.writeAll(if (v) "true" else "false");
        if (!v) return out.writeAll("}");
    }
    try out.writeAll(",\"bytes\":");
    try out.print("{d}", .{plaintext.len});
    try out.writeAll(",\"texto_hex\":\"");
    try writeHexAll(out, plaintext);
    try out.writeAll("\"");
    if (std.unicode.utf8ValidateSlice(plaintext)) {
        try out.writeAll(",\"texto\":");
        try writeJsonString(out, plaintext);
    }
    try out.writeAll("}");
}

/// Resultado de `poly1305`.
pub fn writePoly1305(out: *Io.Writer, key: *const [32]u8, bytes: usize, tag: *const [16]u8, clave_generada: bool) !void {
    try out.writeAll("{\"algoritmo\":\"poly1305\",\"clave_hex\":\"");
    try writeHexAll(out, key);
    try out.writeAll("\",\"bytes\":");
    try out.print("{d}", .{bytes});
    try out.writeAll(",\"tag\":\"");
    try writeHexAll(out, tag);
    try out.writeAll("\",\"clave_generada\":");
    try out.writeAll(if (clave_generada) "true" else "false");
    try out.writeAll("}");
}

/// Bloque "semilla": de dónde salió el material de clave y, en modo
/// automático, qué fuentes de entropía aportaron bytes.
pub fn writeSemilla(out: *Io.Writer, info: bc.entropy.Info) !void {
    try out.writeAll(",\"semilla\":{\"origen\":");
    try writeJsonString(out, info.origen);
    if (info.hash) |h| {
        try out.writeAll(",\"hash\":");
        try writeJsonString(out, h);
    } else if (std.mem.eql(u8, info.origen, "auto")) {
        try out.writeAll(",\"os\":");
        try out.writeAll(if (info.os) "true" else "false");
        try out.writeAll(",\"io_seguro\":");
        try out.writeAll(if (info.io_seguro) "true" else "false");
        try out.writeAll(",\"kat_sha256\":");
        try out.writeAll(if (info.kat) "true" else "false");
        try out.writeAll(",\"fuentes\":");
        try writeJsonString(out, info.fuentes);
    }
    try out.writeAll("}");
}

// ---------- entropia ----------

/// Diagnóstico del motor de entropía (lo comparten `entropia` MCP y `--entropia`).
pub fn writeEntropia(out: *Io.Writer, s: bc.entropy.Salud, fuentes: []const u8) Error!void {
    try out.writeAll("{\"motor\":");
    try writeJsonString(out, bc.MOTOR);
    try out.writeAll(",\"muestras\":");
    try out.print("{d}", .{bc.entropy.Muestras});
    try out.writeAll(",\"unicos\":");
    try out.print("{d}", .{s.unicos});
    try out.writeAll(",\"bit_min\":");
    try out.print("{d}", .{s.bit_min});
    try out.writeAll(",\"bit_max\":");
    try out.print("{d}", .{s.bit_max});
    try out.writeAll(",\"unos_total\":");
    try out.print("{d}", .{s.unos_total});
    try out.writeAll(",\"kat_sha256\":");
    try out.writeAll(if (s.kat) "true" else "false");
    try out.writeAll(",\"csprng_so\":");
    try out.writeAll(if (s.os) "true" else "false");
    try out.writeAll(",\"io_seguro\":");
    try out.writeAll(if (s.io_seguro) "true" else "false");
    try out.writeAll(",\"fuentes\":");
    try writeJsonString(out, fuentes);
    try out.writeAll(",\"ok\":");
    try out.writeAll(if (s.ok()) "true" else "false");
    try out.writeAll("}");
}

// ---------- derivar ----------

/// Origen de una clave cuando `derivar` parte de un mnemónico BIP-39.
pub const OrigenMnem = struct {
    frase: []const u8,
    idioma: bc.mnemo.Idioma,
    passphrase: bool,
    ruta: []const u8,
};

pub fn writeDerivar(out: *Io.Writer, c: *const clave.Clave, origen: ?OrigenMnem) Error!void {
    try out.writeAll("{\"clave_privada\":\"");
    try writeHex(out, &c.priv);
    try out.writeAll("\",\"clave_privada_dec\":\"");
    var dec: [78]u8 = undefined;
    try out.writeAll(bc.hex.bytesToDecInto(&c.priv, &dec));
    try out.writeAll("\",\"pubkey_comprimida\":\"");
    try writeHex(out, &c.pub_comprimida);
    try out.writeAll("\",\"pubkey_sin_comprimir\":\"");
    try writeHex(out, &c.pub_sin_comprimir);
    try out.writeAll("\",\"wif_comprimida\":\"");
    try writeAddr(out, c.wif_comp[0..c.wif_comp_len]);
    try out.writeAll("\",\"wif_sin_comprimir\":\"");
    try writeAddr(out, c.wif_uncomp[0..c.wif_uncomp_len]);
    try out.writeAll("\",\"direcciones\":{");
    try out.writeAll("\"p2pkh\":\"");
    try writeAddr(out, c.dir.p2pkh[0..c.dir.p2pkh_len]);
    try out.writeAll("\",\"p2sh\":\"");
    try writeAddr(out, c.dir.p2sh[0..c.dir.p2sh_len]);
    try out.writeAll("\",\"p2wpkh\":\"");
    try writeAddr(out, c.dir.p2wpkh[0..c.dir.p2wpkh_len]);
    try out.writeAll("\",\"p2tr\":\"");
    try writeAddr(out, c.dir.p2tr[0..c.dir.p2tr_len]);
    try out.writeAll("\",\"eth\":\"");
    try writeAddr(out, c.dir.eth[0..c.dir.eth_len]);
    try out.writeAll("\"}");
    if (origen) |o| {
        try out.writeAll(",\"mnemonico\":");
        try writeJsonString(out, o.frase);
        try out.writeAll(",\"idioma\":");
        try writeJsonString(out, @tagName(o.idioma));
        try out.writeAll(",\"passphrase\":");
        try out.writeAll(if (o.passphrase) "true" else "false");
        try out.writeAll(",\"ruta\":");
        try writeJsonString(out, o.ruta);
    }
    try out.writeAll("}");
}

// ---------- generar ----------

pub fn writeGenerar(out: *Io.Writer, items: []const clave.Ligera, tipo: []const u8, comprimida: bool, info: bc.entropy.Info) Error!void {
    try out.writeAll("{\"tipo\":");
    try writeJsonString(out, tipo);
    try out.writeAll(",\"comprimida\":");
    try out.writeAll(if (comprimida) "true" else "false");
    try out.writeAll(",\"cantidad\":");
    try out.print("{d}", .{items.len});
    try writeSemilla(out, info);
    try out.writeAll(",\"claves\":[");
    for (items, 0..) |*it, i| {
        if (i != 0) try out.writeAll(",");
        try out.writeAll("{\"clave_privada\":\"");
        try writeHex(out, &it.priv);
        try out.writeAll("\",\"wif\":\"");
        try writeAddr(out, it.wif[0..it.wif_len]);
        try out.writeAll("\",\"pubkey\":\"");
        try writeHex(out, it.pubkey[0..it.pub_len]);
        try out.writeAll("\",\"direccion\":\"");
        try writeAddr(out, it.dir[0..it.dir_len]);
        try out.writeAll("\"}");
    }
    try out.writeAll("]}");
}

// ---------- vanity ----------

pub fn writeVanity(
    out: *Io.Writer,
    tipo: []const u8,
    patron_txt: []const u8,
    modo_txt: []const u8,
    cantidad: u32,
    res: vanity.Res,
    hs: []const vanity.Hallazgo,
    patrones: []const []const u8,
    info: bc.entropy.Info,
) Error!void {
    try out.writeAll("{\"tipo\":");
    try writeJsonString(out, tipo);
    try out.writeAll(",\"patron\":");
    try writeJsonString(out, patron_txt);
    try out.writeAll(",\"modo\":");
    try writeJsonString(out, modo_txt);
    try out.writeAll(",\"cantidad\":");
    try out.print("{d}", .{cantidad});
    try out.writeAll(",\"encontrados\":");
    try out.print("{d}", .{res.encontrados});
    try out.writeAll(",\"intentos\":");
    try out.print("{d}", .{res.intentos});
    try out.writeAll(",\"segundos\":");
    try out.print("{d:.2}", .{@as(f64, @floatFromInt(res.ms)) / 1000.0});
    try out.writeAll(",\"velocidad\":");
    const segs = @max(0.001, @as(f64, @floatFromInt(res.ms)) / 1000.0);
    try out.print("{d}", .{@as(u64, @intFromFloat(@as(f64, @floatFromInt(res.intentos)) / segs))});
    try out.writeAll(",\"agotado\":");
    try out.writeAll(if (res.agotado) "true" else "false");
    try writeSemilla(out, info);
    try out.writeAll(",\"resultados\":[");
    for (hs, 0..) |*h, i| {
        if (i != 0) try out.writeAll(",");
        try out.writeAll("{\"direccion\":\"");
        try writeAddr(out, h.dir[0..h.dir_len]);
        try out.writeAll("\",\"clave_privada\":\"");
        try writeHex(out, &h.priv);
        try out.writeAll("\",\"wif\":\"");
        try writeAddr(out, h.wif[0..h.wif_len]);
        try out.writeAll("\",\"pubkey\":\"");
        try writeHex(out, &h.pub_comprimida);
        try out.writeAll("\",\"patron\":");
        if (h.patron_idx < patrones.len) {
            try writeJsonString(out, patrones[h.patron_idx]);
        } else {
            try writeJsonString(out, "");
        }
        try out.writeAll("}");
    }
    try out.writeAll("]}");
}

// ---------- puzzle ----------

pub fn writePuzzle(
    out: *Io.Writer,
    rango_txt: []const u8,
    bits: ?u32,
    res: puzzle.Res,
    c: ?*const clave.Clave,
    info: bc.entropy.Info,
) Error!void {
    try out.writeAll("{\"rango\":");
    try writeJsonString(out, rango_txt);
    if (bits) |b| {
        try out.writeAll(",\"bits\":");
        try out.print("{d}", .{b});
    }
    try out.writeAll(",\"encontrada\":");
    try out.writeAll(if (res.encontrada) "true" else "false");
    try out.writeAll(",\"iteraciones\":");
    try out.print("{d}", .{res.iteraciones});
    try out.writeAll(",\"puntos_distinguidos\":");
    try out.print("{d}", .{res.puntos});
    try out.writeAll(",\"segundos\":");
    try out.print("{d:.2}", .{@as(f64, @floatFromInt(res.ms)) / 1000.0});
    try out.writeAll(",\"velocidad_it_s\":");
    const segs = @max(0.001, @as(f64, @floatFromInt(res.ms)) / 1000.0);
    try out.print("{d}", .{@as(u64, @intFromFloat(@as(f64, @floatFromInt(res.iteraciones)) / segs))});
    try writeSemilla(out, info);
    if (res.encontrada) {
        try out.writeAll(",\"clave_privada\":\"");
        try writeHex(out, &res.clave);
        try out.writeAll("\",\"clave_privada_dec\":\"");
        var dec: [78]u8 = undefined;
        try out.writeAll(bc.hex.bytesToDecInto(&res.clave, &dec));
        try out.writeAll("\"");
        if (c) |cc| {
            try out.writeAll(",\"direcciones\":{");
            try out.writeAll("\"p2pkh\":\"");
            try writeAddr(out, cc.dir.p2pkh[0..cc.dir.p2pkh_len]);
            try out.writeAll("\",\"p2wpkh\":\"");
            try writeAddr(out, cc.dir.p2wpkh[0..cc.dir.p2wpkh_len]);
            try out.writeAll("\",\"p2tr\":\"");
            try writeAddr(out, cc.dir.p2tr[0..cc.dir.p2tr_len]);
            try out.writeAll("\",\"eth\":\"");
            try writeAddr(out, cc.dir.eth[0..cc.dir.eth_len]);
            try out.writeAll("\"}");
        }
    } else {
        try out.writeAll(",\"nota\":\"No hallada dentro del presupuesto. Sube 'segundos' o 'max_iteraciones', o acota el rango.\"");
    }
    try out.writeAll("}");
}

// ---------- mnemonico ----------

/// Una direcci�n derivada de un mnem�nico.
fn writeDerivada(out: *Io.Writer, d: *const bc.mnemo.Derivada) !void {
    try out.writeAll("{\"tipo\":");
    try writeJsonString(out, clave.tipoNombre(d.tipo));
    try out.writeAll(",\"ruta\":");
    try writeJsonString(out, d.ruta[0..d.ruta_len]);
    try out.writeAll(",\"direccion\":\"");
    try writeAddr(out, d.l.dir[0..d.l.dir_len]);
    try out.writeAll("\",\"clave_privada\":\"");
    try writeHex(out, &d.l.priv);
    try out.writeAll("\",\"wif\":\"");
    try writeAddr(out, d.l.wif[0..d.l.wif_len]);
    try out.writeAll("\",\"pubkey\":\"");
    try writeHex(out, d.l.pubkey[0..d.l.pub_len]);
    try out.writeAll("\"}");
}

fn writeDirecciones(out: *Io.Writer, dirs: []const bc.mnemo.Derivada) !void {
    try out.writeAll("[");
    for (dirs, 0..) |*d, i| {
        if (i != 0) try out.writeAll(",");
        try writeDerivada(out, d);
    }
    try out.writeAll("]");
}

/// Un mnem�nico ya resuelto (frase + entrop�a + seed + direcciones).
pub const ItemMnem = struct {
    frase: []const u8,
    entropia: ?[]const u8 = null,
    seed: *const [64]u8,
    dirs: []const bc.mnemo.Derivada,
};

fn writeItem(out: *Io.Writer, it: *const ItemMnem) !void {
    try out.writeAll("{\"mnemonico\":");
    try writeJsonString(out, it.frase);
    if (it.entropia) |e| {
        try out.writeAll(",\"entropia_hex\":\"");
        try writeHex(out, e);
        try out.writeAll("\"");
    }
    try out.writeAll(",\"seed_hex\":\"");
    try writeHex(out, it.seed);
    try out.writeAll("\",\"direcciones\":");
    try writeDirecciones(out, it.dirs);
    try out.writeAll("}");
}

/// Salida de la herramienta `mnemonico`.
/// `info` null = derivaci�n desde una frase dada (no hay bloque `semilla`).
pub fn writeMnemonico(
    out: *Io.Writer,
    palabras: u32,
    passphrase: bool,
    tipo_txt: []const u8,
    idioma: bc.mnemo.Idioma,
    info: ?bc.entropy.Info,
    items: []const ItemMnem,
) Error!void {
    try out.writeAll("{\"palabras\":");
    try out.print("{d}", .{palabras});
    try out.writeAll(",\"cantidad\":");
    try out.print("{d}", .{items.len});
    try out.writeAll(",\"tipo\":");
    try writeJsonString(out, tipo_txt);
    try out.writeAll(",\"idioma\":");
    try writeJsonString(out, @tagName(idioma));
    try out.writeAll(",\"passphrase\":");
    try out.writeAll(if (passphrase) "true" else "false");
    if (info) |i| try writeSemilla(out, i);
    try out.writeAll(",\"mnemonicos\":[");
    for (items, 0..) |*it, i| {
        if (i != 0) try out.writeAll(",");
        try writeItem(out, it);
    }
    try out.writeAll("]}");
}

// ---------- firmar / verificar (Schnorr BIP-340) ----------

/// Salida de `firmar`: clave, mensaje, aux usada y firma (r ‖ s).
pub fn writeFirmar(
    out: *Io.Writer,
    res: bc.firma.Resultado,
    aux: *const [32]u8,
    msg: []const u8,
    info: ?bc.entropy.Info,
) Error!void {
    try out.writeAll("{\"esquema\":");
    try writeJsonString(out, bc.firma.ESQUEMA);
    try out.writeAll(",\"pubkey_xonly\":\"");
    try writeHex(out, &res.pubkey_xonly);
    try out.writeAll("\",\"mensaje_hex\":\"");
    try writeHexAll(out, msg);
    try out.writeAll("\",\"mensaje_len\":");
    try out.print("{d}", .{msg.len});
    try out.writeAll(",\"aux\":\"");
    try writeHex(out, aux);
    try out.writeAll("\"");
    if (info) |i| try writeSemilla(out, i);
    try out.writeAll(",\"firma\":\"");
    try writeHex(out, &res.firma);
    try out.writeAll("\",\"r\":\"");
    try writeHex(out, res.firma[0..32]);
    try out.writeAll("\",\"s\":\"");
    try writeHex(out, res.firma[32..64]);
    try out.writeAll("\"}");
}

/// Salida de `verificar`: `valida` + los datos normalizados.
pub fn writeVerificar(
    out: *Io.Writer,
    valida: bool,
    pubkey: *const [32]u8,
    msg: []const u8,
    firma: *const [64]u8,
) Error!void {
    try out.writeAll("{\"esquema\":");
    try writeJsonString(out, bc.firma.ESQUEMA);
    try out.writeAll(",\"valida\":");
    try out.writeAll(if (valida) "true" else "false");
    try out.writeAll(",\"pubkey_xonly\":\"");
    try writeHex(out, pubkey);
    try out.writeAll("\",\"mensaje_hex\":\"");
    try writeHexAll(out, msg);
    try out.writeAll("\",\"mensaje_len\":");
    try out.print("{d}", .{msg.len});
    try out.writeAll(",\"firma\":\"");
    try writeHex(out, firma);
    try out.writeAll("\"}");
}
