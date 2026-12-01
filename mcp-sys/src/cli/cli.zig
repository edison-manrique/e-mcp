const std = @import("std");
const Io = std.Io;
const ayuda = @import("../ayuda.zig");
const registro = @import("../registro.zig");
const arg = @import("../core/args.zig");
const cli_util = @import("cli_util.zig");
const cli_cmd = @import("cli_cmd.zig");

const FLAGS = [_][]const u8{
    "--help",   "--help-topic", "--version",      "--exec",       "--read",
    "--write",  "--edit",       "--list",         "--sys",        "--search",
    "--job",    "--job-id",     "--cwd",          "--timeout",    "--max",
    "--offset", "--limit",      "--content",      "--mode",       "--old",
    "--new",    "--all",        "--unique",       "--occ",        "--at",
    "--del",    "--glob",       "--no-recursive", "--case",       "--context",
    "--word",   "--regex",      "--files",        "--exclude",    "--encoding",
    "--base64", "--force",      "--dry-run",      "--subst",      "--cmd-file",
    "--lines",  "--recursive",  "--depth",        "--no-numbers", "--pattern",
    "--path",   "--dest",       "--name",         "--filter",
};

// ---------- CLI efimero (1 llamada = 1 proceso) ----------
// Sin argumentos el binario es servidor MCP persistente. Con
// argumentos ejecuta una vez, imprime a stdout y termina (codigo 0).
// Asi el orquestador lo llama por cada pedido y la memoria queda
// limpia siempre. Errores van a stderr con codigo != 0.
// (Textos en ayuda.zig.)
pub fn runCli(gpa: std.mem.Allocator, io: Io, args: []const [:0]const u8) !u8 {
    var out_buf: [1024]u8 = undefined;
    var out_w = cli_util.cliOut(io, &out_buf);
    var out: *Io.Writer = &out_w.interface;
    var err_buf: [512]u8 = undefined;
    var err_w: Io.File.Writer = .initStreaming(.stderr(), io, &err_buf);
    var err: *Io.Writer = &err_w.interface;

    const Modo = enum { exec, read, write, edit, list, sys, search, job };
    var modo: ?Modo = null;
    var help_topic: ?[]const u8 = null;

    var o: cli_cmd.Opts = .{};
    var i: usize = 0;
    // Normaliza `--flag=valor` → `--flag valor` (un solo token: inmune
    // al splitting de PowerShell, ej. `--exec="dir /s"`).
    var norm: std.ArrayList([]const u8) = .empty;
    defer norm.deinit(gpa);
    for (args) |a| {
        const s: []const u8 = a;
        var cortado = false;
        if (s.len > 3 and s[0] == '-' and s[1] == '-') {
            if (std.mem.indexOfScalar(u8, s, '=')) |eq| {
                if (eq > 2) {
                    try norm.append(gpa, s[0..eq]);
                    try norm.append(gpa, s[eq + 1 ..]);
                    cortado = true;
                }
            }
        }
        if (!cortado) try norm.append(gpa, s);
    }
    const nargs: []const []const u8 = norm.items;
    i = 0;
    while (i < nargs.len) : (i += 1) {
        const a: []const u8 = nargs[i];
        if (std.mem.eql(u8, a, "--help") or std.mem.eql(u8, a, "-h") or std.mem.eql(u8, a, "help")) {
            if (i + 1 < nargs.len and nargs[i + 1].len > 0 and nargs[i + 1][0] != '-') {
                if (ayuda.topicMd(nargs[i + 1]) != null) {
                    help_topic = nargs[i + 1];
                    i += 1;
                    continue;
                }
            }
            try out.writeAll(ayuda.USAGE_CLI ++ "\n");
            try out.flush();
            return 0;
        } else if (std.mem.eql(u8, a, "--version") or std.mem.eql(u8, a, "-V")) {
            try out.print("{s} {s}\n", .{ registro.NOMBRE, registro.VERSION });
            try out.flush();
            return 0;
        } else if (std.mem.eql(u8, a, "--help-topic")) {
            help_topic = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --help-topic (" ++ ayuda.TOPICS ++ ")\n");
        } else if (std.mem.eql(u8, a, "--exec")) {
            // --exec aporta el comando; adopta modo .job si ya hay uno
            // (--job start --exec X y --exec X --job start valen igual).
            if (modo != null and modo != .exec and modo != .job) return cli_util.cliErr(err, "Error: una sola operación por llamada\n");
            if (modo == null) modo = .exec;
            o.exec_cmd = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --exec\n");
        } else if (std.mem.eql(u8, a, "--read")) {
            if (modo != null) return cli_util.cliErr(err, "Error: una sola operación por llamada\n");
            modo = .read;
            o.read_path = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --read\n");
        } else if (std.mem.eql(u8, a, "--write")) {
            if (modo != null) return cli_util.cliErr(err, "Error: una sola operación por llamada\n");
            modo = .write;
            o.write_path = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --write\n");
        } else if (std.mem.eql(u8, a, "--edit")) {
            if (modo != null) return cli_util.cliErr(err, "Error: una sola operación por llamada\n");
            modo = .edit;
            o.edit_path = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --edit\n");
        } else if (std.mem.eql(u8, a, "--list")) {
            if (modo != null) return cli_util.cliErr(err, "Error: una sola operación por llamada\n");
            modo = .list;
            if (i + 1 < nargs.len and !std.mem.startsWith(u8, nargs[i + 1], "--")) {
                i += 1;
                o.list_path = nargs[i];
            }
        } else if (std.mem.eql(u8, a, "--sys")) {
            if (modo != null) return cli_util.cliErr(err, "Error: una sola operación por llamada\n");
            modo = .sys;
            o.sys_op = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --sys (op)\n");
        } else if (std.mem.eql(u8, a, "--search")) {
            if (modo != null) return cli_util.cliErr(err, "Error: una sola operación por llamada\n");
            modo = .search;
            o.search_pat = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --search\n");
        } else if (std.mem.eql(u8, a, "--job")) {
            // Adopta un --exec previo como su comando.
            if (modo != null and modo != .job and modo != .exec) return cli_util.cliErr(err, "Error: una sola operación por llamada\n");
            modo = .job;
            o.job_op = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --job (op)\n");
        } else if (std.mem.eql(u8, a, "--job-id")) {
            o.job_id = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --job-id\n");
        } else if (std.mem.eql(u8, a, "--cwd")) {
            o.cwd = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --cwd\n");
        } else if (std.mem.eql(u8, a, "--timeout")) {
            o.timeout_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --timeout\n");
        } else if (std.mem.eql(u8, a, "--max")) {
            o.max_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --max\n");
        } else if (std.mem.eql(u8, a, "--offset")) {
            o.offset_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --offset\n");
        } else if (std.mem.eql(u8, a, "--limit")) {
            o.limit_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --limit\n");
        } else if (std.mem.eql(u8, a, "--content")) {
            o.content = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --content\n");
        } else if (std.mem.eql(u8, a, "--mode")) {
            o.mode_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --mode\n");
        } else if (std.mem.eql(u8, a, "--old")) {
            o.old_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --old\n");
        } else if (std.mem.eql(u8, a, "--new")) {
            o.new_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --new\n");
        } else if (std.mem.eql(u8, a, "--all")) {
            o.replace_all = true;
        } else if (std.mem.eql(u8, a, "--unique")) {
            o.unique_b = true;
        } else if (std.mem.eql(u8, a, "--occ")) {
            o.occ_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --occ\n");
        } else if (std.mem.eql(u8, a, "--at")) {
            o.at_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --at\n");
        } else if (std.mem.eql(u8, a, "--del")) {
            o.del_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --del\n");
        } else if (std.mem.eql(u8, a, "--glob")) {
            o.glob_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --glob\n");
        } else if (std.mem.eql(u8, a, "--no-recursive")) {
            o.no_rec = true;
        } else if (std.mem.eql(u8, a, "--case")) {
            o.case_b = true;
        } else if (std.mem.eql(u8, a, "--context")) {
            o.ctx_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --context\n");
        } else if (std.mem.eql(u8, a, "--word")) {
            o.word_b = true;
        } else if (std.mem.eql(u8, a, "--regex")) {
            o.regex_b = true;
        } else if (std.mem.eql(u8, a, "--files")) {
            o.files_b = true;
        } else if (std.mem.eql(u8, a, "--exclude")) {
            o.excl_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --exclude\n");
        } else if (std.mem.eql(u8, a, "--encoding")) {
            o.enc_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --encoding\n");
        } else if (std.mem.eql(u8, a, "--base64")) {
            o.b64_b = true;
        } else if (std.mem.eql(u8, a, "--force")) {
            o.force_b = true;
        } else if (std.mem.eql(u8, a, "--dry-run") or std.mem.eql(u8, a, "--dry_run")) {
            o.dry_run = true;
        } else if (std.mem.eql(u8, a, "--subst")) {
            o.subst = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --subst\n");
        } else if (std.mem.eql(u8, a, "--cmd-file")) {
            // Implica modo exec (aporta el comando desde archivo).
            if (modo != null and modo != .exec and modo != .job) return cli_util.cliErr(err, "Error: una sola operación por llamada\n");
            if (modo == null) modo = .exec;
            o.cmd_file = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --cmd-file\n");
        } else if (std.mem.eql(u8, a, "--lines")) {
            o.lines_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --lines\n");
        } else if (std.mem.eql(u8, a, "--recursive")) {
            o.rec_b = true;
        } else if (std.mem.eql(u8, a, "--depth")) {
            o.depth_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --depth\n");
        } else if (std.mem.eql(u8, a, "--no-numbers")) {
            o.no_numbers = true;
        } else if (std.mem.eql(u8, a, "--pattern")) {
            o.pattern = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --pattern\n");
        } else if (std.mem.eql(u8, a, "--path")) {
            o.path_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --path\n");
        } else if (std.mem.eql(u8, a, "--dest")) {
            o.dest = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --dest\n");
        } else if (std.mem.eql(u8, a, "--name")) {
            o.name_s = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --name\n");
        } else if (std.mem.eql(u8, a, "--filter")) {
            o.filter = cli_util.toma(nargs, &i) orelse return cli_util.cliErr(err, "Error: falta valor para --filter\n");
        } else {
            try err.print("Error: argumento desconocido: {s}\n", .{a});
            if (ayuda.sugerir(a, FLAGS[0..])) |s| try err.print("¿Quisiste decir {s}?\n", .{s});
            try err.print("Usa `sys --help` para ver las opciones.\n", .{});
            try err.flush();
            return 2;
        }
    }

    // Acepta '\' o '/' en las rutas de la CLI (cualquier SO).
    var parena = std.heap.ArenaAllocator.init(gpa);
    defer parena.deinit();
    const pa = parena.allocator();
    o.read_path = arg.normOpt(pa, o.read_path);
    o.write_path = arg.normOpt(pa, o.write_path);
    o.edit_path = arg.normOpt(pa, o.edit_path);
    o.list_path = arg.normOpt(pa, o.list_path);
    o.path_s = arg.normOpt(pa, o.path_s);
    o.dest = arg.normOpt(pa, o.dest);
    o.cwd = arg.normOpt(pa, o.cwd);
    o.cmd_file = arg.normOpt(pa, o.cmd_file);

    if (help_topic) |t| {
        const md = ayuda.topicMd(t) orelse {
            try err.print("Error: tema desconocido: {s} (temas: {s})\n", .{ t, ayuda.TOPICS });
            try err.flush();
            return 2;
        };
        try out.writeAll(md);
        try out.writeAll("\n");
        try out.flush();
        return 0;
    }

    if (modo == null) {
        try out.writeAll(ayuda.USAGE_CLI ++ "\n");
        try out.flush();
        return 0;
    }

    // Buffer de salida JSON (ver topes en cada rama).
    var jbuf: [24576]u8 = undefined;
    var jw: Io.Writer = .fixed(&jbuf);

    const rc: u8 = switch (modo.?) {
        .exec => try cli_cmd.doExec(gpa, io, err, &jw, &o),
        .read => try cli_cmd.doRead(gpa, io, err, &jw, &o),
        .write => try cli_cmd.doWrite(gpa, io, err, &jw, &o),
        .edit => try cli_cmd.doEdit(gpa, io, err, &jw, &o),
        .list => try cli_cmd.doList(gpa, io, err, &jw, &o),
        .search => try cli_cmd.doSearch(gpa, io, err, &jw, &o),
        .job => try cli_cmd.doJob(gpa, io, err, &jw, &o),
        .sys => try cli_cmd.doSys(gpa, io, err, &jw, &o),
    };
    if (rc != 0) return rc;

    try out.writeAll(jw.buffered());
    try out.writeAll("\n");
    try out.flush();
    return 0;
}
