const std = @import("std");

const Allocator = std.mem.Allocator;
const Io = std.Io;
/// Process-specific metadata
const Self = @This();

const max_prefix_len = 64;

safe: bool = false,
output: Io.File = undefined,
input: Io.File = undefined,
prefix_buf: [max_prefix_len]u8 = undefined,
prefix_len: std.math.IntFittingRange(0, max_prefix_len - 1) = 0,
macros: MacroMap = undefined,

pub const MacroInt = isize;
pub const MacroMap = std.StringHashMap(MacroInt);

/// Necessary for parser tests.
/// Needs to be deinitialized with `.deinit()`. Later, if `.input` and `.output` were
/// opened successfully, you need to call `.closeFiles()` on the instance.
pub fn init(gpa: Allocator) Self {
	var result = Self{};
	result.macros = MacroMap.init(gpa);
	return result;
}

pub fn deinit(self: *Self) void {
	self.macros.deinit();
}

pub fn closeFiles(self: *Self, io: Io) void {
	self.output.close(io);
	self.input.close(io);
}
