const std = @import("std");
const log = @import("log.zig");
const str = @import("string.zig");

const CompareOperator = std.math.CompareOperator;
const Context = @import("Context.zig");
const MacroInt = Context.MacroInt;

const assert = std.debug.assert;
const maxInt = std.math.maxInt;
const minInt = std.math.minInt;

const NextAdjustedError = error{
	DoubleEquals,
	UnclosedParenthesis,
	UnexpectedBang,
	UnexpectedOperator
};
const ValidateLiteralError = error{
	Empty,
	UnexpectedExpression,
	UnexpectedRparen
};
const TermValueError = error{
	UndefinedMacro,
	UnrepresentableNumber
} || ValidateLiteralError;
const ParseError = NextAdjustedError || TermValueError;

const ParseIterator = struct {
	const Next = struct {
		item: []const u8,
		matched: ?u8
	};
	const NextAdjusted = struct {
		item: []const u8,
		op: ?CompareOperator
	};

	expr: []const u8,
	tokens: []const u8,

	fn init(expr: []const u8, tokens: []const u8) ParseIterator {
		return .{ .expr = expr, .tokens = tokens };
	}

	/// If not null, returns next item in the iterator, respecting parentheses and matched
	/// token.
	/// Advances the start of `self.expr`.
	/// Returns null if `self.condition` was iterated through completely.
	/// Returns `error.UnclosedParenthesis` if expression contains unclosed opening
	/// parenthesis.
	/// Does not log.
	fn next(self: *ParseIterator) error{UnclosedParenthesis}!?Next {
		self.expr = str.trimWStart(self.expr);
		if (self.expr.len == 0) return null;

		var i: usize = 0;
		while (i < self.expr.len) : (i += 1) {
			if (self.expr[i] == '(') {
				i += try findCloseParen(self.expr[i..]);
				continue;
			}
			if (std.mem.containsAtLeastScalar(u8, self.tokens, self.expr[i], 1)) {
				defer self.expr = self.expr[i + 1..];
				return .{ .item = self.expr[0..i], .matched = self.expr[i] };
			}
		}

		defer self.expr = "";
		return .{ .item = self.expr, .matched = null };
	}

	/// Instead of returning an item and the matched token, this function looks
	/// forward and alters the upcoming string to determine the correct comparison
	/// operator.
	fn nextCmp(self: *ParseIterator) NextAdjustedError!?NextAdjusted {
		std.debug.print("TODO running nextAdjusted on '{s}'\n", .{self.expr});
		assert(str.eql(self.tokens, "<>!="));

		const nx: Next = (try self.next()) orelse return null;
		std.debug.print("TODO continuing nextAdjusted with '{s}'\n", .{nx.item});
		if (nx.item.len == 0 and nx.matched == null) std.process.exit(68); // TODO NOW
		if (nx.item.len == 0) return try self.handleEmptyNextAdjustedItem(nx.matched.?);
		std.debug.print("TODO running? nextAdjusted with '{s}'\n", .{nx.item});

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
				if (self.expr[0] != '=') return NextAdjustedError.UnexpectedBang;
				self.expr = self.expr[1..];
				return .{ .item = nx.item, .op = .neq };
			},
			'=' => {
				if (self.expr[0] == '=') return NextAdjustedError.DoubleEquals;
				return .{ .item = nx.item, .op = .eq };
			},
			else => unreachable
		} else {
			return .{ .item = nx.item, .op = null };
		}
	}

	fn handleEmptyNextAdjustedItem(self: *ParseIterator, matched: u8)
		NextAdjustedError!NextAdjusted
	{
		if (matched != '!' or self.expr[0] == '=')
			return NextAdjustedError.UnexpectedOperator;

		const start: [*]const u8 =
			str.extendStart(self.expr, @sizeOf(@TypeOf(matched))).ptr;
		var nx = ParseIterator.Next{
			.item = undefined,
			.matched = matched
		};
		std.debug.print("TODO starting off with '{c}'\n", .{matched});

		while (true) {
			nx = try self.next() orelse return switch (nx.matched.?) {
				'!' => NextAdjustedError.UnexpectedBang,
				'<', '>', '=' => NextAdjustedError.UnexpectedOperator,
				else => {
					std.debug.print("TODO matched against '{c}' ({d})\n", .{nx.matched.?, nx.matched.?});
					unreachable;
				}
			};
			std.debug.print("TODO now at '{?c} (item len of {d})'\n", .{nx.matched, nx.item.len});

			if (self.expr.len == 0) continue;

			if (nx.item.len == 0) switch (nx.matched.?) {
				'!' => continue,
				'<', '>', '=' => return NextAdjustedError.UnexpectedOperator,
				else => unreachable
			};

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
				'!' => NextAdjustedError.UnexpectedBang,
				'<' => .{ .item = item, .op = .lt },
				'>' => .{ .item = item, .op = .gt },
				else => unreachable
			};
		}
		unreachable;
	}
};

/// State variant describing the current location in character-by-character expression
/// parsing
const ParseState = enum(u8) {
	in_expression,
	in_number,
	expecting_expression,
	expecting_operator
};

/// Evaluates given expression to either true or false, taking defined variables in `ctx`
/// into consideration.
/// Logs on error.
pub fn parse(expr: []const u8, linenr: usize, ctx: *const Context) ParseError!bool {
	std.debug.print("TODO parsing '{s}'\n", .{expr});
	const value: MacroInt = parseGates(expr, ctx) catch |e| {
		switch (e) {
			ParseError.DoubleEquals =>
				log.errWithLineNr(linenr, "Don't use '=='! Use '=' instead!", .{}),
			ParseError.UnclosedParenthesis =>
				log.errWithLineNr(linenr, "Unclosed parenthesis!", .{}),
			ParseError.Empty =>
				log.errWithLineNr(linenr,
					"Expected expression, found empty literal!", .{}),
			ParseError.UndefinedMacro =>
				log.errWithLineNr(linenr,
					"Undefined macro found! (You see this error because of --safe)", .{}),
			ParseError.UnexpectedBang =>
				log.errWithLineNr(linenr, "Unexpected operator after '!' !", .{}),
			ParseError.UnexpectedExpression =>
				log.errWithLineNr(linenr, "Expected operator, found expression!", .{}),
			ParseError.UnexpectedOperator =>
				log.errWithLineNr(linenr, "Expected expression, found operator!", .{}),
			ParseError.UnexpectedRparen =>
				log.errWithLineNr(linenr, "Expected expression, found ')'!", .{}),
			ParseError.UnrepresentableNumber =>
				log.errWithLineNr(linenr,
					\\Unrepresentable number found!
					\\Only numbers from {d} to {d} are supported!
					, .{minInt(MacroInt), maxInt(MacroInt)})
		}
		return e;
	};
	return value != 0;
}

test parse {
	const gpa = std.testing.allocator;
	const io = std.testing.io;

	const fns = struct {
		fn expectTruthy(expr: []const u8, ctx: *const Context) !void {
			return try std.testing.expect(try parse(expr, 0, ctx));
		}
		fn expectFalsy(expr: []const u8, ctx: *const Context) !void {
			return try std.testing.expect(!try parse(expr, 0, ctx));
		}
		fn expectError(e: ParseError, expr: []const u8, ctx: *const Context) !void {
			return try std.testing.expectError(e, parse(expr, 0, ctx));
		}
	};
	const expectTruthy = fns.expectTruthy;
	const expectFalsy = fns.expectFalsy;
	const expectError = fns.expectError;

	const allocPrint = std.fmt.allocPrint;

	log.setup(io);
	defer log.stderr.flush() catch {};

	var ctx = Context.minimal(gpa);
	defer ctx.macros.deinit();

	try ctx.macros.put("true", 1);
	try ctx.macros.put("ft", 42);
	try ctx.macros.put("верно", 1);

	try expectTruthy("1", &ctx);
	try expectTruthy("42", &ctx);
	try expectTruthy("!0", &ctx);
	try expectTruthy("-1", &ctx);
	try expectTruthy("true", &ctx);
	try expectTruthy("верно", &ctx);
	try expectTruthy("(  true )", &ctx);
	try expectTruthy("(((true)))", &ctx);
	try expectTruthy("( ( true ) )", &ctx);
	try expectTruthy("( 27 )", &ctx);
	try expectTruthy("true & true", &ctx);
	try expectTruthy("true&true", &ctx);
	try expectTruthy("true = true", &ctx);
	try expectTruthy("true=true", &ctx);
	try expectTruthy("!false", &ctx);
	try expectTruthy("true & !false", &ctx);
	try expectTruthy("true | true", &ctx);
	try expectTruthy("true | false", &ctx);
	try expectTruthy("false | true", &ctx);
	try expectTruthy("false|true", &ctx);
	try expectTruthy("false & true | true", &ctx);
	try expectTruthy("true > false", &ctx);
	try expectTruthy("true>false", &ctx);
	try expectTruthy("true      >   false", &ctx);
	try expectTruthy("true >= false", &ctx);
	try expectTruthy("true>=false", &ctx);
	try expectTruthy("true      >=   false", &ctx);
	try expectTruthy("false <= true", &ctx);
	try expectTruthy("false<=true", &ctx);
	try expectTruthy("false      <=   true", &ctx);
	try expectTruthy("ft", &ctx);
	try expectTruthy("ft = 42", &ctx);
	try expectTruthy("ft != 0", &ctx);
	try expectTruthy("ft!=0", &ctx);
	try expectTruthy("ft > 0", &ctx);
	try expectTruthy("ft >= 0", &ctx);
	try expectTruthy("ft < 43", &ctx);
	try expectTruthy("ft <= 43", &ctx);
	try expectTruthy("ft > true", &ctx);
	try expectTruthy("(27) != (1)", &ctx);
	try expectTruthy("(27) > (1)", &ctx);
	try expectTruthy("1 < 2 < 3", &ctx);
	try expectTruthy("(true = true)", &ctx);
	try expectTruthy("!true != !false", &ctx);
	try expectTruthy("(true = true) = (false = false)", &ctx);
	try expectTruthy("(true = true) = (!false = !false)", &ctx);
	try expectTruthy("(true = !false) = (!false = true)", &ctx);
	try expectTruthy("(true | false) = 1", &ctx);
	try expectTruthy("(true > b) | (c & d)", &ctx);
	try expectTruthy("1\t<\t2\t<\t3", &ctx);
	try expectTruthy("1\t< 2\t< 3", &ctx);
	try expectTruthy("a <! b", &ctx);

	try expectFalsy("0", &ctx);
	try expectFalsy("-0", &ctx);
	try expectFalsy("!1", &ctx);
	try expectFalsy("!ft", &ctx);
	try expectFalsy("false", &ctx);
	try expectFalsy("(false)", &ctx);
	try expectFalsy("неверно", &ctx);
	try expectFalsy("( 0 )", &ctx);
	try expectFalsy("( false )", &ctx);
	try expectFalsy("false | false", &ctx);
	try expectFalsy("false & false", &ctx);
	try expectFalsy("false < false", &ctx);
	try expectFalsy("false > false", &ctx);
	try expectFalsy("1<3<2", &ctx);
	try expectFalsy("1<3<2", &ctx);
	try expectFalsy("false | false & false", &ctx);
	try expectFalsy("false & (true | true)", &ctx);
	try expectFalsy("5 > 2 & 1 & 0", &ctx);

	const DoubleEquals = ParseError.DoubleEquals;
	try expectError(DoubleEquals, "a == b", &ctx);
	try expectError(DoubleEquals, "a==b", &ctx);
	try expectError(DoubleEquals, "a ==b", &ctx);
	try expectError(DoubleEquals, "a== b", &ctx);
	try expectError(DoubleEquals, "a   ==       b", &ctx);
	try expectError(DoubleEquals, "(a | b) == (c & d | (e + f))", &ctx);

	const UnclosedParenthesis = ParseError.UnclosedParenthesis;
	try expectError(UnclosedParenthesis, "(a", &ctx);
	try expectError(UnclosedParenthesis, "(ft != true", &ctx);
	try expectError(UnclosedParenthesis, "(((true))", &ctx);

	const UnexpectedBang = ParseError.UnexpectedBang;
	try expectError(UnexpectedBang, "a!", &ctx);
	try expectError(UnexpectedBang, "a!b", &ctx);
	try expectError(UnexpectedBang, "a ! b", &ctx);
	try expectError(UnexpectedBang, "a|!b", &ctx);
	try expectError(UnexpectedBang, "a|!|b", &ctx);
	try expectError(UnexpectedBang, "a !! b", &ctx);
	try expectError(UnexpectedBang, "a! =b", &ctx);

	const UnexpectedOperator = ParseError.UnexpectedOperator;
	try expectError(UnexpectedOperator, "true < = false", &ctx);
	try expectError(UnexpectedOperator, "& a", &ctx);
	try expectError(UnexpectedOperator, "a &", &ctx);
	try expectError(UnexpectedOperator, "&a", &ctx);
	try expectError(UnexpectedOperator, "a&", &ctx);
	try expectError(UnexpectedOperator, "a |", &ctx);
	try expectError(UnexpectedOperator, "| a", &ctx);
	try expectError(UnexpectedOperator, "a|", &ctx);
	try expectError(UnexpectedOperator, "|a", &ctx);
	try expectError(UnexpectedOperator, "a =", &ctx);
	try expectError(UnexpectedOperator, "a=", &ctx);
	try expectError(UnexpectedOperator, "= a", &ctx);
	try expectError(UnexpectedOperator, "=a", &ctx);
	try expectError(UnexpectedOperator, "a !=", &ctx);
	try expectError(UnexpectedOperator, "!= a", &ctx);
	try expectError(UnexpectedOperator, "a &| b", &ctx);
	try expectError(UnexpectedOperator, "a & & b", &ctx);
	try expectError(UnexpectedOperator, "< a", &ctx);
	try expectError(UnexpectedOperator, "a <", &ctx);
	try expectError(UnexpectedOperator, "a >", &ctx);
	try expectError(UnexpectedOperator, "<a", &ctx);
	try expectError(UnexpectedOperator, "a<", &ctx);
	try expectError(UnexpectedOperator, "a>", &ctx);
	try expectError(UnexpectedOperator, "a << b", &ctx);
	try expectError(UnexpectedOperator, "a < < b", &ctx);
	try expectError(UnexpectedOperator, "a >> b", &ctx);
	try expectError(UnexpectedOperator, "a > > b", &ctx);
	try expectError(UnexpectedOperator, "a <> b", &ctx);
	try expectError(UnexpectedOperator, "a < > b", &ctx);
	try expectError(UnexpectedOperator, "a <=> b", &ctx);
	try expectError(UnexpectedOperator, "a => b", &ctx);
	try expectError(UnexpectedOperator, "1 < 2 < 3 <", &ctx);

	const Empty = ParseError.Empty;
	try expectError(Empty, "", &ctx);
	try expectError(Empty, " ", &ctx);
	try expectError(Empty, "       ", &ctx);
	try expectError(Empty, "(  )", &ctx);
	try expectError(Empty, "( () )", &ctx);
	try expectError(Empty, "((((()))))", &ctx);
	try expectError(Empty, "() ()", &ctx);
	try expectError(Empty, "()()()", &ctx);

	const UnexpectedExpression = ParseError.UnexpectedExpression;
	try expectError(UnexpectedExpression, "a b", &ctx);
	try expectError(UnexpectedExpression, "a (b)", &ctx);
	try expectError(UnexpectedExpression, "a (b", &ctx);
	try expectError(UnexpectedExpression, "true true", &ctx);
	try expectError(UnexpectedExpression, "a()", &ctx);
	try expectError(UnexpectedExpression, "a + b", &ctx);
	try expectError(UnexpectedExpression, "a - b", &ctx);
	try expectError(UnexpectedExpression, "a +- b", &ctx);
	try expectError(UnexpectedExpression, "(a | b) = (c & d | (e + f))", &ctx);

	const UnexpectedRparen = ParseError.UnexpectedRparen;
	try expectError(UnexpectedRparen, ")", &ctx);
	try expectError(UnexpectedRparen, "a)", &ctx);
	try expectError(UnexpectedRparen, "a) b", &ctx);
	try expectError(UnexpectedRparen, "())", &ctx);
	try expectError(UnexpectedRparen, "a | b  )", &ctx);
	try expectError(UnexpectedRparen, "(1 = true) = false)", &ctx);

	const UndefinedMacro = ParseError.UndefinedMacro;
	ctx.safe = true;
	_ = ctx.macros.remove("true");
	_ = ctx.macros.remove("ft");
	try expectError(UndefinedMacro, "a", &ctx);
	try expectError(UndefinedMacro, "false", &ctx);
	try expectError(UndefinedMacro, "var0", &ctx);
	try expectError(UndefinedMacro, "true", &ctx);
	try expectError(UndefinedMacro, "ft", &ctx);
	ctx.safe = false;
	try ctx.macros.put("true", 1);
	try ctx.macros.put("ft", 42);
	
	const UnrepresentableNumber = ParseError.UnrepresentableNumber;
	const bits: u32 = @typeInfo(MacroInt).int.bits;
	const LargerInt = @Int(.signed, bits +| 1);

	const largest = @as(LargerInt, maxInt(MacroInt) + 1);
	const smallest = @as(LargerInt,minInt(MacroInt) - 1);
	const largest_str = try allocPrint(gpa, "{d}", .{largest});
	const smallest_str = try allocPrint(gpa, "{d}", .{smallest});
	const largest_largest = maxInt(LargerInt);
	const smallest_smallest = minInt(LargerInt);
	const largest_largest_str = try allocPrint(gpa, "{d}", .{largest_largest});
	const smallest_smallest_str = try allocPrint(gpa, "{d}", .{smallest_smallest});
	defer {
		gpa.free(largest_str);
		gpa.free(smallest_str);
		gpa.free(largest_largest_str);
		gpa.free(smallest_smallest_str);
	}

	try expectError(UnrepresentableNumber, largest_str, &ctx);
	try expectError(UnrepresentableNumber, smallest_str, &ctx);
	try expectError(UnrepresentableNumber, largest_largest_str, &ctx);
	try expectError(UnrepresentableNumber, smallest_smallest_str, &ctx);
}

fn parseGates(expr: []const u8, ctx: *const Context) ParseError!MacroInt {
	if (str.trimWStart(expr).len == 0) return ParseError.Empty;

	var it = ParseIterator.init(expr, "&|");
	var result: MacroInt, var matched: ?u8 = result_matched: {
		const nx: ParseIterator.Next = (try it.next()).?;
		break :result_matched .{try parseCmp(nx.item, ctx), nx.matched};
	};

	while (try it.next()) |next| {
		const parse_result: MacroInt = try parseCmp(next.item, ctx);
		result = switch (matched.?) {
			'&' => @intFromBool((result != 0) and (parse_result != 0)),
			'|' => @intFromBool((result != 0) or (parse_result != 0)),
			else => unreachable
		};
		matched = next.matched;
	}
	return result;
}

// TODO FINAL document the cmp behavior (like a<b<c)
fn parseCmp(expr: []const u8, ctx: *const Context) ParseError!MacroInt {
	std.debug.print("parseCmp: '{s}'\n", .{expr});
	assert(expr.len > 0);
	var it = ParseIterator.init(expr, "<>!=");

	const lhs_buf: []const u8, const maybe_cmp: ?CompareOperator = lhs_buf_maybe_cmp: {
		const nx = (try it.nextCmp()).?;
		break :lhs_buf_maybe_cmp .{nx.item, nx.op};
	};
	var lhs: MacroInt = try termValue(lhs_buf, ctx);
	var cmp: CompareOperator = maybe_cmp orelse return lhs;

	while (true) {
		const slice: []const u8, const new_cmp: ?CompareOperator = slice_new_cmp: {
			const nx = (try it.nextCmp()).?;
			break :slice_new_cmp .{nx.item, nx.op};
		};
		const rhs: MacroInt = try termValue(slice, ctx);
		const holds: bool = switch (cmp) {
			.lt => lhs < rhs,
			.lte => lhs <= rhs,
			.eq => lhs == rhs,
			.gt => lhs > rhs,
			.gte => lhs >= rhs,
			.neq => lhs != rhs
		};
		if (!holds) return 0;

		cmp = new_cmp orelse break;
		lhs = rhs;
	}

	return 1;
}

/// Given context `ctx`, evaluates `term` to a numeric value.
/// On error, returns one of the values in `TermValueError`.
fn termValue(term: []const u8, ctx: *const Context) ParseError!MacroInt {
	std.debug.print("termValue: '{s}'\n", .{term});
	assert(term.len > 0);
	if (term[0] == '(') {
		const parens_unwrapped: []const u8 = unwrapParens(term);
		return try parseGates(parens_unwrapped, ctx);
	}

	const trim_nots = std.mem.trimStart(u8, term, "!");
	const negate: bool = (term.len - trim_nots.len) % 2 == 1;
	const term_trimmed = std.mem.trim(u8, trim_nots, " \t");

	const value: MacroInt = std.fmt.parseInt(MacroInt, term_trimmed, 10)
		catch |e|
	value: {
		if (e == error.Overflow) return TermValueError.UnrepresentableNumber;
		try validateTerm(term_trimmed);

		if (ctx.macros.get(term_trimmed)) |result| break :value result;
		if (ctx.safe) return TermValueError.UndefinedMacro;
		break :value 0;
	};

	if (negate) return @intFromBool(value == 0);
	return value;
}

/// Returns an error if supposed term contains a syntax error.
fn validateTerm(term: []const u8) ValidateLiteralError!void {
	std.debug.print("validateLit '{s}'\n", .{term});
	assert(term.len > 0);
	for (term) |c| switch (c) {
		' ', '(' => return ValidateLiteralError.UnexpectedExpression,
		')' => return ValidateLiteralError.UnexpectedRparen,
		else => continue
	};
}

/// Returns index of corresponding closing parenthesis to the first opening one.
/// Assert that `buf` starts with `(`.
/// Returns `error.UnclosedParenthesis` if there is no closing parenthesis.
/// Does not log.
fn findCloseParen(buf: []const u8) error{UnclosedParenthesis}!usize {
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
fn unwrapParens(buf: []const u8) []const u8 {
	assert(buf[0] == '(');
	const end: usize = findCloseParen(buf) catch unreachable;
	return std.mem.trim(u8, buf[1..end], " \t");
}
