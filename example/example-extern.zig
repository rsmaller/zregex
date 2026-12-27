const std = @import("std");
const zregex = @import("zregex");
const zalloc = @import("zalloc");
const type_reflection = zregex.type_reflection;
const ast_types = zregex.core_types.ast_types;

pub fn main(init: std.process.Init) !void {
    // const fixed_alloc_buffer_size: comptime_int = 65536;
    // var fixed_alloc_buffer: [fixed_alloc_buffer_size]u8 align(32) = undefined;
    // var AllocatorBackend = try zalloc.StackArenaAllocator(fixed_alloc_buffer_size, 32).init(&fixed_alloc_buffer, .{ .poison_memory = true });
    // const allocator = AllocatorBackend.allocator();
    var stdout_buffer: [1024]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    const stdout = &stdout_writer.interface;
    // Basic test of printing an externed type.
    const TestType = zregex.type_reflection.ExternedStruct(zregex.core_types.ast_types.ASTNode);
    comptime var item: TestType = undefined;
    comptime {
        const comptime_buffer_size: comptime_int = 65536;
        var comptime_buffer: [comptime_buffer_size]u8 align(32) = undefined;
        var ComptimeAllocatorBackend = try zalloc.StackArenaAllocator(comptime_buffer_size, 32).init(&comptime_buffer, .{ .poison_memory = true });
        const ct_allocator = ComptimeAllocatorBackend.allocator();
        var test_arr = try ct_allocator.alloc(TestType, 1);
        var atom_arr: [1]ast_types.AtomNode = .{
            .{.inverted = false, .atom = .digit}
        };
        const thing: ast_types.ASTNode = .{ .class = .{ .negated = false, .items = &atom_arr } };
        test_arr[0] = type_reflection.toExternData(thing);
        item = test_arr[0];
        item = item;
    }

    try zregex.type_reflection.printType(stdout, TestType);
    try stdout.print("{any}\n", .{item.union_data.class});
    try stdout.flush();
}
