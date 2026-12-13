const std = @import("std");
const expr_parser = @import("expr_parser.zig");
const log = @import("log.zig");
const str = @import("string.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Context = @import("Context.zig");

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

pub fn parse(gpa: Allocator, io: Io, ctx: *Context) error{User, System}!void {
	var reader_buf: [1024]u8 = undefined;
	var reader_wrapper = ctx.input.reader(io, &reader_buf);
	const reader = &reader_wrapper.interface;

	var writer_buf: [1024]u8 = undefined;
	var writer_wrapper = ctx.output.writer(io, &writer_buf);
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
			if (!str.startsWith(line_trimmed, ctx.prefix_buf[0..ctx.prefix_len])) {
				if (state == .write)
					writer.print("{s}\n", .{line}) catch return error.System;
				continue;
			}
			break :cmd line_trimmed[ctx.prefix_len..];
		};
		var it = std.mem.tokenizeAny(u8, cmd, &std.ascii.whitespace);

		const keyword: []const u8 = it.next() orelse {
			log.errWithLineNr(linenr, "Expected keyword, found end of line!", .{});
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
							expr_parser.parse(expr, linenr, ctx) catch return error.User;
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
							expr_parser.parse(expr, linenr, ctx) catch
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
				if (ignored_scopes == 0) state = .write else ignored_scopes -= 1;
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
