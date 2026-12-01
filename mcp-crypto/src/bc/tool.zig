// Fachada del dominio cripto: versión, límites, mensajes de error y acceso
// a los módulos puros de `bc/`. Es la puerta que usan `mcp/` y `cli/`.

const errs = @import("errs.zig");
const registro = @import("../registro.zig");

// Identidad: fuente unica en `registro.zig` (de ahi salen la firma y el manifiesto).
pub const VERSION = registro.VERSION;
pub const SERVER_NAME = registro.SERVIDOR;
pub const PROTOCOL = registro.PROTOCOLO;

// Límites de entrada (evitan trabajo absurdo y respuestas gigantes).
pub const MAX_TEXTO = 200;
pub const MAX_PATRON = 40;
pub const MAX_PATRONES = 8;
pub const MAX_CANTIDAD = 1000;
pub const MAX_SEGUNDOS = 120;
pub const DEF_SEGUNDOS_VANITY = 15;
pub const DEF_SEGUNDOS_PUZZLE = 30;
pub const MAX_HILOS = 256;
pub const MAX_SEMILLA = 200;
/// Tope de texto/ciphertext por operación AEAD (respuesta hex <= ~8 KB).
pub const MAX_AEAD_BYTES = 4096;

/// Motor de entropía de la librería (fuentes del SO + jitter + ASLR).
pub const MOTOR = "ChaCha20 + SHA-256 (KDF con dominio) + fuentes del SO";

/// Librería criptográfica (secp256k1-fast). Import inyectado por build.zig.
pub const secp = @import("secp");

pub const hex = @import("hex.zig");
pub const clave = @import("clave.zig");
pub const vanity = @import("vanity.zig");
pub const puzzle = @import("puzzle.zig");
pub const entropy = @import("entropy.zig");
pub const mnemo = @import("mnemo.zig");
pub const firma = @import("firma.zig");
pub const punto = @import("punto.zig");
pub const aead = @import("aead.zig");
pub const filecrypto = @import("filecrypto.zig");

pub const Error = errs.Error;

/// Mensaje para errores propios del dominio.
pub fn msgDe(e: Error) []const u8 {
    return errs.texto(e);
}

/// Mensaje accionable para cualquier error (propio o de la librería).
pub fn msgFor(e: anyerror) []const u8 {
    return switch (e) {
        // Validación de patrones (vanity/validator.zig)
        error.InvalidBase58Char => "Patrón inválido para Base58 (p2pkh/p2sh): usa 1-9 A-Z a-z; prohibidos 0 O I l.",
        error.InvalidBech32Char => "Patrón inválido para Bech32 (p2wpkh/p2tr): usa qpzry9x8gf2tvdw0s3jn54khce6mua7l (no existen 1 b i o).",
        error.InvalidHexChar => "Patrón inválido para Ethereum: usa solo hex (0-9 a-f) y sin el prefijo 0x.",
        error.EmptyPattern => "Patrón vacío. Ej: \"777\".",
        error.PatternTooLong => "Patrón demasiado largo (máx 40).",
        error.NoRules => "Falta el patrón de búsqueda ('patron').",
        // Librería (base58/btc/eth/punto)
        error.InvalidCharacter => "Carácter inválido en la cadena (Base58/hex).",
        error.InvalidChecksum => "Checksum inválido (mnemónico BIP-39, WIF o dirección corrupta).",
        error.InvalidLength => "Longitud inválida.",
        error.InvalidPoint, error.InvalidPubkey => "Punto/clave pública inválida.",
        error.OutputBufferTooSmall, error.BufferTooSmall => "Buffer interno insuficiente.",
        error.NoSolution => "Sin solución en el presupuesto dado.",
        // Librería BIP-39/BIP-32
        error.InvalidWordCount => errs.texto(error.PalabrasInvalidas),
        error.WordNotFound, error.EmptyMnemonic, error.InvalidEntropyLength => errs.texto(error.MnemonicoInvalido),
        error.InvalidPath, error.HardenedFromPublic => errs.texto(error.RutaInvalida),
        error.InvalidSeedLength, error.InvalidKey, error.InvalidChild, error.NotPrivateKey => "Semilla o clave BIP-32 inválida.",
        // Dominio
        error.ClaveInvalida => errs.texto(error.ClaveInvalida),
        error.HexInvalido => errs.texto(error.HexInvalido),
        error.LongitudInvalida => errs.texto(error.LongitudInvalida),
        error.DecimalInvalido => errs.texto(error.DecimalInvalido),
        error.WifInvalido => errs.texto(error.WifInvalido),
        error.PubkeyInvalida => errs.texto(error.PubkeyInvalida),
        error.PuntoInvalido => errs.texto(error.PuntoInvalido),
        error.SinPatrones => errs.texto(error.SinPatrones),
        error.PatronInvalido => errs.texto(error.PatronInvalido),
        error.TipoInvalido => errs.texto(error.TipoInvalido),
        error.ModoInvalido => errs.texto(error.ModoInvalido),
        error.CantidadInvalida => errs.texto(error.CantidadInvalida),
        error.TiempoInvalido => errs.texto(error.TiempoInvalido),
        error.RangoInvalido => errs.texto(error.RangoInvalido),
        error.HilosInvalidos => errs.texto(error.HilosInvalidos),
        error.SemillaInvalida => errs.texto(error.SemillaInvalida),
        error.RespuestaDemasiadoLarga => errs.texto(error.RespuestaDemasiadoLarga),
        error.MnemonicoInvalido => errs.texto(error.MnemonicoInvalido),
        error.PalabrasInvalidas => errs.texto(error.PalabrasInvalidas),
        error.IdiomaInvalido => errs.texto(error.IdiomaInvalido),
        error.RutaInvalida => errs.texto(error.RutaInvalida),
        error.PassphraseInvalida => errs.texto(error.PassphraseInvalida),
        error.MensajeInvalido => errs.texto(error.MensajeInvalido),
        error.AuxInvalido => errs.texto(error.AuxInvalido),
        error.AlgoritmoInvalido => errs.texto(error.AlgoritmoInvalido),
        error.NonceInvalido => errs.texto(error.NonceInvalido),
        error.TagInvalido => errs.texto(error.TagInvalido),
        error.EntradaInvalida => errs.texto(error.EntradaInvalida),
        error.AadSinAead => errs.texto(error.AadSinAead),
        error.RutaArchivoInvalida => errs.texto(error.RutaArchivoInvalida),
        error.ArchivoInvalido => errs.texto(error.ArchivoInvalido),
        // Archivos (std.Io)
        error.FileNotFound => "Archivo no encontrado.",
        error.AccessDenied, error.PermissionDenied => "Acceso denegado al archivo.",
        error.IsDir => "La ruta es un directorio, no un archivo.",
        error.NotDir => "Una parte de la ruta no es un directorio.",
        error.NoSpaceLeft, error.DiskQuota => "No hay espacio suficiente en disco.",
        error.PathAlreadyExists => "El archivo de salida ya existe.",
        error.FileTooBig => "Archivo demasiado grande para este sistema.",
        error.ReadOnlyFileSystem => "El sistema de archivos es de solo lectura.",
        // Firma Schnorr (librería)
        error.InvalidSecretKey => errs.texto(error.ClaveInvalida),
        error.NonceZero => "Nonce cero al firmar (probabilidad ~2^-256). Reintenta con otra 'aux'.",
        else => "Error interno.",
    };
}
