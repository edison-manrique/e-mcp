const std = @import("std");

/// ═══════════════════════════════════════════════════════════════════════════
///  source/scalar/convert.zig — Scalar conversion helpers
/// ═══════════════════════════════════════════════════════════════════════════
/// Initialize limbs from a u64 value
pub fn fromU64(val: u64) [4]u64 {
    return .{ val, 0, 0, 0 };
}
