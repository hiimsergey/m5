const std = @import("std");
const a = @import("alias.zig");
const log = @import("log.zig");

const Init = std.process.Init;
const Context = @import("Context.zig");
const File = std.Io.File;
const MacroInt = Context.MacroInt;

/// State map for what the argument parsing algorithm expects the current argument to be
const FlagState = enum(u8) {none, output, prefix, define};

const help_text =
	\\m5 - a simple conditional line processor
	\\by Sergey Lavrent (https://github.com/hiimsergey/m5)
	\\v0.6.0   GPL-3.0 license
	\\
	\\Usage: m5 [<options>] <input>
	\\
	\\Options:
	\\  --help               print this message
	\\  --safe               exit with error on encountering undefined macro
	\\
	\\  -o <file>            write result into file
	\\                         if not given, write to stdout
	\\  -p <text>            set string marking beginning of m5 directive lines
	\\                         must be given
	\\  -d <key>[=<number>]  define macro with value
	\\                         if value not given, default is 1
	\\
;

pub fn main(init: Init) u8 {
	log.setup(init.io);
	defer log.stderr.flush() catch {};

	realMain(init) catch |e| switch (e) {
		error.User => return 1,
		error.System => {
			log.err("System failure!", .{});
			return 71;
		}
	};
	return 0;
}

pub const validateKey = struct {
	const banned_chars = "=+-*/&|!<>() \t";

	/// Returns an error and logs if `buf` can't be a valid key.
	fn validateKey(buf: []const u8) error{User}!void {
		if (buf.len == 0) {
			log.err("Key may not have empty name!", .{});
			return error.User;
		}
		for (buf) |c| if (std.mem.containsAtLeastScalar(u8, banned_chars, 1, c)) {
			log.err("Key '{s}' contains forbidden character '{c}'!", .{buf, c});
			return error.User;
		};
		if (isNumber(buf)) {
			log.err("Keys can't be numbers!", .{});
			return error.User;
		}
	}

	fn isNumber(buf: []const u8) bool {
		for (buf) |c| switch (c) {
			'0'...'9', '_' => continue,
			else => return false
		};
		return true;
	}
}.validateKey;

fn realMain(init: Init) error{User, System}!void {
	const gpa = init.gpa;
	const io = init.io;

	var args = init.minimal.args.iterateAllocator(gpa) catch return error.System;
	defer args.deinit();
	_ = args.skip(); // Skips executable name

	var ctx = Context.init(gpa);
	defer ctx.deinit(io);

	const stdin = File.stdin();

	const input_from_pipe: bool = input_from_pipe: {
		const isatty: bool = stdin.isTty(io) catch return error.System;
		break :input_from_pipe !isatty;
	};
	const cwd = std.Io.Dir.cwd();

	var state = FlagState.none;

	while (args.next()) |arg| {
		switch_state: {
			switch (state) {
				.none => break :switch_state,
				.output => {
					ctx.output = cwd.createFile(io, arg, .{}) catch |e| {
						log.openError(e, arg);
						return switch (e) {
							File.OpenError.FileNotFound,
							File.OpenError.IsDir,
							File.OpenError.AccessDenied => error.User,
							else => error.System
						};
					};
				},
				.prefix => {
					if (arg.len > ctx.prefix_buf.len) {
						log.err(
							"Prefix must be at most {d} characters (bytes) long!",
							.{ctx.prefix_buf.len});
						return error.User;
					}
					@memcpy(ctx.prefix_buf[0..arg.len], arg);
					ctx.prefix_len = @intCast(arg.len);
				},
				.define => {
					const key: []const u8, const value: MacroInt = try readDefinition(arg);
					ctx.macros.put(key, value) catch return error.System;
				}
			}

			state = .none;
			continue;
		}

		if (arg[0] != '-') {
			ctx.input = cwd.openFile(io, arg, .{ .mode = .read_only }) catch |e| {
				log.openError(e, arg);
				return error.User;
			};
		}
		else if (std.mem.eql(u8, arg[1..], "-help")) {
			File.stdout().writeStreamingAll(io, help_text) catch {};
			return;
		}
		// When encountering undefined macros, exit with error
		else if (std.mem.eql(u8, arg[1..], "-safe")) {
			// Shoutout to @MrMineDe for forcing me to implement this feature
			ctx.safe = true;
		}
		else if (a.eql(arg, "-o")) { state = .output; continue; }
		else if (a.eql(arg, "-p")) { state = .prefix; continue; }
		else if (a.eql(arg, "-d")) { state = .define; continue; }
		else {
			log.errWithHelp("Invalid flag '{s}'!", .{arg});
			return error.User;
		}
	}

	errhandle_flag: {
		const flag = switch (state) {
			.none => break :errhandle_flag,
			.output => "-o",
			.prefix => "-p",
			.define => "-d"
		};
		log.errWithHelp("Flag '{s}' expects argument!", .{flag});
		return error.User;
	}

	if (ctx.input == null) {
		if (!input_from_pipe) {
			log.errWithHelp(
				"Input must be given as a positional argument or through piping!",
				.{});
			return error.User;
		}
		ctx.input = stdin;
	}

	// If no -p flag given, use default value.
	if (ctx.prefix_len == 0) {
		const default_prefix = "m5";
		@memcpy(ctx.prefix_buf[0..default_prefix.len], default_prefix);
		ctx.prefix_len = default_prefix.len;
	}

	// If no -o flag given, print to stdout.
	ctx.output = ctx.output orelse File.stdout();

	// This is where the fun begins!
	return try ctx.run(gpa, io);
}

/// Logs on error.
fn readDefinition(flag: []const u8) error{User}!struct {[]const u8, MacroInt} {
	const key: []const u8, const value: MacroInt = kv: {
		const eq_index = std.mem.findScalar(u8, flag, '=') orelse
			break :kv .{flag, 1};

		const key = flag[0..eq_index];
		const value_buf: []const u8 = a.trimWEnd(flag[eq_index + 1..]);
		const value = std.fmt.parseInt(MacroInt, value_buf, 10) catch |e| {
			switch (e) {
				error.Overflow => log.err(
					\\Number {s} is not representable!"
					\\Only numbers from {d} to {d} are supported!
					, .{value_buf, std.math.minInt(MacroInt), std.math.maxInt(MacroInt)}
				),
				error.InvalidCharacter => log.err("Value '{s}' is not a valid number!",
					.{value_buf})
			}
			return error.User;
		};

		break :kv .{key, value};
	};

	try validateKey(key);
	return .{key, value};
}

test {
	_ = @import("parser.zig");
	_ = @import("test.zig");
}
