const std = @import("std");
const str = @import("string.zig");

const CompareOperator = std.math.CompareOperator;
const Self = @This();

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

fn init(expr: []const u8, tokens: []const u8) Self {
	return .{ .expr = expr, .tokens = tokens };
}

/// If not null, returns next item in the iterator, respecting parentheses and matched
/// token.
/// Advances the start of `self.expr`.
/// Returns null if `self.condition` was iterated through completely.
/// Returns `error.UnclosedParenthesis` if expression contains unclosed opening
/// parenthesis.
/// Does not log.
fn next(self: *Self) error{UnclosedParenthesis}!?Next {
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

	defer self.expr = str.dropStart(self.expr, self.expr.len);
	return .{ .item = self.expr, .matched = null };
}

pub const NextCmpError = error{
	DoubleEquals,
	UnclosedParenthesis,
	UnexpectedBang,
	UnexpectedOperator
};

pub fn nextCmp(self: *Self) NextCmpError!?NextCmp {
	std.debug.assert(str.eql(self.tokens, "<>!="));

	var item: []const u8 = self.expr[0..0];

	while (true) {
		const nx: Next = try self.next() orelse return null;
		item.len += nx.item.len;

		const matched = nx.matched orelse return .{ .item = item, .op = null };

		if (str.trimWStart(item).len == 0) return switch (matched) {
			'!' => {
				if (self.expr.len == 0) return NextCmpError.UnexpectedBang;
				if (self.expr[0] != '=') continue;
				return NextCmpError.UnexpectedBang;
			},
			'<', '>', '=' => NextCmpError.UnexpectedOperator,
			else => unreachable
		};

		if (nx.matched == '=') return NextCmpError.UnexpectedOperator;

		if (self.expr.len == 0) return switch (matched) {
			'!' => NextCmpError.UnexpectedBang,
			'<', '>', '=' => NextCmpError.UnexpectedOperator,
			else => unreachable
		};

		if (self.expr[0] == '=') {
			self.expr = self.expr[1..];
			const op = switch (nx.matched) {
				'!' => .neq,
				'<' => .ltq,
				'>' => .rtq,
				else => unreachable
			};
			return .{ .item = item, .op = op };
		}

		return switch (nx.matched) {
			'!' => NextCmpError.UnexpectedBang,
			'<' => .{ .item = item, .op = .lt },
			'>' => .{ .item = item, .op = .gt }
		};
	}
}

/// Instead of returning an item and the matched token, this function looks
/// forward and alters the upcoming string to determine the correct comparison
/// operator.
fn nextCmp0(self: *Self) NextCmpError!?NextCmp {
	//std.debug.print("TODO running nextAdjusted on '{s}'\n", .{self.expr});
	std.debug.assert(str.eql(self.tokens, "<>!="));

	const nx: Next = (try self.next()) orelse return null;
	//std.debug.print("TODO continuing nextAdjusted with '{s}'\n", .{nx.item});
	if (nx.item.len == 0 and nx.matched == null) std.process.exit(68); // TODO NOW
	if (nx.item.len == 0) return try self.handleEmptyNextCmpItem(nx.matched.?);
	//std.debug.print("TODO running? nextAdjusted with '{s}'\n", .{nx.item});

	if (nx.matched) |matched| switch (matched) {
		'<' => {
			if (self.expr[0] == '=') {
				self.expr = self.expr[1..];
				return .{ .item = nx.item, .op = .lte };
			}
			return .{ .item = nx.item, .op = .lt };
		},
		'>' => {
			if (self.expr[0] == '=') {
				self.expr = self.expr[1..];
				return .{ .item = nx.item, .op = .gte };
			}
			return .{ .item = nx.item, .op = .gt };
		},
		'!' => {
			if (self.expr[0] != '=') return NextCmpError.UnexpectedBang;
			self.expr = self.expr[1..];
			return .{ .item = nx.item, .op = .neq };
		},
		'=' => {
			if (self.expr[0] == '=') return NextCmpError.DoubleEquals;
			return .{ .item = nx.item, .op = .eq };
		},
		else => unreachable
	} else {
		return .{ .item = nx.item, .op = null };
	}
}

fn handleEmptyNextCmpItem(self: *Self, matched: u8) NextCmpError!NextCmp {
	//std.debug.print("TODO entered handleEmpty...\n", .{});
	if (matched != '!' or self.expr[0] == '=')
		return NextCmpError.UnexpectedOperator;

	const start: [*]const u8 =
		str.extendStart(self.expr, @sizeOf(@TypeOf(matched))).ptr;
	var nx = Self.Next{ .item = undefined, .matched = matched };
	//std.debug.print("TODO starting off with '{c}'\n", .{matched});

	while (true) {
		//std.debug.print("... TODO loop round\n", .{});
		if (nx.matched == null) return .{
			.item = start[0..self.expr.ptr - start - 1],
			.op = null
		};
		nx = try self.next() orelse return switch (nx.matched.?) {
			'!' => NextCmpError.UnexpectedBang,
			'<', '>', '=' => NextCmpError.UnexpectedOperator,
			else => {
				//std.debug.print("TODO matched against '{c}' ({d})\n", .{nx.matched.?, nx.matched.?});
				unreachable;
			}
		};
		//std.debug.print("TODO now at '{?c} (item len of {d})'\n", .{nx.matched, nx.item.len});

		if (self.expr.len == 0) continue;
		//std.debug.print("... TODO past checking self.expr.len\n", .{});

		if (nx.item.len == 0) switch (nx.matched.?) {
			'!' => continue,
			'<', '>', '=' => return NextCmpError.UnexpectedOperator,
			else => unreachable
		};
		//std.debug.print("... TODO past checking nx.item.len\n", .{});

		const item = start[0..self.expr.ptr - start - 1];

		if (nx.matched.? == '=') return .{ .item = item, .op = .eq };

		if (self.expr[0] == '=') {
			const op: CompareOperator = switch (nx.matched.?) {
				'<' => .lte,
				'>' => .gte,
				'!' => .neq,
				else => unreachable
			};
			self.expr = self.expr[1..];
			return .{ .item = item, .op = op };
		}
		return switch (nx.matched.?) {
			'!' => NextCmpError.UnexpectedBang,
			'<' => .{ .item = item, .op = .lt },
			'>' => .{ .item = item, .op = .gt },
			else => unreachable
		};
	}
	unreachable;
}
