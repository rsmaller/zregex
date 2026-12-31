//! # ASCII Assertion
//! zregex is an ascii only engine; this mini-module enforces that.
const std = @import("std");
const core_types = @import("core_types.zig");

/// Errors if a non-ASCII string is encountered at runtime.
pub fn assert_ascii_string(string: []const u8) !void {
    for (string) |char| {
        if (!std.ascii.isAscii(char)) {
            return core_types.ParsingError.NonAsciiString;
        }
    }
}


