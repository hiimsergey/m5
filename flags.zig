const std = @import("std");
const log = @import("log.zig");
const str = @import("string.zig");

const Context = @import("Context.zig");
const MacroInt = Context.MacroInt;

const banned_key_chars = "=+-*/&|!<>() \t";

/// Returnes slice is a subslice of `flag`.
/// Logs on error.
pub fn readDefinition(flag: []const u8) error{User}!struct {[]const u8, MacroInt} {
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
