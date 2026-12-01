// Puerta reutilizable del paquete: re-exporta el evaluador puro
// (sin IO ni JSON) y el bigint de 256 bits para usarlos como libreria.
pub const bigint = @import("bigint/bigint.zig");
pub const abig = @import("abig/int.zig");
pub const afloat = @import("abig/float.zig");
pub const field = @import("ec/field.zig");
pub const curve = @import("ec/curve.zig");
pub const registro = @import("registro.zig");
pub const ayuda = @import("ayuda.zig");

test {
    _ = @import("registro.zig");
    _ = @import("eval.zig");
    _ = @import("bigint/bigint.zig");
    _ = @import("bigint/convert.zig");
    _ = @import("abig/int.zig");
    _ = @import("abig/float.zig");
    _ = @import("ec/field.zig");
    _ = @import("ec/curve.zig");
    _ = @import("ec/field.zig");
    _ = @import("ec/curve.zig");
}
