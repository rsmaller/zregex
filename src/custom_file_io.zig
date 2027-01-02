//! # ZRegex Cross-ABI I/O
//! A small IO wrapper file for opening files and reading files into a buffer for the VM to use.
const std = @import("std");

/// Custom API that handles absolute versus relative file paths.
pub fn genericFileOpen(io: std.Io, filename: []const u8) !std.Io.File {
    var file: std.Io.File = undefined;
    if (std.fs.path.isAbsolute(filename)) {
        file = try std.Io.Dir.openFileAbsolute(io, filename, .{ .mode = .read_only, });
    } else {
        file = try std.Io.Dir.cwd().openFile(io, filename, .{ .mode = .read_only, });
    }
    return file;
}

/// Reads an entire file into a heap buffer. Warning: this is not designed for huge files!
pub fn readFileBuf(allocator: std.mem.Allocator, io: std.Io, filename: []const u8) ![]const u8 {
    var file = genericFileOpen(io, filename);
    const file_len = try file.length(io);
    var reader_buf = try allocator.alloc(u8, file_len);
    defer allocator.free(reader_buf);
    @memset(reader_buf[0..], 0);
    var file_reader_internal = file.reader(io, reader_buf);
    var file_reader = &file_reader_internal.interface;
    return try file_reader.readAllocAll(allocator, file_len);
}
