const std = @import("std");

const gpa = std.testing.allocator;
const io = std.testing.io;
const m5 = "zig-out/bin/m5";
const test_file_path = ".zig-cache/test.txt";
var test_file: std.Io.File = undefined;
var test_file_writer: std.Io.File.Writer = undefined;
var test_file_writer_buf: [1024]u8 = undefined;

/// Creates new `Command` instances with these commands.
/// Uses allocator internally (bad practice but probably not that bad in a testing file).
fn expectCommand(
	comptime args: []const u8,
	ret: u8,
	expd_stdout: []const u8) !void
{
	const argv: []const []const u8 = comptime argv: {
		const fmt_string = std.fmt.comptimePrint(args, .{m5, test_file_path});
		var result: []const []const u8 = &.{};
		var it = std.mem.tokenizeAny(u8, fmt_string, " \t");
		while (it.next()) |arg| result = result ++ &.{arg};
		break :argv result;
	};
	const run_result = std.process.run(gpa, io, .{ .argv = argv });
	try std.testing.expectEqual(ret, run_result.term.exited);
	try std.testing.expectEqualStrings(expd_stdout, run_result.stdout);
	gpa.free(run_result.stdout);
	gpa.free(run_result.stderr);
}

/// Opens file at `test_file_path` for writing.
/// Must be closed with `closeTestFile()`.
fn openTestFile() !void {
	test_file = try std.Io.Dir.cwd().createFile(
		test_file_path,
		.{ .read = true, .truncate = false }
	);
	test_file_writer = test_file.writer(&test_file_writer_buf);
}

/// Closes test file.
fn closeTestFile() void {
	test_file.close();
}

/// Sets `content` as the file content of the test file at `test_file_path`.
fn setTestFile(content: []const u8) !void {
	try test_file.setEndPos(0);
	try test_file_writer.interface.writeAll(content);
	try test_file_writer.interface.flush();
}

test "normal files" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\hi alice
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 0, "");
	try expectCommand("{s} {s} -p m5", 0, "");
	try expectCommand("{s} {s} -d alice", 0, "hi alice\n");
	try expectCommand("{s} -d alice {s}", 0, "hi alice\n");
	try expectCommand("{s} -d alice {s}", 0, "hi alice\n");
}

test "empty directive line" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5
		\\hi alice
		\\hi bob
	);
	try expectCommand("{s} {s}", 1, "");
}

test "awkward space after prefix" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5                              if alice
		\\hi alice
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 0, "");
	try expectCommand("{s} {s} -d alice", 0, "hi alice\n");
	try expectCommand("{s} -d alice {s}", 0, "hi alice\n");
}

test "no space after prefix" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5if alice
		\\hi alice
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 1, undefined);
	try expectCommand("{s} {s} -d alice", 1, undefined);
	try expectCommand("{s} -d alice {s}", 1, undefined);
}

test "files without trailing newline" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\hi alice
		\\m5 end
	);
	try expectCommand("{s} {s}", 0, "");
	try expectCommand("{s} {s} -d alice", 0, "hi alice\n");
	try expectCommand("{s} -d alice {s}", 0, "hi alice\n");
}

test "if without condition" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if
		\\hi?
		\\m5 end
	);
	try expectCommand("{s} {s} -d true", 1, undefined);
}

test "if without end" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\hi alice
	);
	try expectCommand("{s} {s} -d alice", 1, undefined);
}

test "if-else without end" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\hi alice
		\\m5 else if bob
		\\hi bob
	);
	try expectCommand("{s} {s} -d bob", 1, undefined);
}

test "else without end" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 else if bob
		\\hi bob
	);
	try expectCommand("{s} {s} -d bob", 1, undefined);
}

test "else without if" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 else
		\\foo bar
		\\m5 end
	);
	try expectCommand("{s} {s}", 1, undefined);
}

test "else-end without if" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\foo bar
		\\m5 else
		\\baz buzz
		\\m5 end
	);
	try expectCommand("{s} {s}", 1, undefined);
}

test "if-else" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\foo bar
		\\m5 else
		\\baz buzz
		\\m5 end
	);
	try expectCommand("{s} -d alice {s}", 0, "foo bar\n");
}

test "if-else - falsy" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\foo bar
		\\m5 else
		\\baz buzz
		\\m5 end
	);
	try expectCommand("{s} {s}", 0, "baz buzz\n");
}

test "else condition - falsy" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\foo bar
		\\m5 else bob
		\\baz buzz
		\\m5 end
	);
	try expectCommand("{s} -d bob {s}", 1, undefined);
}

test "else condition - falsy 2" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\foo bar
		\\m5 else if bob
		\\baz buzz
		\\m5 end
	);
	try expectCommand("{s} -d bob {s}", 0, "baz buzz\n");
}

test "nested if-blocks" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\m5 if bob
		\\hi alice and bob
		\\m5 end
		\\m5 end
		\\
	);
	try expectCommand("{s} -d alice -d bob {s}", 0, "hi alice and bob\n");
}

test "nested if-blocks - missing end" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\m5 if bob
		\\hi alice and bob
		\\m5 end
		\\
	);
	try expectCommand("{s} -d alice -d bob {s}", 1, undefined);
}

test "nested if-blocks - missing if" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\hi alice and bob
		\\m5 end
		\\
	);
	try expectCommand("{s} -d alice -d bob {s}", 1, undefined);
}

test "nested if-blocks - too much end" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\m5 if bob
		\\hi alice and bob
		\\m5 end
		\\m5 end
		\\m5 end
		\\
	);
	try expectCommand("{s} -d alice -d bob {s}", 1, undefined);
}

test "nested if-blocks - if and end at wrong pos" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\m5 end
		\\m5 end
		\\m5 if bob
		\\hi alice and bob
		\\
	);
	try expectCommand("{s} -d alice -d bob {s}", 1, undefined);
}

test "nested if-blocks - if and end at wrong pos 2" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 end
		\\m5 if alice
		\\m5 end
		\\m5 if bob
		\\hi alice and bob
		\\
	);
	try expectCommand("{s} -d alice -d bob {s}", 1, undefined);
}

test "nested if-blocks - if and end at wrong pos 3" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 end
		\\m5 end
		\\hi alice and bob
		\\m5 if alice
		\\m5 if bob
		\\
	);
	try expectCommand("{s} -d alice -d bob {s}", 1, undefined);
}

test "rem keyword" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\m5 rem bob
		\\hi alice
		\\m5 end
	);
	try expectCommand("{s} {s} -d alice", 0, "hi alice\n");
}

test "invalid keyword - for" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 for alice
		\\hi alice
		\\m5 end
	);
	try expectCommand("", 1, undefined);
}

test "invalid keyword - between if and end" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\m5 hi alice
		\\m5 end
	);
	try expectCommand("", 1, undefined);
}

test "invalid keyword - if" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 ifalice
		\\hi alice
		\\m5 end
	);
	try expectCommand("", 1, undefined);
}

test "invalid keyword - else" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\foo bar
		\\m5 elsebob
		\\baz buzz
		\\m5 end
	);
	try expectCommand("{s} -d alice {s}", 1, undefined);
}

test "invalid keyword - else - falsy" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\foo bar
		\\m5 elsebob
		\\baz buzz
		\\m5 end
	);
	try expectCommand("{s} -d bob {s}", 1, undefined);
}

test "invalid keyword - end" {
	try openTestFile();
	defer closeTestFile();
	try setTestFile(
		\\m5 if alice
		\\hi alice
		\\m5 endif
	);
	try expectCommand("{s} -d bob {s}", 1, undefined);

}

// TODO PLAN new test structure
// cli parsing
//     couldnt open input file
//     -p without prefix
//     -D without define
//     -D-123
//     -D123
//     random flag
//     input without prefix
// (just go through every error message)
