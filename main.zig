const std = @import("std");
const a = @import("alias.zig");
const log = @import("log.zig");

const Init = std.process.Init;
const Context = @import("Context.zig");
const File = std.Io.File;
const MacroInt = Context.MacroInt;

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

// TODO DEBUG using !make where Makefile contains m5

fn realMain(init: Init) error{User, System}!void {
	const gpa = init.gpa;
	const io = init.io;

	var args = init.minimal.args.iterateAllocator(gpa) catch return error.System;
	defer args.deinit();
	_ = args.skip(); // Skips executable name

	var ctx = Context.init(gpa);
	defer ctx.deinit(io);
	if (!try ctx.readArgs(&args, io)) return;

	// This is where the fun begins!
	return try ctx.run(gpa, io);
}

test {
	_ = @import("parser.zig");
	_ = @import("test.zig");
}
