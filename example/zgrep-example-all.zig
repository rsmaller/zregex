//! An example program using zregex as a native zig module, using the matchAll() method for multi-matching.
//! This program is more "grep" like because it takes a file as input.
const std = @import("std");
const zregex = @import("zregex");
const custom_file_io = zregex.custom_file_io;
const builtin = @import("builtin");
const debug_enabled = builtin.mode == .debug;

pub fn main(init: std.process.Init) !void {
    var AllocatorBackend = std.heap.DebugAllocator(.{}){};
    const allocator = AllocatorBackend.allocator();
    defer {
        if (comptime zregex.type_reflection.declExists(@TypeOf(AllocatorBackend), "deinit", (&[_]type{std.builtin.Type.Fn})[0..] )) {
            _ = AllocatorBackend.deinit();
        }
    }

    const args = try init.minimal.args.toSlice(init.arena.allocator());
    defer init.arena.allocator().free(args);
    if (args.len < 3) {
        @panic("Please provide a file and pattern!");
    }
    var stdout_buffer: [1024]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    const stdout = &stdout_writer.interface;
    const file_to_match = args[2]; //"john.doe@gmail.com";
    const file: std.Io.File = try custom_file_io.genericFileOpen(init.io, file_to_match);
    const pattern = args[1];
    try stdout.print("Using allocator type {s}\n", .{@typeName(@TypeOf(AllocatorBackend))});
    try stdout.print("File: {s}, Pattern: {s}\n", .{ file_to_match, pattern }); // So string and pattern print before errors.
    try stdout.flush();
    var compiled_pattern = try zregex.compile(allocator, pattern);
    defer compiled_pattern.deinit();
    try stdout.print("AST:\n", .{});
    zregex.printAST(stdout, compiled_pattern, .{ .show_match_width = true });
    try stdout.flush();
    try stdout.print("\nBytecode:\n", .{});
    zregex.printBytecode(stdout, compiled_pattern);
    try stdout.print("\nMatch against file {s}:\n", .{file_to_match});
    try stdout.flush();
    const start = std.Io.Clock.Timestamp.now(init.io, .awake);
    const my_matches = try compiled_pattern.matchAllFile(allocator, @constCast(&file.reader(init.io, &.{})));
    const end = std.Io.Clock.Timestamp.now(init.io, .awake);
    defer {
        if (my_matches) |matches| {
            zregex.deinitMatches(allocator, matches);
        }
    }
    if (my_matches) |matches| {
        for (matches) |match| {
            try stdout.print("MATCH:\n", .{});
            zregex.printMatch(stdout, match);
            try stdout.print("\n\n", .{});
        }
    }
    try stdout.print("Match time: {d} ms\n", .{@as(f128, start.durationTo(end).raw.toNanoseconds()) / 1000000.0});
    try stdout.flush(); // Don't forget to flush!
}
