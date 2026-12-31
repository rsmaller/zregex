//! # Printing
//! This module handles the printing and formatting of internal data types the zregex compiler 
//! and VM emit.
const std = @import("std");
const type_reflection = @import("type_reflection.zig");
const analyzer = @import("analyzer.zig");
const core_types = @import("core_types.zig");
const ast_types = @import("ast_types.zig");
const instruction_types = @import("instruction_types.zig");
const generic_data_structure_types = @import("generic_data_structure_types.zig");
const Stack = generic_data_structure_types.Stack;

/// Namespace error absorption for brevity, since it is called so much.
const absorbError = type_reflection.absorbError;

// -------------------- Public Types --------------------

/// A fake IO handle that has print() and flush() to debug print.
pub const VirutalDebugIOStruct = struct {
    pub fn print(comptime fmt: []const u8, args: anytype) !void {
        std.debug.print(fmt, args);
    }
    pub fn flush() !void {}
};

/// C-compatible type for specifying print options for an AST.
pub const ASTPrintOptions = extern struct {
    show_match_width: bool = false,
};

// -------------------- Public Functions --------------------

/// Prints a name map testing of a match object.
pub fn printTestMatch(out_interface: anytype, match: ?core_types.Match) void {
    if (match) |_| {} else {
        absorbError(out_interface.print("<NULL>\n", .{}) );
        return;
    }
    const match_str = match.?.nameIndex("test");
    if (match_str) |str| {
        absorbError(out_interface.print("Testing match name \"test\": \"{s}\"\n", .{str}));
    } else {
        absorbError(out_interface.print("Testing match name \"test\": <NULL>\n", .{}));
    }
    const match_id_container = match.?.pattern_ptr.nameToId("test");
    if (match_id_container) |id| {
        absorbError(out_interface.print("Testing id fetch from name \"test\": {d}\n", .{id}));
    } else {
        absorbError(out_interface.print("Testing id fetch from name \"test\": <NULL>\n", .{}));
    }
}

/// Prints the entire contents of a match returned by the VM.
pub fn printMatch(out_interface: anytype, match: ?core_types.Match) void {
    if (match) |_| {} else {
        absorbError(out_interface.print("<NULL>\n", .{}) );
        return;
    }
    for (match.?.groups, 0..) |item, id| {
        absorbError(out_interface.print("Group {d}", .{id}));
        if (match.?.pattern_ptr.idToName(id)) |name| {
            absorbError(out_interface.print(" <{s}>", .{name}));
        }
        absorbError(out_interface.print(": ", .{}));
        if (item) |non_null_item| {
            absorbError(out_interface.print("\"{s}\"\n", .{non_null_item}));
        } else {
            absorbError(out_interface.print("<NULL>\n", .{}));
        }
    }
}

/// Prints out a pattern's bytecode using Zig's formatting interface.
pub fn printBytecode(out_interface: anytype, pattern: core_types.Pattern) void {
    const bytecode: []instruction_types.Instruction = pattern.bytecode;
    for (0..bytecode.len) |i| {
        absorbError(out_interface.print("{d}:\t", .{i}));
        switch (bytecode[i]) {
            .header_start => {
                absorbError(out_interface.print("HEADER_START\n", .{}));
            },
            .header_end => {
                absorbError(out_interface.print("HEADER_END\n", .{}));
            },
            .allocate_groups => |alloc| {
                absorbError(out_interface.print("ALLOC_GROUPS({d})\n", .{alloc.size}));
            },
            .auto_skip_str => |str| {
                absorbError(out_interface.print("AUTO_SKIP_STRING({s})\n", .{str}));
            },
            .split => |spl| {
                absorbError(out_interface.print("SPLIT({d}, {d})\n", .{ spl.left, spl.right }));
            },
            .jmp => |jmp| {
                absorbError(out_interface.print("JMP({d})\n", .{jmp}));
            },
            .repeat_start => |rep| {
                switch (rep.max) {
                    .bounded => {
                        absorbError(out_interface.print("REP_START(min={d}, max={d}, esc={d}, {s})\n", .{ rep.min, rep.max.bounded, rep.escape_jmp_index, @tagName(rep.mode) }));
                    },
                    .unbounded => {
                        absorbError(out_interface.print("REP_START(min={d}, max=inf, esc={d}, {s})\n", .{ rep.min, rep.escape_jmp_index, @tagName(rep.mode) }));
                    },
                }
            },
            .repeat_end => |rep_end| {
                absorbError(out_interface.print("REP_END(jmp={d})\n", .{rep_end}));
            },
            .class => |class_binary| {
                absorbError(out_interface.print("CLASS(", .{}));
                printClassSet(out_interface, class_binary);
                // printBinary(out_interface, class_binary, .{ .show_leading_zeroes = false });
                absorbError(out_interface.print(")\n", .{}));
            },
            .end_match => {
                absorbError(out_interface.print("MATCH\n", .{}));
            },
            .match_true_literal => |lit| {
                printLiteralInstruction(out_interface, lit) catch |err| {
                    std.debug.print("Error encountered in zregex: {s}\n", .{@errorName(err)});
                };
            },
            .match_digit => |negated| {
                absorbError(out_interface.print("MATCH_DIGIT(negated={})\n", .{negated}));

            },
            .match_whitespace => |negated| {
                absorbError(out_interface.print("MATCH_WHITESPACE(negated={})\n", .{negated}));

            },
            .match_word => |negated| {
                absorbError(out_interface.print("MATCH_WORD(negated={})\n", .{negated}));

            },
            .match_any => {
                absorbError(out_interface.print("MATCH_ANY\n", .{}));

            },
            .match_line_end_anchor => {
                absorbError(out_interface.print("MATCH_LINE_END_ANCHOR\n", .{}));

            },
            .match_line_start_anchor => {
                absorbError(out_interface.print("MATCH_LINE_START_ANCHOR\n", .{}));

            },
            .match_global_end_anchor => {
                absorbError(out_interface.print("MATCH_GLOBAL_END_ANCHOR\n", .{}));

            },
            .match_global_start_anchor => {
                absorbError(out_interface.print("MATCH_GLOBAL_START_ANCHOR\n", .{}));
            },
            .match_loose_global_end_anchor => {
                absorbError(out_interface.print("MATCH_LOOSE_GLOBAL_END_ANCHOR\n", .{}));
            },
            .match_word_boundary => {
                absorbError(out_interface.print("MATCH_WORD_BOUNDARY\n", .{}));

            },
            .capture_start => |cap| {
                absorbError(out_interface.print("CAP_START(id={d})\n", .{cap}));
            },
            .capture_end => |cap| {
                absorbError(out_interface.print("CAP_END(id={d})\n", .{cap}));
            },
            .atomic_start => {
                absorbError(out_interface.print("ATOMIC_START\n", .{}));
            },
            .atomic_end => {
                absorbError(out_interface.print("ATOMIC_END\n", .{}));
            },
            .lookahead_start => {
                absorbError(out_interface.print("LOOKAHEAD_START\n", .{}));
            },
            .lookahead_end => {
                absorbError(out_interface.print("LOOKAHEAD_END\n", .{}));
            },
            .lookbehind_start => |len| {
                absorbError(out_interface.print("LOOKBEHIND_START(len={d})\n", .{len}));
            },
            .lookbehind_end => {
                absorbError(out_interface.print("LOOKBEHIND_END\n", .{}));
            },
            .neg_lookahead_start => |jmp| {
                absorbError(out_interface.print("NEG_LOOKAHEAD_START(jmp={d})\n", .{jmp}));
            },
            .neg_lookahead_end => {
                absorbError(out_interface.print("NEG_LOOKAHEAD_END\n", .{}));
            },
            .neg_lookbehind_start => |neg_lookbehind| {
                absorbError(out_interface.print("NEG_LOOKBEHIND_START(len={d}, jmp={d})\n", .{ neg_lookbehind.len, neg_lookbehind.jmp_index }));
            },
            .neg_lookbehind_end => {
                absorbError(out_interface.print("NEG_LOOKBEHIND_END\n", .{}));
            },
            .backref => |id| {
                absorbError(out_interface.print("BACKREF(id={d})\n", .{id}));
            },
            .subroutine => |subrout| {
                absorbError(out_interface.print("SUBROUTINE(jmp={d}, id={d})\n", .{subrout.jmp, subrout.id}));
            }
        }
    }
}

/// Prints the characters a class will match against in set notation.
pub fn printClassSet(out_interface: anytype, class: u256) void {
    var i: u9 = 0; // When largest order bit in class is set, a u8 would overflow
                   // after the last iteration, which means the overflowed value is never 
                   // printed anyway; this prevents that without bounds checking.
    var class_cursor = class;
    absorbError(out_interface.print("{{", .{}));
    while (class_cursor != 0) {
        defer {
            i += 1;
            class_cursor >>= 1;
        }
        if (class_cursor & 1 == 0) {
            continue;
        } else if (std.ascii.isPrint(@as(u8, @truncate(i)))) {
            absorbError(out_interface.print("'{c}'", .{@as(u8, @truncate(i))}));
            break;
        } else {
            absorbError(out_interface.print("'\\{d}'", .{@as(u8, @truncate(i))}));
            break;
        }
    }
    while (class_cursor != 0) {
        defer {
            i += 1;
            class_cursor >>= 1;
        }
        if (class_cursor & 1 == 0) {
            continue;
        } else if (std.ascii.isPrint(@as(u8, @truncate(i)))) {
            absorbError(out_interface.print(", '{c}'", .{@as(u8, @truncate(i))}));
        } else {
            absorbError(out_interface.print(", '\\{d}'", .{@as(u8, @truncate(i))}));
        }
    }
    absorbError(out_interface.print("}}", .{}));
}

/// Prints a pattern's AST using Zig formatters and printing options exposed through the core_types module.
pub fn printAST(out_interface: anytype, pattern: core_types.Pattern, options: ASTPrintOptions) void {
    if (pattern.ast) |ast| {
        absorbError(printASTRecursive(out_interface, ast.ast, ast.map, ast.group_ast_stack, options, 0)); 
    } else {
        absorbError(out_interface.print("<Null AST>\n", .{}));
    }
}

/// Prints the entire contents of a name <-> ID map.
pub fn printNameMap(out_interface: anytype, pattern: core_types.Pattern) void {
    const map = pattern.map;
    var iter = map.name_to_id_map.keyIterator();
    while (true) {
        const item = iter.next();
        if (item) |non_null_item| {
            absorbError(out_interface.print("{s} -> {d}\n", .{non_null_item.*, map.name_to_id_map.get(non_null_item.*).?}));
        }
        else { break; }
    }
}

// -------------------- Internal Functions --------------------

/// Prints out any integer type's binary value using Zig's formatters.
fn printBinary(out_interface: anytype, binval: anytype, options: struct { show_leading_zeroes: bool = false }) void { // Accepts an integer and prints out its binary with the respective width.
    const T = @TypeOf(binval);
    const info = @typeInfo(T);
    const bitlength = @sizeOf(T) * 8;
    var digit_arr: [bitlength]u1 = @splat(0);
    switch (info) {
        .int => {
            var digit_arr_index: usize = @as(usize, bitlength) - 1;
            var next: T = binval;
            while (digit_arr_index > 0 and next > 0) {
                digit_arr[digit_arr_index] = @as(u1, @truncate(next & 1));
                digit_arr_index -= 1;
                next >>= 1;
            }
            digit_arr[0] = @as(u1, @truncate(next & 1));
            const filled_data: usize = bitlength - digit_arr_index;
            if (options.show_leading_zeroes) {
                for (0..digit_arr.len) |i| {
                    absorbError(out_interface.print("{d}", .{digit_arr[i]}));
                }
            } else {
                for (digit_arr.len - filled_data + 1..digit_arr.len) |i| {
                    absorbError(out_interface.print("{d}", .{digit_arr[i]}));
                }
            }
        },
        else => {
            @compileError("Invalid type " ++ @typeName(T) ++ " passed to printBinary()");
        },
    }
}

/// Prints an AST using pre-order traversal.
fn printASTRecursive(out_interface: anytype, ast: *ast_types.ASTNode, mapping: core_types.NameIDMap, 
    group_id_stack: Stack(*ast_types.ASTNode), options: ASTPrintOptions, recursion_level: usize) !void {
    for (0..recursion_level) |_| {
        try out_interface.print("\t", .{});
    }
    if (options.show_match_width) {
        const len = analyzer.matchRequirementRange(ast, mapping, group_id_stack);
        if (len) |non_error_len| {
            switch (non_error_len.max) {
                .bounded => {
                    try out_interface.print("[Requisite match width is {d} - {d}] -> ", .{ non_error_len.min, non_error_len.max.bounded });
                },
                .unbounded => {
                    try out_interface.print("[Requisite match width is {d} - inf] -> ", .{non_error_len.min});
                },
            }
        } else |err| {
            switch (err) {
                error.UnknownLength => {
                    try out_interface.print("[Requisite match width is UNKNOWN] -> ", .{});
                },
                else => {
                    return err;
                }
            }
        }
    }
    switch (ast.*) {
        .subroutine => |subrout| {
            try out_interface.print("SUBROUTINE(", .{});
            switch (subrout.data) {
                .name => |name| {
                    try out_interface.print("name = {s}, ", .{ name });
                },
                .id => |id| {
                    try out_interface.print("id = {}, ", .{ id });
                },
            }
            try out_interface.print("recursive = {})\n", .{ subrout.recursive });
        },
        .atom => |leaf| {
            try printAtom(out_interface, leaf);
        },
        .repetition => |rep| {
            switch (rep.reps.max) {
                .bounded => {
                    try out_interface.print("REPETITION(min = {}, max = {}, type = {s})\n", .{ rep.reps.min, rep.reps.max.bounded, @tagName(rep.rep_type) });
                },
                .unbounded => {
                    try out_interface.print("REPETITION(min = {}, max = inf, type = {s})\n", .{ rep.reps.min, @tagName(rep.rep_type) });
                },
            }
            try printASTRecursive(out_interface, rep.child, mapping, group_id_stack, options, recursion_level + 1);
        },
        .alternation => |alt| {
            try out_interface.print("ALTERNATION()\n", .{});
            for (0..alt.parts.len) |i| {
                try printASTRecursive(out_interface, alt.parts[i], mapping, group_id_stack, options, recursion_level + 1);
            }
        },
        .group => |grp| {
            try out_interface.print("GROUP(id = {?}, name = {?s}, type = {s}.", .{ grp.id, grp.name, @tagName(grp.type) });
            switch (grp.type) {
                .capturing => {
                    try out_interface.print("{s}, ", .{@tagName(grp.type.capturing)});
                },
                .non_capturing => {
                    try out_interface.print("{s}, ", .{@tagName(grp.type.non_capturing)});
                },
            }
            try out_interface.print("negated = {})\n", .{grp.negated});
            try printASTRecursive(out_interface, grp.expr, mapping, group_id_stack, options, recursion_level + 1);
        },
        .concatenation => |concat| {
            try out_interface.print("CONCATENATION()\n", .{});
            for (0..concat.parts.len) |i| {
                try printASTRecursive(out_interface, concat.parts[i], mapping, group_id_stack, options, recursion_level + 1);
            }
        },
        .class => |class_item| {
            try out_interface.print("CLASS(negated = {})\n", .{class_item.negated});
            for (0..class_item.items.len) |i| {
                for (0..recursion_level + 1) |_| {
                    try out_interface.print("\t", .{});
                }
                try printAtom(out_interface, class_item.items[i]);
            }
        },
        .epsilon => {
            try out_interface.print("EPSILON()\n", .{});
        },
        .failed_parse => {
            try out_interface.print("FAILED_PARSE()\n", .{});
        },
    }
}

/// Prints a character or its escape sequence.
fn printLiteralInstruction(out_interface: anytype, instruction: u8) !void {
        var buf: [2]u8 = undefined;
        var buf_len: usize = 2; // Only here to prevent writing of null character; this can cause weirdness in output redirection and across ABIs.
        if (instruction == '\n') {
            buf[0] = '\\';
            buf[1] = 'n';
        } else if (instruction == '\t') {
            buf[0] = '\\';
            buf[1] = 't';
        } else if (instruction == '\r') {
            buf[0] = '\\';
            buf[1] = 'r';
        } else {
            buf[0] = instruction;
            buf[1] = 0;
            buf_len = 1;
        }
        try out_interface.print("LITERAL(char = {s})\n", .{buf[0..buf_len]});
}

/// Prints an atom AST node.
fn printAtom(out_interface: anytype, leaf: ast_types.AtomNode) !void {
    switch (leaf.atom) {
        .true_literal => |gen_leaf| {
            var buf: [2]u8 = undefined;
            var buf_len: usize = 2;
            if (gen_leaf == '\n') {
                buf[0] = '\\';
                buf[1] = 'n';
            } else if (gen_leaf == '\t') {
                buf[0] = '\\';
                buf[1] = 't';
            } else if (gen_leaf == '\r') {
                buf[0] = '\\';
                buf[1] = 'r';
            } else {
                buf[0] = gen_leaf;
                buf[1] = 0;
                buf_len = 1;
            }
            try out_interface.print("LITERAL(char = {s})\n", .{buf[0..buf_len]});
        },
        .range => |range| {
            var buf: [2]u8 = undefined;
            var buf2: [2]u8 = undefined;
            if (range.character_min == '\n') {
                buf[0] = '\\';
                buf[1] = 'n';
            } else if (range.character_min == '\t') {
                buf[0] = '\\';
                buf[1] = 't';
            } else if (range.character_min == '\r') {
                buf[0] = '\\';
                buf[1] = 'r';
            } else {
                buf[0] = range.character_min;
                buf[1] = 0;
            }
            if (range.character_max == '\n') {
                buf2[0] = '\\';
                buf2[1] = 'n';
            } else if (range.character_max == '\t') {
                buf2[0] = '\\';
                buf2[1] = 't';
            } else if (range.character_max == '\r') {
                buf2[0] = '\\';
                buf2[1] = 'r';
            } else {
                buf2[0] = range.character_max;
                buf2[1] = 0;
            }
            try out_interface.print("RANGE(min = {s}, max = {s})\n", .{ buf, buf2 });
        },
        .backref => |ref| {
            switch (ref) {
                .name => |name| {
                    try out_interface.print("BACKREF(name = {s})\n", .{ name });
                },
                .id => |id| {
                    try out_interface.print("BACKREF(id = {d})\n", .{ id });
                }
            }
        },
        else => {
            try out_interface.print("LITERAL(item = {s}, negated = {})\n", .{ @tagName(leaf.atom), leaf.inverted });
        },
    }
}

