const std = @import("std");

const Io = std.Io;

const gpa = std.testing.allocator;
const io = std.testing.io;
const sep_str = std.fs.path.sep_str;
const whitespace = std.ascii.whitespace;

const m5 = "zig-out/bin/m5";
const test_dir_path = ".zig-cache";
const in_file_path = test_dir_path ++ sep_str ++ "test.txt";
const out_file_path = test_dir_path ++ sep_str ++ "out.txt";
const fake_file_path = test_dir_path ++ sep_str ++ "fake.txt";
const buf_len = 1024;

var in_file: Io.File = undefined;
var in_file_writer: Io.File.Writer = undefined;
var in_file_writer_buf: [buf_len]u8 = undefined;
var out_file: Io.File = undefined;
var out_file_reader: Io.File.Reader = undefined;
var out_file_reader_buf: [buf_len]u8 = undefined;

/// Creates new `Command` instances with these commands.
/// Compares stdout with `expected_output`.
/// Uses allocator internally (bad practice but probably not that bad in a testing file).
fn expectCommand(
	comptime fmt: []const u8,
	ret: u8,
	expected_output: []const u8) !void
{
	const string = std.fmt.comptimePrint(fmt, .{m5, in_file_path});
	try expectCommandRaw(.stdout, string, ret, expected_output);
}

/// Like `expectCommand` but uses non-existent file at `fake_file_path` as input instead.
fn expectCommandFake(comptime fmt: []const u8) !void {
	const string = std.fmt.comptimePrint(fmt, .{m5, fake_file_path});
	try expectCommandRaw(.stdout, string, 1, undefined);
}

/// Like `expectCommand` but the output is written to `out_file`.
fn expectCommandFile(
	comptime fmt: []const u8,
	ret: u8,
	expected_output: []const u8) !void
{
	const string = std.fmt.comptimePrint(fmt, .{m5, in_file_path, out_file_path});
	try expectCommandRaw(.file, string, ret, expected_output);
}

fn expectCommandRaw(
	comptime output_kind: enum {stdout, file},
	comptime string: []const u8,
	ret: u8,
	expected_output: []const u8) !void
{
	const argv: []const []const u8 = comptime argv: {
		var result: []const []const u8 = &.{};
		var it = std.mem.tokenizeAny(u8, string, &whitespace);
		while (it.next()) |arg| result = result ++ &[_][]const u8{arg};
		break :argv result;
	};
	const run_result = try std.process.run(gpa, io, .{ .argv = argv });
	defer {
		gpa.free(run_result.stdout);
		gpa.free(run_result.stderr);
	}
	try std.testing.expectEqual(ret, run_result.term.exited);

	switch (output_kind) {
		.stdout => if (ret == 0)
			try std.testing.expectEqualStrings(expected_output, run_result.stdout),
		.file => {
			try openOutFile();
			defer out_file.close(io);

			const contents =
				try std.Io.Dir.cwd().readFileAlloc(io, out_file_path, gpa, .unlimited);
			defer gpa.free(contents);
			
			try std.testing.expectEqualStrings(expected_output, contents);
		}
	}
}

/// Opens file at `in_file_path` for writing.
fn openInFile() !void {
	in_file = try Io.Dir.cwd().createFile(
		io,
		in_file_path,
		.{ .read = true, .truncate = false }
	);
	in_file_writer = in_file.writer(io, &in_file_writer_buf);
}

/// Opens file at `out_file_path` for writing.
fn openOutFile() !void {
	out_file = try Io.Dir.cwd().createFile(
		io,
		out_file_path,
		.{ .read = true, .truncate = false }
	);
	out_file_reader = out_file.reader(io, &out_file_reader_buf);
}

/// Ensures that file at `fake_file_path` is non-existent.
fn deleteFakeFile() !void {
	Io.Dir.cwd().deleteFile(io, fake_file_path) catch |e| switch (e) {
		Io.Dir.DeleteFileError.FileNotFound => {},
		else => return e
	};
}

/// Sets `content` as the file content of the test file at `in_file_path`.
fn setInFile(content: []const u8) !void {
	try in_file.setLength(io, 0);
	try in_file_writer.interface.writeAll(content);
	try in_file_writer.interface.flush();
}

test "normal files" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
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
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5
		\\hi alice
		\\hi bob
		\\
	);
	try expectCommand("{s} {s}", 1, "");
}

test "awkward spacing after prefix" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5                              if alice
		\\hi alice
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 0, "");
	try expectCommand("{s} {s} -d alice", 0, "hi alice\n");
	try expectCommand("{s} -d alice {s}", 0, "hi alice\n");
}

test "awkward spacing after condition" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice                                            
		\\hi alice
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 0, "");
	try expectCommand("{s} {s} -d alice", 0, "hi alice\n");
	try expectCommand("{s} -d alice {s}", 0, "hi alice\n");
}

test "no space after prefix" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5if alice
		\\hi alice
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 0, "");
	try expectCommand("{s} {s} -d alice", 0, "hi alice\n");
	try expectCommand("{s} -d alice {s}", 0, "hi alice\n");
}

test "files without trailing newline" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\hi alice
		\\m5 end
	);
	try expectCommand("{s} {s}", 0, "");
	try expectCommand("{s} {s} -d alice", 0, "hi alice\n");
	try expectCommand("{s} -d alice {s}", 0, "hi alice\n");
}

test "if without condition" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if
		\\hi?
		\\m5 end
		\\
	);
	try expectCommand("{s} {s} -d true", 1, undefined);
}

test "if without end" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\hi alice
		\\
	);
	try expectCommand("{s} {s} -d alice", 1, undefined);
}

test "if-else without end" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\hi alice
		\\m5 else if bob
		\\hi bob
		\\
	);
	try expectCommand("{s} {s} -d bob", 1, undefined);
}

test "else without end" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 else if bob
		\\hi bob
		\\
	);
	try expectCommand("{s} {s} -d bob", 1, undefined);
}

test "else without if" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 else
		\\foo bar
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 1, undefined);
}

test "end without if" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 1, undefined);
}

test "else-end without if" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\foo bar
		\\m5 else
		\\baz buzz
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 1, undefined);
}

test "if-else" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\foo bar
		\\m5 else
		\\baz buzz
		\\m5 end
		\\
	);
	try expectCommand("{s} -d alice {s}", 0, "foo bar\n");
}

test "if-else - falsy" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\foo bar
		\\m5 else
		\\baz buzz
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 0, "baz buzz\n");
}

test "else condition - falsy" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\foo bar
		\\m5 else bob
		\\baz buzz
		\\m5 end
		\\
	);
	try expectCommand("{s} -d bob {s}", 1, undefined);
}

test "else condition - falsy 2" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\foo bar
		\\m5 else if bob
		\\baz buzz
		\\m5 end
		\\
	);
	try expectCommand("{s} -d bob {s}", 0, "baz buzz\n");
}

test "nested if-blocks" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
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
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\m5 if bob
		\\hi alice and bob
		\\m5 end
		\\
	);
	try expectCommand("{s} -d alice -d bob {s}", 1, undefined);
}

test "nested if-blocks - missing if" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\hi alice and bob
		\\m5 end
		\\
	);
	try expectCommand("{s} -d alice -d bob {s}", 1, undefined);
}

test "nested if-blocks - too much end" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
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
	try openInFile();
	defer in_file.close(io);
	try setInFile(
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
	try openInFile();
	defer in_file.close(io);
	try setInFile(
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
	try openInFile();
	defer in_file.close(io);
	try setInFile(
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
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\m5 rem bob
		\\hi alice
		\\m5 end
		\\
	);
	try expectCommand("{s} {s} -d alice", 0, "hi alice\n");
}

test "invalid keyword - for" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 for alice
		\\hi alice
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 1, undefined);
}

test "invalid keyword - between if and end" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\m5 hi alice
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 1, undefined);
}

test "invalid keyword - if" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 ifalice
		\\hi alice
		\\m5 end
		\\
	);
	try expectCommand("{s} {s}", 1, undefined);
}

test "invalid keyword - else" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\foo bar
		\\m5 elsebob
		\\baz buzz
		\\m5 end
		\\
	);
	try expectCommand("{s} -d alice {s}", 1, undefined);
}

test "invalid keyword - else - falsy" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\foo bar
		\\m5 elsebob
		\\baz buzz
		\\m5 end
		\\
	);
	try expectCommand("{s} -d bob {s}", 1, undefined);
}

test "invalid keyword - end" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\hi alice
		\\m5 endif
		\\
	);
	try expectCommand("{s} -d bob {s}", 1, undefined);

}

test "input does not exist" {
	try deleteFakeFile();
	try expectCommandFake("{s} {s}");
}

test "-p without a prefix" {
	try openInFile();
	defer in_file.close(io);
	try expectCommand("{s} {s} -p", 1, undefined);
}

test "-d without a macro" {
	try openInFile();
	defer in_file.close(io);
	try expectCommand("{s} {s} -d", 1, undefined);
}

test "-d with an integer" {
	try openInFile();
	defer in_file.close(io);
	try expectCommand("{s} {s} -d123", 1, undefined);
	try expectCommand("{s} {s} -d 123", 1, undefined);
}

test "-d with a signed integer" {
	try openInFile();
	defer in_file.close(io);
	try expectCommand("{s} {s} -d-123", 1, undefined);
	try expectCommand("{s} {s} -d -123", 1, undefined);
}

test "-d with a value" {
	try openInFile();
	try setInFile(
		\\m5 if alice
		\\hi alice
		\\m5 else if bob
		\\hi bob
		\\m5 end
		\\
	);
	defer in_file.close(io);
	try expectCommand("{s} {s} -d alice=1", 0, "hi alice\n");
	try expectCommand("{s} {s} -d alice=0", 0, "");
	try expectCommand("{s} {s} -d bob=1", 0, "hi bob\n");
	try expectCommand("{s} {s} -dalice=1", 1, undefined);
	try expectCommand("{s} {s} -dalice=0", 1, undefined);
	try expectCommand("{s} {s} -dbob=1", 1, undefined);
}

test "invalid flag" {
	try openInFile();
	defer in_file.close(io);
	try expectCommand("{s} {s} -foo", 1, undefined);
}

test "writing to output file" {
	try openInFile();
	defer in_file.close(io);
	try setInFile(
		\\m5 if alice
		\\hi alice
		\\m5 end
		\\
	);
	try expectCommandFile("{s} {s} {s} -d alice", 0, "hi alice\n");
	try expectCommandFile("{s} {s} -d alice {s}", 0, "hi alice\n");
	try expectCommandFile("{s} -d alice {s} {s}", 0, "hi alice\n");
}
