const std = @import("std");
pub const wnaf_mod = @import("wnaf.zig");

/// ═══════════════════════════════════════════════════════════════════════════
///  source/wnaf/root.zig — wNAF Module Public API
/// ═══════════════════════════════════════════════════════════════════════════
pub const computeWNAF = wnaf_mod.computeWNAF;
pub const WnafResult = wnaf_mod.WnafResult;
