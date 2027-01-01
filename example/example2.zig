//! An example program using zregex as a dynamic library with a C-style header.
const std = @import("std");
const builtin = @import("builtin");
const zregex_header = @import("zregex_header");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    defer init.arena.allocator().free(args);
    if (args.len < 3) {
        @panic("Please provide a string and pattern!");
    }

    var stdout_buffer: [1024]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    const stdout = &stdout_writer.interface;
    zregex_header.zregex_init_zig(stdout);
    const string_to_match = args[2]; //"john.doe@gmail.com";
    const pattern = args[1];
    try stdout.print("String: {s}, Pattern: {s}\n", .{ string_to_match, pattern }); // So string and pattern print before errors.
    try stdout.flush();
    const compiled_pattern = zregex_header.zregex_compile(pattern);
    defer zregex_header.zregex_destroy_pattern(compiled_pattern);
    try stdout.print("AST:\n", .{});
    zregex_header.zregex_print_ast(compiled_pattern, .{.show_match_width = false });
    try stdout.print("\nBytecode:\n", .{});
    zregex_header.zregex_print_bytecode(compiled_pattern);
    try stdout.print("\nMatch against string {s}:\n", .{string_to_match});
    try stdout.flush();
    const start = std.Io.Clock.Timestamp.now(init.io, .awake);
    const my_match = zregex_header.zregex_match(compiled_pattern, string_to_match);
    const end = std.Io.Clock.Timestamp.now(init.io, .awake);
    defer {
        if (my_match != null) {
            zregex_header.zregex_destroy_match(my_match);
        }
    }
    zregex_header.zregex_print_test_match(my_match);
    zregex_header.zregex_print_match(my_match);
    try stdout.print("Match time: {d} ms\n", .{@as(f128, start.durationTo(end).raw.toNanoseconds()) / 1000000.0});
    try stdout.flush(); // Don't forget to flush!
}
