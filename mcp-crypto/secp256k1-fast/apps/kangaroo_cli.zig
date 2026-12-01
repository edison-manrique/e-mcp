const std = @import("std");
const secp = @import("secp256k1");
const builtin = @import("builtin");

const BigInt256 = secp.BigInt256;
const Point = secp.Point;
const kangaroo = secp.kangaroo;
const KangarooConfig = kangaroo.KangarooConfig;
const KangarooResult = kangaroo.KangarooResult;

// ═══════════════════════════════════════════════════════════════════════════
//  apps/kangaroo_cli.zig — Pollard's Kangaroo CLI (Interactive + Args)
// ═══════════════════════════════════════════════════════════════════════════

var g_start_ns: u64 = 0;
var g_output_file: []const u8 = "kangaroo_results.txt";
var g_io: std.Io = undefined;
var g_last_progress_ns: u64 = 0;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    g_io = io;

    var buffer: [8192]u8 = undefined;
    var stdout_impl = std.Io.File.stdout().writer(io, &buffer);
    const stdout = &stdout_impl.interface;
    defer stdout.flush() catch {};

    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const args = try init.minimal.args.toSlice(allocator);

    if (args.len <= 1) {
        try runInteractive(allocator, stdout);
    } else {
        try runCli(allocator, stdout, args);
    }
}

// ─────────────────────────────────────────────────────────────────────────
// PARSING HELPERS
// ─────────────────────────────────────────────────────────────────────────

fn hexVal(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

/// Convierte hex string (longitud variable) a BigInt256 right-aligned
fn hexToBigInt(hexstr: []const u8) !BigInt256 {
    if (hexstr.len == 0) return error.EmptyInput;
    if (hexstr.len > 64) return error.TooLong;

    var bytes: [32]u8 = undefined;
    @memset(&bytes, 0);

    var byte_idx: usize = 31;
    var i = hexstr.len;
    var high_nibble = false;

    while (i > 0) {
        i -= 1;
        const nib = hexVal(hexstr[i]) orelse return error.InvalidChar;
        if (high_nibble) {
            bytes[byte_idx] |= nib << 4;
            if (byte_idx == 0) break;
            byte_idx -= 1;
            high_nibble = false;
        } else {
            bytes[byte_idx] |= nib;
            high_nibble = true;
        }
    }

    return BigInt256.fromBytes(&bytes);
}

/// Convierte hex a bytes fijos (para pubkey de 33 bytes)
fn hexToBytes33(hexstr: []const u8) ![33]u8 {
    if (hexstr.len != 66) return error.InvalidLength;
    var out: [33]u8 = undefined;
    for (0..33) |i| {
        const hi = hexVal(hexstr[i * 2]) orelse return error.InvalidChar;
        const lo = hexVal(hexstr[i * 2 + 1]) orelse return error.InvalidChar;
        out[i] = (hi << 4) | lo;
    }
    return out;
}

/// Descomprime clave pública comprimida (33 bytes) a Point
fn decompressPubkey(bytes33: *const [33]u8) !Point {
    const prefix = bytes33[0];
    if (prefix != 0x02 and prefix != 0x03) return error.InvalidPrefix;

    var xbytes: [32]u8 = undefined;
    @memcpy(&xbytes, bytes33[1..33]);
    const x = BigInt256.fromBytes(&xbytes);

    const y = try x.liftX();
    const want_odd = (prefix == 0x03);

    const final_y = if (y.isOdd() == want_odd) y else BigInt256.P.sub(y).result;

    return Point{ .x = x, .y = final_y, .z = BigInt256.one };
}

/// Parsea rango "min:max" en hex
fn parseRange(range_str: []const u8) !struct { min: BigInt256, max: BigInt256 } {
    const colon = std.mem.indexOfScalar(u8, range_str, ':') orelse return error.MissingColon;
    const min_str = range_str[0..colon];
    const max_str = range_str[colon + 1 ..];
    return .{
        .min = try hexToBigInt(min_str),
        .max = try hexToBigInt(max_str),
    };
}

// ─────────────────────────────────────────────────────────────────────────
// CALLBACKS
// ─────────────────────────────────────────────────────────────────────────

fn onProgress(iterations: u64, dp_count: u32) void {
    // Throttle: solo imprimir si pasó >= 1 segundo desde la última vez
    const now = nowNano();
    if (now - g_last_progress_ns < 1_000_000_000) return;
    g_last_progress_ns = now;

    const elapsed = @as(f64, @floatFromInt(now - g_start_ns)) / 1_000_000_000.0;
    const speed: u64 = if (elapsed > 0.001) @intFromFloat(@as(f64, @floatFromInt(iterations)) / elapsed) else 0;

    var buffer: [256]u8 = undefined;
    var stdout_impl = std.Io.File.stdout().writer(g_io, &buffer);
    const stdout = &stdout_impl.interface;

    stdout.print("\rIterations: {d:>12} | DPs: {d:>6} | Speed: {d:>8} it/s | Time: {d:.1}s   ", .{
        iterations, dp_count, speed, elapsed,
    }) catch {};
    stdout.flush() catch {};
}

fn onSolution(result: *const KangarooResult) void {
    var buffer: [2048]u8 = undefined;
    var stdout_impl = std.Io.File.stdout().writer(g_io, &buffer);
    const stdout = &stdout_impl.interface;

    const hex = result.toHex();

    stdout.print("\n\n*** SOLUTION FOUND! ***\n", .{}) catch {};
    stdout.print("   Private Key : {s}\n", .{&hex}) catch {};
    stdout.print("   Iterations  : {d}\n", .{result.iterations}) catch {};
    stdout.print("   Speed       : {d} it/s\n", .{result.getSpeed()}) catch {};
    stdout.print("\n", .{}) catch {};
    stdout.flush() catch {};

    appendResult(result) catch {};
}

fn appendResult(result: *const KangarooResult) !void {
    const hex = result.toHex();
    const cwd = std.Io.Dir.cwd();
    const file = cwd.openFile(g_io, g_output_file, .{ .mode = .read_write }) catch |err| switch (err) {
        error.FileNotFound => try cwd.createFile(g_io, g_output_file, .{}),
        else => return err,
    };
    defer file.close(g_io);

    const offset = try file.length(g_io);

    var buf: [512]u8 = undefined;
    const line = std.fmt.bufPrint(&buf,
        \\----------------------------------------------------------------
        \\ Private Key : {s}
        \\ Iterations  : {d}
        \\ Time        : {d:.3} sec
        \\
    , .{ &hex, result.iterations, result.elapsed_seconds }) catch return error.BufferOverflow;
    try file.writePositionalAll(g_io, line, offset);
}

fn nowNano() u64 {
    if (builtin.os.tag == .windows) {
        const kernel32 = struct {
            extern "kernel32" fn QueryPerformanceCounter(lpPerformanceCount: *i64) callconv(.winapi) i32;
            extern "kernel32" fn QueryPerformanceFrequency(lpFrequency: *i64) callconv(.winapi) i32;
        };
        var count: i64 = 0;
        var freq: i64 = 0;
        _ = kernel32.QueryPerformanceCounter(&count);
        _ = kernel32.QueryPerformanceFrequency(&freq);
        if (freq == 0) return 0;
        const c: u64 = @bitCast(count);
        const f: u64 = @bitCast(freq);
        return @divTrunc(c *% 1_000_000_000, f); // ticks → nanosegundos reales
    } else if (builtin.os.tag == .linux) {
        var ts: std.os.linux.timespec = undefined;
        const rc = std.os.linux.clock_gettime(.MONOTONIC, &ts);
        if (rc == 0) {
            return @as(u64, @intCast(ts.sec)) *% 1_000_000_000 +% @as(u64, @intCast(ts.nsec));
        }
        return 0;
    } else {
        return 0;
    }
}

// ─────────────────────────────────────────────────────────────────────────
// SEARCH RUNNER (compartido por interactive y CLI)
// ─────────────────────────────────────────────────────────────────────────

fn runSearch(allocator: std.mem.Allocator, stdout: anytype, cfg: *const KangarooConfig) !void {
    try stdout.print("\n==> STARTING KANGAROO SEARCH\n", .{});
    try stdout.print("================================================================\n", .{});
    try stdout.print("   Threads : {d}\n", .{cfg.getEffectiveThreads()});
    try stdout.print("   Seed    : {s}\n", .{if (cfg.hasManualSeed()) "manual [DETERMINISTIC]" else "auto"});
    try stdout.print("   Output  : {s}\n", .{g_output_file});
    try stdout.print("================================================================\n", .{});
    try stdout.print("Searching... Press Ctrl+C to stop.\n\n", .{});
    try stdout.flush();

    g_start_ns = nowNano();

    const result = try kangaroo.solve(allocator, cfg);

    const elapsed = @as(f64, @floatFromInt(nowNano() - g_start_ns)) / 1_000_000_000.0;

    try stdout.print("\n\n================================================================\n", .{});
    if (result) |res| {
        const hex = res.toHex();
        try stdout.print("[OK] SOLUTION FOUND\n", .{});
        try stdout.print("   Private Key : {s}\n", .{&hex});
        try stdout.print("   Iterations  : {d}\n", .{res.iterations});
        try stdout.print("   Time        : {d:.3} sec\n", .{elapsed});
        try stdout.print("   Speed       : {d} it/s\n", .{res.getSpeed()});
        try stdout.print("   Saved to    : {s}\n", .{g_output_file});
    } else {
        try stdout.print("[!] NO SOLUTION within iteration limit\n", .{});
        try stdout.print("   Time        : {d:.3} sec\n", .{elapsed});
    }
    try stdout.print("================================================================\n\n", .{});
    try stdout.flush();
}

// ─────────────────────────────────────────────────────────────────────────
// INTERACTIVE MODE
// ─────────────────────────────────────────────────────────────────────────

fn runInteractive(allocator: std.mem.Allocator, stdout: anytype) !void {
    var range_min: ?BigInt256 = null;
    var range_max: ?BigInt256 = null;
    var target: ?Point = null;
    var num_threads: u32 = 0;
    var max_iterations: u64 = 0;
    var seed: ?[]const u8 = null;
    var seed_hex: ?[]const u8 = null;
    var seed_buf: [256]u8 = undefined;
    var line_buf: [512]u8 = undefined;

    try printBanner(stdout);
    try stdout.flush();

    while (true) {
        try stdout.print("\n+----------------------------------------------+\n", .{});
        try stdout.print("|      KANGAROO SOLVER - MAIN MENU             |\n", .{});
        try stdout.print("+----------------------------------------------+\n", .{});
        try stdout.print("|  [1] Set range (hex min:max)                 |\n", .{});
        try stdout.print("|  [2] Set target pubkey (compressed hex)      |\n", .{});
        try stdout.print("|  [3] Set threads (0=auto)    ({d:<14}) |\n", .{num_threads});
        try stdout.print("|  [4] Set max iterations      ({d:<14}) |\n", .{max_iterations});
        try stdout.print("|  [5] Set seed (decimal)                      |\n", .{});
        try stdout.print("|  [6] Set seed (hex)                          |\n", .{});
        try stdout.print("|  [7] Clear seed                              |\n", .{});
        try stdout.print("|  [8] Set output file                         |\n", .{});
        try stdout.print("|  [S] Start search                            |\n", .{});
        try stdout.print("|  [Q] Quit                                    |\n", .{});
        try stdout.print("+----------------------------------------------+\n", .{});

        if (range_min != null and range_max != null) {
            try stdout.print("  Range: set\n", .{});
        }
        if (target != null) {
            try stdout.print("  Target: set\n", .{});
        }
        if (seed != null or seed_hex != null) {
            try stdout.print("  [SEED] DETERMINISTIC MODE\n", .{});
        }

        try stdout.print("\n> ", .{});
        try stdout.flush();
        const choice_line = try readLine(&line_buf);

        if (choice_line.len == 0) continue;

        switch (choice_line[0]) {
            '1' => {
                try stdout.print("  Enter range (hex, e.g. 8000:ffff): ", .{});
                try stdout.flush();
                const r = try readLine(&line_buf);
                if (parseRange(r)) |range| {
                    range_min = range.min;
                    range_max = range.max;
                    try stdout.print("  [OK] Range set\n", .{});
                    try stdout.flush();
                } else |err| {
                    try stdout.print("  [ERROR] Invalid range: {}\n", .{err});
                    try stdout.flush();
                }
            },
            '2' => {
                try stdout.print("  Enter compressed pubkey (66 hex chars): ", .{});
                try stdout.flush();
                const p = try readLine(&line_buf);
                if (hexToBytes33(p)) |bytes| {
                    if (decompressPubkey(&bytes)) |pt| {
                        target = pt;
                        try stdout.print("  [OK] Target set\n", .{});
                        try stdout.flush();
                    } else |err| {
                        try stdout.print("  [ERROR] Invalid pubkey: {}\n", .{err});
                        try stdout.flush();
                    }
                } else |err| {
                    try stdout.print("  [ERROR] Invalid hex: {}\n", .{err});
                    try stdout.flush();
                }
            },
            '3' => {
                try stdout.print("  Threads (0=auto): ", .{});
                try stdout.flush();
                const t = try readLine(&line_buf);
                num_threads = std.fmt.parseInt(u32, t, 10) catch num_threads;
                try stdout.print("  [OK] Threads: {d}\n", .{num_threads});
                try stdout.flush();
            },
            '4' => {
                try stdout.print("  Max iterations (0=unlimited): ", .{});
                try stdout.flush();
                const m = try readLine(&line_buf);
                max_iterations = std.fmt.parseInt(u64, m, 10) catch max_iterations;
                try stdout.print("  [OK] Max iterations: {d}\n", .{max_iterations});
                try stdout.flush();
            },
            '5' => {
                try stdout.print("  Enter seed (decimal): ", .{});
                try stdout.flush();
                const s = try readLine(&line_buf);
                if (s.len > 0 and s.len < seed_buf.len) {
                    @memcpy(seed_buf[0..s.len], s);
                    seed = seed_buf[0..s.len];
                    seed_hex = null;
                    try stdout.print("  [OK] Seed set (decimal)\n", .{});
                    try stdout.flush();
                }
            },
            '6' => {
                try stdout.print("  Enter seed (hex): ", .{});
                try stdout.flush();
                const s = try readLine(&line_buf);
                if (s.len > 0 and s.len < seed_buf.len) {
                    @memcpy(seed_buf[0..s.len], s);
                    seed_hex = seed_buf[0..s.len];
                    seed = null;
                    try stdout.print("  [OK] Seed set (hex)\n", .{});
                    try stdout.flush();
                }
            },
            '7' => {
                seed = null;
                seed_hex = null;
                try stdout.print("  [OK] Seed cleared\n", .{});
                try stdout.flush();
            },
            '8' => {
                try stdout.print("  Output file: ", .{});
                try stdout.flush();
                const f = try readLine(&line_buf);
                if (f.len > 0) g_output_file = f;
                try stdout.print("  [OK] Output file: {s}\n", .{g_output_file});
                try stdout.flush();
            },
            'S', 's' => {
                if (range_min == null or range_max == null or target == null) {
                    try stdout.print("  [ERROR] Set range [1] and target [2] first.\n", .{});
                    try stdout.flush();
                    continue;
                }
                const cfg = KangarooConfig{
                    .range_min = range_min.?,
                    .range_max = range_max.?,
                    .target_point = target.?,
                    .num_threads = num_threads,
                    .max_iterations = max_iterations,
                    .manual_seed = seed,
                    .manual_seed_hex = seed_hex,
                    .on_progress = onProgress,
                    .on_solution = onSolution,
                };
                try runSearch(allocator, stdout, &cfg);
            },
            'Q', 'q' => {
                try stdout.print("\nGoodbye!\n", .{});
                try stdout.flush();
                return;
            },
            else => {},
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────
// CLI MODE
// ─────────────────────────────────────────────────────────────────────────

fn runCli(allocator: std.mem.Allocator, stdout: anytype, args: []const [:0]const u8) !void {
    var range_min: ?BigInt256 = null;
    var range_max: ?BigInt256 = null;
    var target: ?Point = null;
    var num_threads: u32 = 0;
    var max_iterations: u64 = 0;
    var seed: ?[]const u8 = null;
    var seed_hex: ?[]const u8 = null;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];

        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            try printUsage(stdout);
            return;
        } else if (std.mem.eql(u8, arg, "--range")) {
            i += 1;
            if (i >= args.len) return error.MissingValue;
            const range = try parseRange(args[i]);
            range_min = range.min;
            range_max = range.max;
        } else if (std.mem.eql(u8, arg, "--pubkey")) {
            i += 1;
            if (i >= args.len) return error.MissingValue;
            const bytes = try hexToBytes33(args[i]);
            target = try decompressPubkey(&bytes);
        } else if (std.mem.eql(u8, arg, "--threads")) {
            i += 1;
            num_threads = try std.fmt.parseInt(u32, args[i], 10);
        } else if (std.mem.eql(u8, arg, "--max")) {
            i += 1;
            max_iterations = try std.fmt.parseInt(u64, args[i], 10);
        } else if (std.mem.eql(u8, arg, "--seed")) {
            i += 1;
            seed = args[i];
        } else if (std.mem.eql(u8, arg, "--seed-hex")) {
            i += 1;
            seed_hex = args[i];
        } else if (std.mem.eql(u8, arg, "--out")) {
            i += 1;
            g_output_file = args[i];
        }
    }

    if (range_min == null or range_max == null) {
        try stdout.print("[ERROR] Missing --range (e.g. --range 8000:ffff)\n", .{});
        try stdout.flush();
        return error.MissingRange;
    }
    if (target == null) {
        try stdout.print("[ERROR] Missing --pubkey (compressed hex)\n", .{});
        try stdout.flush();
        return error.MissingPubkey;
    }

    const cfg = KangarooConfig{
        .range_min = range_min.?,
        .range_max = range_max.?,
        .target_point = target.?,
        .num_threads = num_threads,
        .max_iterations = max_iterations,
        .manual_seed = seed,
        .manual_seed_hex = seed_hex,
        .on_progress = onProgress,
        .on_solution = onSolution,
    };

    try runSearch(allocator, stdout, &cfg);
}

// ─────────────────────────────────────────────────────────────────────────
// HELPERS UI
// ─────────────────────────────────────────────────────────────────────────

fn readLine(buf: []u8) ![]u8 {
    var stdin_buffer: [512]u8 = undefined;
    var stdin_impl = std.Io.File.stdin().reader(g_io, &stdin_buffer);
    const stdin = &stdin_impl.interface;

    const line = stdin.takeDelimiterExclusive('\n') catch return buf[0..0];
    const trimmed = std.mem.trimEnd(u8, line, "\r");
    const copy_len = @min(trimmed.len, buf.len);
    @memcpy(buf[0..copy_len], trimmed[0..copy_len]);
    return buf[0..copy_len];
}

fn printBanner(stdout: anytype) !void {
    try stdout.print("\n=========================================================\n", .{});
    try stdout.print("   POLLARD'S KANGAROO DLOG SOLVER - Zig 0.16\n", .{});
    try stdout.print("=========================================================\n", .{});
    const cpus = std.Thread.getCpuCount() catch 0;
    try stdout.print("  System: {d} CPU cores available\n", .{cpus});
}

fn printUsage(stdout: anytype) !void {
    try stdout.print(
        \\
        \\Kangaroo DLOG Solver
        \\
        \\USAGE:
        \\  kangaroo-cli                          (interactive menu)
        \\  kangaroo-cli --range MIN:MAX --pubkey HEX [OPTIONS]
        \\
        \\OPTIONS:
        \\  --range <min:max>     Search range in hex (e.g. 8000:ffff)
        \\  --pubkey <hex>        Compressed public key (66 hex chars, 02/03 prefix)
        \\  --threads <N>         Worker threads (0 = all cores, default)
        \\  --max <N>             Max iterations (0 = unlimited)
        \\  --seed <decimal>      Manual seed (DETERMINISTIC mode)
        \\  --seed-hex <hex>      Manual seed in hex
        \\  --out <file>          Output file (default: kangaroo_results.txt)
        \\  --help                Show this help
        \\
        \\EXAMPLES:
        \\  kangaroo-cli --range 8000:ffff --pubkey 029d8c5d35231d75eb87fd2c5f05f65281ed9573dc41853288c62ee94eb2590b7a
        \\  kangaroo-cli --range 1:ffffffff --pubkey 03ab12... --seed 12345 --threads 8
        \\
    , .{});
    try stdout.flush();
}
