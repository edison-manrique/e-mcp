const std = @import("std");
const cfg = @import("config.zig");
const worker = @import("worker.zig");
pub const validator = @import("validator.zig");

pub const AddressType = cfg.AddressType;
pub const MatchMode = cfg.MatchMode;
pub const CaseSensitivity = cfg.CaseSensitivity;
pub const Rule = cfg.Rule;
pub const VanityResult = cfg.VanityResult;
pub const VanityConfig = cfg.VanityConfig;
pub const SharedState = worker.SharedState;
pub const MAX_RESULTS = worker.MAX_RESULTS;

// ═══════════════════════════════════════════════════════════════════════════
//  source/vanity/root.zig — Vanity Address Generator Public API
// ═══════════════════════════════════════════════════════════════════════════

/// Launch a multi-threaded vanity address search.
/// Returns number of results found (stored in shared.results[0..N]).
/// Caller provides the SharedState so they can react to results in real time.
pub fn search(
    vanity_config: VanityConfig,
    shared: *SharedState,
) !u32 {
    if (vanity_config.rules.len == 0) return error.NoRules;

    // Validate all search patterns BEFORE starting CPU work
    try validator.validateRules(vanity_config.rules, vanity_config.address_type);

    const num_threads = vanity_config.getEffectiveThreads();
    var threads: [256]std.Thread = undefined;
    const actual_threads = @min(num_threads, 256);

    for (0..actual_threads) |i| {
        const ctx = worker.WorkerCtx{
            .config = &vanity_config,
            .shared = shared,
            .thread_id = @intCast(i),
        };
        threads[i] = try std.Thread.spawn(.{}, worker.workerFn, .{ctx});
    }

    // Wait for all threads to finish
    for (0..actual_threads) |i| {
        threads[i].join();
    }

    return shared.total_found.load(.acquire);
}

/// Convenience: single-threaded search (for testing / simple use)
pub fn searchSingle(vanity_config: VanityConfig, shared: *SharedState) !u32 {
    var single_config = vanity_config;
    single_config.num_threads = 1;
    return search(single_config, shared);
}
