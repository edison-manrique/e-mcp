// Puerta reutilizable del paquete: re-exporta los módulos y registra los tests
// de todos ellos para `zig build test` (main.zig no se importa aquí).

pub const bc = @import("bc/tool.zig");
pub const hex = @import("bc/hex.zig");
pub const clave = @import("bc/clave.zig");
pub const vanity = @import("bc/vanity.zig");
pub const puzzle = @import("bc/puzzle.zig");
pub const entropy = @import("bc/entropy.zig");
pub const mnemo = @import("bc/mnemo.zig");
pub const firma = @import("bc/firma.zig");
pub const punto = @import("bc/punto.zig");
pub const aead = @import("bc/aead.zig");
pub const filecrypto = @import("bc/filecrypto.zig");

pub const proto = @import("core/proto.zig");
pub const jsonw = @import("core/jsonw.zig");

pub const registro = @import("registro.zig");
pub const tools = @import("mcp/tools.zig");
pub const handlers = @import("mcp/handlers.zig");

pub const ayuda = @import("ayuda.zig");
pub const cli = @import("cli/cli.zig");

test {
    _ = @import("registro.zig");
    _ = @import("bc/hex.zig");
    _ = @import("bc/clave.zig");
    _ = @import("bc/vanity.zig");
    _ = @import("bc/puzzle.zig");
    _ = @import("bc/entropy.zig");
    _ = @import("bc/mnemo.zig");
    _ = @import("bc/firma.zig");
    _ = @import("bc/punto.zig");
    _ = @import("bc/aead.zig");
    _ = @import("bc/filecrypto.zig");
    // Trae los tests del motor de entropía y del ChaCha20 de la librería.
    const lib = @import("secp");
    _ = lib.rng.chacha20;
    _ = lib.rng.entropy;
}
