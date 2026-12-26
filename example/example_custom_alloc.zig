// An example program using zregex as a native zig module.
const std = @import("std");
const zregex = @import("zregex");
const zalloc = @import("zalloc");
const builtin = @import("builtin");
const debug_enabled = builtin.mode == .debug;

pub fn main(init: std.process.Init) !void {
    const fixed_alloc_buffer_size: comptime_int = 65536;
    var fixed_alloc_buffer: [fixed_alloc_buffer_size]u8 align(32) = undefined;
    var AllocatorBackend = try zalloc.StackArenaAllocator(fixed_alloc_buffer_size, 32).init(&fixed_alloc_buffer, .{ .poison_memory = true });
    const allocator = AllocatorBackend.allocator();
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    defer init.arena.allocator().free(args);
    if (args.len < 3) {
        @panic("Please provide a string and pattern!");
    }

    var stdout_buffer: [1024]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    const stdout = &stdout_writer.interface;
    // Basic test of printing an externed type.
    // const TestType = zregex.type_reflection.ExternedStruct(zregex.core_types.ast_types.ASTNode);
    // comptime var item: TestType = undefined;
    // comptime {
    //     const comptime_buffer_size: comptime_int = 65536;
    //     var comptime_buffer: [comptime_buffer_size]u8 align(32) = undefined;
    //     var ComptimeAllocatorBackend = try zalloc.StackArenaAllocator(comptime_buffer_size, 32).init(&comptime_buffer, .{ .poison_memory = true });
    //     const ct_allocator = ComptimeAllocatorBackend.allocator();
    //     var test_arr = try ct_allocator.alloc(TestType, 1);
    //     var atom_arr: [1]zregex.core_types.ast_types.AtomNode = .{
    //         .{.inverted = false, .atom = .digit}
    //     };
    //     const thing: zregex.core_types.ast_types.ASTNode = .{ .class = .{ .negated = false, .items = &atom_arr } };
    //     test_arr[0] = zregex.type_reflection.toExternData(thing);
    //     item = test_arr[0];
    //     item = item;
    // }
    //
    // try zregex.type_reflection.printType(stdout, TestType);
    // try stdout.print("{any}\n", .{item.union_data.class});
    // try stdout.flush();
    
    const string_to_match = args[2];
    const pattern = "\\w+"; // compile-time test.
    try stdout.print("Using allocator type {s}\n", .{@typeName(@TypeOf(allocator))});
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
    var my_match = try compiled_pattern.match(allocator, string_to_match);
    const end = std.Io.Clock.Timestamp.now(init.io, .awake);
    defer {
        if (my_match) |_| {
            my_match.?.deinit();
        }
    }
    zregex.printTestMatch(stdout, my_match);
    zregex.printMatch(stdout, my_match);
    try stdout.print("Match time: {d} ms\n", .{@as(f128, start.durationTo(end).raw.toNanoseconds()) / 1000000.0});
    try stdout.flush(); // Don't forget to flush!
}
