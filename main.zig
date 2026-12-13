const std = @import("std");
const file_parser = @import("file_parser.zig");
const flags = @import("flags.zig");
const log = @import("log.zig");
const str = @import("string.zig");

const Init = std.process.Init;
const Context = @import("Context.zig");
const MacroInt = Context.MacroInt;

pub const version = "1.0.1";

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

fn realMain(init: Init) error{User, System}!void {
	const gpa = init.gpa;
	const io = init.io;

	var args = init.minimal.args.iterateAllocator(gpa) catch return error.System;
	defer args.deinit();
	_ = args.skip(); // Skips executable name

	var ctx = Context.init(gpa);
	defer ctx.macros.deinit();
	_ = try flags.readFlags(io, &ctx, &args) or return;
	defer ctx.closeFiles(io);

	// This is where the fun begins!
	try file_parser.parse(gpa, io, &ctx);
}

test {
	_ = @import("expr_parser.zig");
	_ = @import("test.zig");
}
