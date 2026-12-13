const std = @import("std");
const flags = @import("flags.zig");
const log = @import("log.zig");
const parser = @import("parser.zig");
const str = @import("string.zig");

const Args = std.process.Args;
const Allocator = std.mem.Allocator;
const File = Io.File;
const Io = std.Io;
/// Process-specific metadata
const Self = @This();

const help_text = @embedFile("help.txt");
const max_prefix_len = 64;

safe: bool = false,
output: File = undefined,
input: File = undefined,
prefix_buf: [max_prefix_len]u8 = undefined,
prefix_len: std.math.IntFittingRange(0, max_prefix_len - 1) = 0,
macros: MacroMap = undefined,

pub const MacroInt = isize;
pub const MacroMap = std.StringHashMap(MacroInt);

/// State map for what the argument parsing algorithm expects the current argument to be
const FlagState = enum(u8) {none, prefix, define};

const Keyword = enum(u8) {@"if", @"else", end, rem};

const WriteState = enum(u8) {
	/// Just pass next line to output.
	write,
	/// Don't write next line until end of scope or truthy else clause.
	/// Set after entering falsy case.
	dont_write,
	/// Don't write next line until end of scope.
	/// Set after entering else-clause of truthy case.
	ignore
};

const keyword_map = std.StaticStringMap(Keyword).initComptime(kvs: {
	const info = @typeInfo(Keyword).@"enum";
	var result: [info.field_names.len]struct { []const u8, Keyword } = undefined;
	for (info.field_names, info.field_values, 0..) |name, value, i|
		result[i] = .{ name, @fromBackingInt(value) };
	break :kvs result;
});

// TODO FINAL MOVE
// ... TODO FINAL if moved, then rename minimal to init
pub fn init(gpa: Allocator, io: Io, args: *Args.Iterator) error{System, User}!?Self {
	var result = Self.minimal(gpa);
	errdefer result.macros.deinit();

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
	const cwd = std.Io.Dir.cwd();

	var state = FlagState.none;

	while (args.next()) |arg| {
		switch_state: {
			switch (state) {
				.none => break :switch_state,
				.prefix => {
					if (arg.len > result.prefix_buf.len) {
						log.err(
							"Prefix must be at most {d} characters (bytes) long!",
							.{result.prefix_buf.len});
						return error.User;
					}
					@memcpy(result.prefix_buf[0..arg.len], arg);
					result.prefix_len = @intCast(arg.len);
				},
				.define => {
					const key: []const u8, const value: MacroInt =
						try flags.readDefinition(arg);
					result.macros.put(key, value) catch return error.System;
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
		else if (str.eql(arg[1..], "-help")) {
			File.stdout().writeStreamingAll(io, help_text) catch {};
			return null;
		}
		// When encountering undefined macros, exit with error
		else if (str.eql(arg[1..], "-safe")) {
			// Shoutout to @MrMineDe for forcing me to implement this feature
			result.safe = true;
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

	if (result.prefix_len == 0) {
		const default_prefix = "m5";
		@memcpy(result.prefix_buf[0..default_prefix.len], default_prefix);
		result.prefix_len = default_prefix.len;
	}

	result.input = input_file orelse result_input: {
		if (stdin_given) break :result_input stdin;
		log.errWithHelp(
			"Input must be given as a positional argument or through piping!",
			.{});
		return error.User;
	};
	result.output = output_file orelse File.stdout();

	return result;
}

/// Necessary for parser tests.
/// Using `.deinit()` afterwards doesn't work. Use `.macros.deinit()` instead.
pub fn minimal(gpa: Allocator) Self {
	var result = Self{};
	result.macros = MacroMap.init(gpa);
	return result;
}

pub fn deinit(self: *Self, io: Io) void {
	self.output.close(io);
	self.input.close(io);
	self.macros.deinit();
}

// TODO FINAL MOVE
pub fn run(self: *Self, gpa: Allocator, io: Io) error{User, System}!void {
	var reader_buf: [1024]u8 = undefined;
	var reader_wrapper = self.input.reader(io, &reader_buf);
	const reader = &reader_wrapper.interface;

	var writer_buf: [1024]u8 = undefined;
	var writer_wrapper = self.output.writer(io, &writer_buf);
	const writer = &writer_wrapper.interface;

	var allocating = Io.Writer.Allocating.init(gpa);
	defer allocating.deinit();

	var state = WriteState.write;
	var linenr: usize = 1;
	var scope: usize = 0;
	var ignored_scopes: usize = 0;

	while (true) : ({
		allocating.clearRetainingCapacity();
		// Skips newline but not if file doesn't end with one.
		reader.toss(@intFromBool(reader.seek < reader.end));
		linenr += 1;
	}) {
		const cmd = cmd: {
			const written =
				reader.streamDelimiterLimit(&allocating.writer, '\n', .unlimited) catch
				return error.System;
			if (written == 0 and reader.seek == reader.end) break;

			const line = allocating.written();
			const line_trimmed = str.trimWStart(line);
			if (!str.startsWith(line_trimmed, self.prefix_buf[0..self.prefix_len])) {
				if (state == .write)
					writer.print("{s}\n", .{line}) catch return error.System;
				continue;
			}
			break :cmd line_trimmed[self.prefix_len..];
		};
		var it = std.mem.tokenizeAny(u8, cmd, &std.ascii.whitespace);

		const keyword: []const u8 = it.next() orelse {
			log.errWithLineNr(linenr,
				"Expected keyword, found end of line!", .{});
			return error.User;
		};
		const keyword_tag: Keyword = keyword_map.get(keyword) orelse {
			log.errWithLineNr(linenr, "Invalid keyword '{s}'!", .{keyword});
			return error.User;
		};

		switch (keyword_tag) {
			.@"if" => {
				scope += 1;
				switch (state) {
					.write => {
						const expr = str.trimWStart(cmd)["if".len..];
						const parse_result: bool =
							parser.parse(expr, linenr, self) catch
							return error.User;
						if (!parse_result) state = .dont_write;
					},
					.dont_write, .ignore => ignored_scopes += 1
				}
			},
			.@"else" => {
				if (scope == 0) {
					log.errWithLineNr(linenr,
						"There can be no 'end' without preceeding 'if' clause!",
						.{});
					return error.User;
				}
				switch (state) {
					.write => state = .ignore,
					.dont_write => {
						const subkeyword = it.next() orelse {
							state = .write;
							continue;
						};
						if (!str.eql(subkeyword, "if")) {
							log.errWithLineNr(linenr,
								"'else' expects nothing or 'if', found '{s}'!",
								.{subkeyword});
							return error.User;
						}

						const expr = str.trimWEnd(cmd[it.index..]);
						if (expr.len == 0) {
							log.errWithLineNr(linenr,
								"'else if' clause expects expression!", .{});
							return error.User;
						}

						const parse_result: bool =
							parser.parse(expr, linenr, self) catch
							return error.User;
						state = if (parse_result) .write else .dont_write;
					},
					.ignore => {}
				}
			},
			.end => {
				if (scope == 0) {
					log.errWithLineNr(linenr,
						"There can be no 'end' without preceeding 'if' clause!", .{});
					return error.User;
				}
				scope -= 1;
				if (ignored_scopes == 0) state = .write
				else ignored_scopes -= 1;
			},
			.rem => continue
		}
	}

	if (scope > 0) {
		log.errWithLineNr(linenr,
			"'if' clause expects scope termination with corresponding 'end' keyword!",
			.{});
		return error.User;
	}

	writer.flush() catch return error.System;
}
