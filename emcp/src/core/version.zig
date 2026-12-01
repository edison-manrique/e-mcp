// Version del servidor: identidad MCP y manifiesto `--registro`.
//
// Fuente unica en `registro.zig` (de ahi salen el manifiesto, `initialize`
// y el handshake de registro). Este alias existe para no romper imports.

pub const VERSION = @import("../registro.zig").VERSION;
