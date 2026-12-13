const std = @import("std");
/// Standard function wrappers.
const self = @This();

const whitespace = std.ascii.whitespace;

const assert = std.debug.assert;
const expectEqualStrings = std.testing.expectEqualStrings;

/// Wrapper around std.mem.eql
pub fn eql(a: []const u8, b: []const u8) bool {
	return std.mem.eql(u8, a, b);
}

/// Wrapper around std.mem.startsWith.
pub fn startsWith(haystack: []const u8, needle: []const u8) bool {
	return std.mem.startsWith(u8, haystack, needle);
}

/// Wrapper around std.mem.trimStart
pub fn trimWStart(buf: []const u8) []const u8 {
	return std.mem.trimStart(u8, buf, whitespace);
}

/// Wrapper around std.mem.trimEnd
pub fn trimWEnd(buf: []const u8) []const u8 {
	return std.mem.trimEnd(u8, buf, whitespace);
}

// TODO FINAL CONSIDER
/// Returns a "supers-slice" of `buf` that includes the previous `n` characters.
/// If preceeding character arent part of a memory region shared by `buf`, reading them
/// causes undefined behavior.
pub fn extendStart(buf: []const u8, n: usize) []const u8 {
	var result = buf;
	result.ptr -= n;
	result.len += n;
	return result;
}

// TODO FINAL CONSIDER
/// Returns a slice whose pointer is set off from `buf`'s by `n` bytes and len decreased
/// by `n` accordingly.
/// Resulting slice cannot have a length lower than zero.
pub fn dropStart(buf: []const u8, n: usize) []const u8 {
	return (buf.ptr + n)[0..buf.len -| n];
}

test dropStart {
	const hi = "Hello, World!";

	for (0..hi.len) |i| {
		try expectEqualStrings(hi, extendStart(dropStart(hi, i), i));
		try expectEqualStrings(hi, dropStart(extendStart(hi, i), i));
	}
}

/// Returns index of corresponding closing parenthesis to the first opening one.
/// Assert that `buf` starts with `(`.
/// Returns `error.UnclosedParenthesis` if there is no closing parenthesis.
/// Does not log.
pub fn findCloseParen(buf: []const u8) error{UnclosedParenthesis}!usize {
	assert(buf[0] == '(');
	var scope: usize = 1;
	for (1..buf.len) |i| switch (buf[i]) {
		'(' => scope += 1,
		')' => {
			scope -= 1;
			if (scope == 0) return i;
		},
		else => continue
	};
	return error.UnclosedParenthesis;
}

/// Assumes that `buf` is enclosed in parentheses.
/// Returns slice of it with parens removed and whitespace of remainder trimmed.
pub fn unwrapParens(buf: []const u8) []const u8 {
	assert(buf[0] == '(');
	const end: usize = findCloseParen(buf) catch unreachable;
	return std.mem.trim(u8, buf[1..end], whitespace);
}
