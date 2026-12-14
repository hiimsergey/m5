const root = @import("root");
const std = @import("std");
const log = @import("log.zig");
const str = @import("string.zig");

const Allocator = std.mem.Allocator;
const Args = std.process.Args;
const File = Io.File;
const Io = std.Io;
const Context = @import("Context.zig");
const MacroInt = Context.MacroInt;

/// State map for what the argument parsing algorithm expects the current argument to be
const FlagState = enum(u8) {none, prefix, define};

const banned_key_chars = "=+-*/&|!<>() \t";
const help_text = @embedFile("help.txt");
const help_syntax_text = @embedFile("help-syntax.txt");

/// Reads information given by CLI flags into `ctx`.
/// Returns whether to continue program execution.
pub fn readFlags(io: Io, ctx: *Context, args: *Args.Iterator) error{System, User}!bool {
	var input_file: ?File = null;
	var output_file: ?File = null;
	errdefer {
		if (input_file) |file| file.close(io);
		if (output_file) |file| file.close(io);
	}
	
	const stdin = File.stdin();

	const stdin_given: bool = stdin_given: {
		const stat = stdin.stat(io) catch return error.System;
		break :stdin_given switch (stat.kind) {
			.named_pipe, .file => true,
			else => false
		};
	};
	if (stdin_given) input_file = stdin;
	const cwd = Io.Dir.cwd();

	var state = FlagState.none;

	while (args.next()) |arg| {
		switch_state: {
			switch (state) {
				.none => break :switch_state,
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
					const key: []const u8, const value: MacroInt =
						try readDefinition(arg);
					ctx.macros.put(key, value) catch return error.System;
				}
			}

			state = .none;
			continue;
		}

		if (arg[0] != '-') {
			if (input_file == null) {
				input_file = cwd.openFile(io, arg, .{ .mode = .read_only }) catch |e| {
					log.openError(e, arg);
					return error.User;
				};
				continue;
			}

			if (output_file == null) {
				output_file = cwd.createFile(io, arg, .{}) catch |e| {
					log.openError(e, arg);
					return switch (e) {
						File.OpenError.FileNotFound,
						File.OpenError.IsDir,
						File.OpenError.AccessDenied => error.User,
						else => error.System
					};
				};
				continue;
			}

			log.errWithHelp("Unexpected additional positional argument '{s}'!", .{arg});
			return error.User;
		}
		else if (str.eql(arg[1..], "-version")) {
			File.stdout().writeStreamingAll(io, root.version) catch {};
			return false;
		}
		else if (str.eql(arg[1..], "-help")) {
			File.stdout().writeStreamingAll(
				io,
				std.fmt.comptimePrint(help_text, .{root.version})) catch {};
			return false;
		}
		else if (str.eql(arg[1..], "-help-syntax")) {
			File.stdout().writeStreamingAll(
				io,
				std.fmt.comptimePrint(help_syntax_text, .{})) catch {};
			return false;
		}
		// When encountering undefined macros, exit with error
		else if (str.eql(arg[1..], "-safe")) {
			// Shoutout to @MrMineDe for forcing me to implement this feature
			ctx.safe = true;
		}
		else if (str.eql(arg, "-p")) { state = .prefix; continue; }
		else if (str.eql(arg, "-d")) { state = .define; continue; }
		else {
			log.errWithHelp("Invalid flag '{s}'!", .{arg});
			return error.User;
		}
	}

	errhandle_flag: {
		const flag = switch (state) {
			.none => break :errhandle_flag,
			.prefix => "-p",
			.define => "-d"
		};
		log.errWithHelp("Flag '{s}' expects argument!", .{flag});
		return error.User;
	}

	if (ctx.prefix_len == 0) {
		const default_prefix = "m5";
		@memcpy(ctx.prefix_buf[0..default_prefix.len], default_prefix);
		ctx.prefix_len = default_prefix.len;
	}

	ctx.input = input_file orelse ctx_input: {
		if (stdin_given) break :ctx_input stdin;
		log.errWithHelp(
			"Input must be given as a positional argument or through piping!",
			.{});
		return error.User;
	};
	ctx.output = output_file orelse File.stdout();

	return true;
}

/// Returnes slice is a subslice of `flag`.
/// Logs on error.
fn readDefinition(flag: []const u8) error{User}!struct {[]const u8, MacroInt} {
	const key: []const u8, const value: MacroInt = kv: {
		const eq_index = std.mem.findScalar(u8, flag, '=') orelse
			break :kv .{flag, 1};

		const key = flag[0..eq_index];
		const value_buf: []const u8 = str.trimWEnd(flag[eq_index + 1..]);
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

/// Returns an error and logs if `buf` can't be a valid key.
fn validateKey(buf: []const u8) error{User}!void {
	if (buf.len == 0) {
		log.err("Key may not have empty name!", .{});
		return error.User;
	}
	for (buf) |c| if (std.mem.containsAtLeastScalar(u8, banned_key_chars, 1, c)) {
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
