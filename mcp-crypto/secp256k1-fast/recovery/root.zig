// ═══════════════════════════════════════════════════════════════════════════
//  source/recovery/root.zig — BTC Recover Puzzle Solver Public API
// ═══════════════════════════════════════════════════════════════════════════

pub const solver = @import("solver.zig");

pub const RecoverConfig = solver.RecoverConfig;
pub const RecoverResult = solver.RecoverResult;
pub const solveOneMissingWord = solver.solveOneMissingWord;
