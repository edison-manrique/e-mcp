const std = @import("std");
pub const glv_mod = @import("glv.zig");

/// ═══════════════════════════════════════════════════════════════════════════
///  source/glv/root.zig — GLV Module Public API
/// ═══════════════════════════════════════════════════════════════════════════
pub const decompose = glv_mod.decompose;
pub const mulGLV = glv_mod.mulGLV;
pub const GlvDecomposition = glv_mod.GlvDecomposition;
