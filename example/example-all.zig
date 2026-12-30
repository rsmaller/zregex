//! An example program using zregex as a native zig module, using the matchAll() method for multi-matching.
const std = @import("std");
const zregex = @import("zregex");
const builtin = @import("builtin");
const debug_enabled = builtin.mode == .debug;

pub fn main(init: std.process.Init) !void {
    const fixed_alloc_buffer_size: comptime_int = if (debug_enabled) 0 else 65535;
    var fixed_alloc_buffer: [fixed_alloc_buffer_size]u8 = undefined;
    var AllocatorBackend = if (debug_enabled) std.heap.DebugAllocator(.{}){} else std.heap.FixedBufferAllocator.init(&fixed_alloc_buffer); // Use heap in debug mode and stack array for allocation in optimized mode.
    const allocator = AllocatorBackend.allocator();
    defer {
        if (comptime zregex.type_reflection.declExists(@TypeOf(AllocatorBackend), "deinit", (&[_]type{std.builtin.Type.Fn})[0..] )) {
            _ = AllocatorBackend.deinit();
        }
    }

    const args = try init.minimal.args.toSlice(init.arena.allocator());
    defer init.arena.allocator().free(args);
    if (args.len < 3) {
        @panic("Please provide a string and pattern!");
    }
    var stdout_buffer: [1024]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    const stdout = &stdout_writer.interface;
    const string_to_match = args[2]; //"john.doe@gmail.com";
    const pattern = args[1];
    try stdout.print("Using allocator type {s}\n", .{@typeName(@TypeOf(AllocatorBackend))});
    try stdout.print("Size of fixed alloc buffer: {d}\n", .{fixed_alloc_buffer.len});
    try stdout.print("String: {s}, Pattern: {s}\n", .{ string_to_match, pattern }); // So string and pattern print before errors.
    try stdout.flush();
    var compiled_pattern = try zregex.compile(allocator, pattern);
    defer compiled_pattern.deinit();
    try stdout.print("AST:\n", .{});
    zregex.printAST(stdout, compiled_pattern, .{ .show_match_width = true });
    try stdout.flush();
    try stdout.print("\nBytecode:\n", .{});
    zregex.printBytecode(stdout, compiled_pattern);
    try stdout.print("\nMatch against string {s}:\n", .{string_to_match});
    try stdout.flush();
    const start = std.Io.Clock.Timestamp.now(init.io, .awake);
    const my_matches = try compiled_pattern.matchAll(allocator, string_to_match);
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
