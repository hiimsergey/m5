const std = @import("std");
const str = @import("string.zig");

const CompareOperator = std.math.CompareOperator;
const Self = @This();

const assert = std.debug.assert;

pub const Next = struct {
	item: []const u8,
	matched: ?u8
};
const NextCmp = struct {
	item: []const u8,
	op: ?CompareOperator
};

expr: []const u8,
tokens: []const u8,

pub fn init(expr: []const u8, tokens: []const u8) Self {
	return .{ .expr = expr, .tokens = tokens };
}

/// If not null, returns next item in the iterator, respecting parentheses and matched
/// token.
/// Advances the start of `self.expr`.
/// Returns null if `self.condition` was iterated through completely.
/// Returns `error.UnclosedParenthesis` if expression contains unclosed opening
/// parenthesis.
/// Does not log.
pub fn next(self: *Self) error{UnclosedParenthesis}!?Next {
	self.expr = str.trimWStart(self.expr);
	if (self.expr.len == 0) return null;

	var i: usize = 0;
	while (i < self.expr.len) : (i += 1) {
		if (self.expr[i] == '(') {
			i += try str.findCloseParen(self.expr[i..]);
			continue;
		}
		if (std.mem.containsAtLeastScalar(u8, self.tokens, self.expr[i], 1)) {
			defer self.expr = self.expr[i + 1..];
			return .{ .item = self.expr[0..i], .matched = self.expr[i] };
		}
	}

	defer {
		self.expr = self.expr[self.expr.len..];
		assert(self.expr.len == 0); // TODO REMOVE
	}
	return .{ .item = self.expr, .matched = null };
}

pub const NextCmpError = error{
	DoubleEquals,
	UnclosedParenthesis,
	UnexpectedBang,
	UnexpectedOperator
};

pub fn nextCmp(self: *Self) NextCmpError!?NextCmp {
	assert(str.eql(self.tokens, "<>!="));

	var item: []const u8 = self.expr[0..0];

	while (true) {
		const nx: Next = try self.next() orelse return null;
		item.len = nx.item.ptr + nx.item.len - item.ptr;
		item = str.trimWStart(item);
		std.debug.print("        TODO regular nx is '{s}' (matched '{?c}') (item is '{s}' of len {d})\n", .{nx.item, nx.matched, item, item.len});

		const matched = nx.matched orelse return .{ .item = item, .op = null };

		if (str.trimWStart(item).len == 0) switch (matched) {
			'!' => {
				if (self.expr.len == 0) return NextCmpError.UnexpectedBang;
				if (self.expr[0] != '=') continue;
				return NextCmpError.UnexpectedOperator;
			},
			'<', '>', '=' => return NextCmpError.UnexpectedOperator,
			else => unreachable
		};

		if (self.expr.len == 0) return switch (matched) {
			'!' => NextCmpError.UnexpectedBang,
			'<', '>', '=' => NextCmpError.UnexpectedOperator,
			else => unreachable
		};

		if (self.expr[0] == '=') {
			if (matched == '=') return NextCmpError.DoubleEquals;

			self.expr = self.expr[1..];
			const op: CompareOperator = switch (matched) {
				'!' => .neq,
				'<' => .lte,
				'>' => .gte,
				else => unreachable
			};
			return .{ .item = item, .op = op };
		}

		return switch (matched) {
			'!' => NextCmpError.UnexpectedBang,
			'<' => .{ .item = item, .op = .lt },
			'>' => .{ .item = item, .op = .gt },
			'=' => .{ .item = item, .op = .eq },
			else => unreachable
		};
	}
}
