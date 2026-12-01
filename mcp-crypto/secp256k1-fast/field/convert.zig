const std = @import("std");

/// ═══════════════════════════════════════════════════════════════════════════
///  source/field/convert.zig — Field element conversion helpers
/// ═══════════════════════════════════════════════════════════════════════════
/// Initialize limbs from a u64 integer
pub fn fromU64(val: u64) [4]u64 {
    return .{ val, 0, 0, 0 };
}
