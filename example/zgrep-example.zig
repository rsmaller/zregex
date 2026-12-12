// An example program using zregex as a native zig module.
const std = @import("std");
const zregex = @import("zregex");
const builtin = @import("builtin");
const debug_enabled = builtin.mode == .debug;

fn readFileBuf(allocator: anytype, io: std.Io, filename: []const u8) ![]const u8 {
    var file: std.Io.File = undefined;
    if (std.fs.path.isAbsolute(filename)) {
        file = try std.Io.Dir.openFileAbsolute(io, filename, .{ .mode = .read_only, });
    } else {
        file = try std.Io.Dir.cwd().openFile(io, filename, .{ .mode = .read_only, });
    }
    const file_len = try file.length(io);
    var reader_buf = try allocator.alloc(u8, file_len);
    defer allocator.free(reader_buf);
    @memset(reader_buf[0..], 0);
    var file_reader_internal = file.reader(io, reader_buf);
    var file_reader = &file_reader_internal.interface;
    const size = (try file.stat(io)).size;
    return try file_reader.readAllocAll(allocator, size);
}

pub fn main(init: std.process.Init) !void {
    var AllocatorBackend = std.heap.DebugAllocator(.{}){}; // else std.heap.FixedBufferAllocator.init(&fixed_alloc_buffer); // Use heap in debug mode and stack array for allocation in optimized mode.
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
    const file_to_match = args[2]; //"john.doe@gmail.com";
    const file_data_buf = try readFileBuf(allocator, init.io, file_to_match);
    defer allocator.free(file_data_buf);
    const pattern = args[1];
    try stdout.print("Using allocator type {s}\n", .{@typeName(@TypeOf(AllocatorBackend))});
    // try stdout.print("Size of fixed alloc buffer: {d}\n", .{fixed_alloc_buffer.len});
    try stdout.print("Filename: {s}, Pattern: {s}\n", .{ file_to_match, pattern }); // So string and pattern print before errors.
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
    var my_match = try compiled_pattern.match(allocator, file_data_buf);
    defer {
        if (my_match) |_| {
            my_match.?.deinit();
        }
    }
    if (my_match) |match| {
        const match_str = match.nameIndex("test");
        if (match_str) |str| {
            try stdout.print("Testing match name \"test\": \"{s}\"\n", .{str});
        } else {
            try stdout.print("Testing match name \"test\": <NULL>\n", .{});
        }
        const match_id_container = compiled_pattern.nameToId("test");
        if (match_id_container) |id| {
            try stdout.print("Testing id fetch from name \"test\": {d}\n", .{id});
        } else {
            try stdout.print("Testing id fetch from name \"test\": <NULL>\n", .{});
        }
        try stdout.flush();
        for (match.groups, 0..) |item, id| {
            try stdout.print("Group {d}", .{id});
            if (compiled_pattern.idToName(id)) |name| {
                try stdout.print(" <{s}>", .{name});
            }
            try stdout.print(": ", .{});
            if (item) |non_null_item| {
                try stdout.print("\"{s}\"\n", .{non_null_item});
            } else {
                try stdout.print("<NULL>\n", .{});
            }
        }
    }
    try stdout.flush(); // Don't forget to flush!
}
