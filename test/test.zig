const std = @import("std");
const zregex = @import("zregex");
const test_options = @import("test_options");
const file_scan = @import("corpus_scan.zig");
const core_types = zregex.core_types;

pub fn is_ascii_string_printable(string: []const u8) bool {
    for (string) |char| {
        if ((!std.ascii.isPrint(char)) or char == '\x00') {
            return false;
        }
    }
    return true;
}

test "abc" {
    var val = try zregex.compile(std.testing.allocator, "abc");
    defer val.deinit();
}

test "parser" { 
    const t = struct {
        var data: [test_options.fuzzlen]u8 = undefined;
        fn fuzzFn(_: void, smith: *std.testing.Smith) !void {
            const len = smith.slice(&data);
            if (comptime test_options.fuzzoutfile) |filename| {
                const file = try std.Io.Dir.cwd().createFile(std.testing.io, filename, .{});
                var buf: [1000]u8 = @splat(0);
                var file_writer = file.writer(std.testing.io, &buf);
                var file_writer_int = &file_writer.interface;
                try file_writer_int.print("Pattern: \"{s}\"\n", .{ data[0..len] });
                try file_writer_int.flush();
                file.close(std.testing.io);
            }
            var item = zregex.compile(std.testing.allocator, data[0..len]) catch {
                return;
            }; // Compilation errors are OK, as long as they don't crash :)
            defer item.deinit();
        }
    };
    const corpus = try file_scan.readCorpusFromFile(std.testing.io, std.testing.allocator, "./test/unit_test_patterns.txt");
    defer corpus.deinit();
    try std.testing.fuzz({}, t.fuzzFn, .{
        .corpus = corpus.items,
    });
}

test "vm" {
    const t = struct {
        var data1: [test_options.fuzzlen]u8 = undefined;
        var data2: [test_options.fuzzlen]u8 = undefined;
        fn fuzzFn(_: void, smith: *std.testing.Smith) !void {
            const len1 = smith.slice(&data1);
            const len2 = smith.slice(&data2);
            if (comptime test_options.fuzzoutfile) |filename| {
                const file = try std.Io.Dir.cwd().createFile(std.testing.io, filename, .{});
                var buf: [1000]u8 = @splat(0);
                var file_writer = file.writer(std.testing.io, &buf);
                var file_writer_int = &file_writer.interface;
                try file_writer_int.print("Pattern: \"{s}\", String: \"{s}\"\n", .{ data1[0..len1], data2[0..len2] });
                try file_writer_int.flush();
                file.close(std.testing.io);
            }
            var item = zregex.compile(std.testing.allocator, data1[0..len1]) catch  {
                return;
            }; // Compilation errors are OK, as long as they don't crash :)
            defer item.deinit();
            var match = item.match(std.testing.allocator, data2[0..len2]) catch |err| {
                switch(err) {
                    core_types.ParsingError.NonAsciiString => {
                        return;
                    },
                    else => {
                        std.debug.print("Pattern (len {d}): \"{s}\"\n", .{len1, data1[0..len1]});
                        std.debug.print("Match string (len {d}): \"{s}\"\n", .{len2, data2[0..len2]});
                        std.debug.print("Bytecode:\n", .{});
                        zregex.printBytecode(zregex.printing.VirutalDebugIOStruct{}, item);
                        std.debug.print("Match error encountered: {s}\n", .{@errorName(err)});
                        return err;
                    },
                }
            };
            defer { 
                if(match) |*mat| mat.deinit();
            }
        }
    };
    const corpus = try file_scan.readCorpusFromFile(std.testing.io, std.testing.allocator, "./test/unit_test_patterns.txt");
    defer corpus.deinit();
    try std.testing.fuzz({}, t.fuzzFn, .{
        .corpus = corpus.items,   
    });
}

