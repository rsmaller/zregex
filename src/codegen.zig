//! # Code Generation
//! This module provides functions for emitting regular expression bytecode from an AST.
const std = @import("std");
const core_types = @import("core_types.zig");
const ast_types = @import("ast_types.zig");
const instruction_types = @import("instruction_types.zig");

// -------------------- Code Generation Types --------------------

const Label = struct {
    jmp: usize,
    id: ?usize,
};

// -------------------- Public Functions --------------------

pub fn emit(allocator: std.mem.Allocator, analyzed_ast: ast_types.AnalyzedAST) ![]instruction_types.Instruction {
    const ast = analyzed_ast.ast;
    const group_count = analyzed_ast.group_count;
    var labels = try std.ArrayList(Label).initCapacity(allocator, 8); // Array where each index is a label and the data stored there is where the label jumps to.
    defer labels.deinit(allocator);
    var fixups = try std.ArrayList(usize).initCapacity(allocator, 8); // Array of instruction indices that need their jumps filled out.
    defer fixups.deinit(allocator);
    var instructions: std.ArrayList(instruction_types.Instruction) = try std.ArrayList(instruction_types.Instruction).initCapacity(allocator, 8);
    defer instructions.deinit(allocator);
    var instruction_index: usize = 0;
    _ = try emitInstruction(allocator, &instructions, &fixups, .{ .permit_fixups = false }, .header_start, &instruction_index);

    if (analyzed_ast.prefix) |pref| {
        const dupe_pref = try allocator.dupe(u8, pref);
        _ = try emitInstruction(allocator, &instructions, &fixups, .{ .permit_fixups = false }, .{.auto_skip_str = dupe_pref}, &instruction_index);
    }
    _ = try emitInstruction(allocator, &instructions, &fixups, .{ .permit_fixups = false }, .{ .allocate_groups = .{ .size = group_count } }, &instruction_index); // always allocate array for match groups first.
    _ = try emitInstruction(allocator, &instructions, &fixups, .{ .permit_fixups = false }, .header_end, &instruction_index);
    _ = try emitInstruction(allocator, &instructions, &fixups, .{ .permit_fixups = false }, .{ .capture_start = 0 }, &instruction_index);
    try emitLabel(allocator, &labels, &instruction_index);
    try emitRecursive(allocator, &labels, &instructions, &fixups, ast, &analyzed_ast, &instruction_index, 0);
    _ = try emitInstruction(allocator, &instructions, &fixups, .{ .permit_fixups = false }, .{ .capture_end = 0 }, &instruction_index);
    _ = try emitInstruction(allocator, &instructions, &fixups, .{ .permit_fixups = false }, .end_match, &instruction_index);
    const result = try instructions.toOwnedSlice(allocator);
    try propagateFixups(fixups.items, labels.items, result);
    return result;
}

// -------------------- Internal Label Resolution Functions --------------------
/// Replaces JMP, SPLIT, and SUBROUTINE instruction label values with actual bytecode-pointing values.
fn propagateFixups(fixups: []usize, labels: []Label, instructions: []instruction_types.Instruction) !void {
    for (0..fixups.len) |i| {
        const current = fixups[i];
        switch (instructions[current]) {
            .split => {
                instructions[current].split.left = labels[instructions[current].split.left].jmp;
                instructions[current].split.right = labels[instructions[current].split.right].jmp;
            },
            .jmp => {
                instructions[current].jmp = labels[instructions[current].jmp].jmp;
            },
            .subroutine => |subrout| { // Subroutines can't resolve their labels immediately because they use a group ID pointer.
                var relevant_label: Label = undefined;
                var label_found = false;
                for (labels) |label| {
                    if (label.id) |grp_id| {
                        if (grp_id == subrout.jmp) {
                            label_found = true;
                            relevant_label = label;
                            break;
                        }
                    } 
                }
                instructions[current].subroutine.jmp = relevant_label.jmp + 1; // Skip past the CAP_START instruction.
            },
            else => {},
        }
    }
}

fn emitLabel(allocator: std.mem.Allocator, labels: *std.ArrayList(Label), instruction_ptr: *usize) !void { // Emits a jump reference label at the current instruction pointer.
    try labels.append(allocator, .{ .jmp = instruction_ptr.*, .id = null });
}

fn emitGroupLabel(allocator: std.mem.Allocator, labels: *std.ArrayList(Label), instruction_ptr: *usize, grp_id: usize) !void {
    try labels.append(allocator, .{ .jmp = instruction_ptr.*, .id = grp_id }); 
}

// -------------------- Internal Code Generation Functions --------------------

/// Generic function that emits a single instruction defined in instruction_types.zig.
fn emitInstruction(allocator: std.mem.Allocator, instructions: *std.ArrayList(instruction_types.Instruction), fixups: *std.ArrayList(usize), 
    permit_fixups: struct { permit_fixups: bool }, data: instruction_types.Instruction, index_ptr: *usize) !usize {
    try instructions.append(allocator, data);
    index_ptr.* += 1;
    if (permit_fixups.permit_fixups) {
        switch (data) {
            .jmp, .split, .subroutine => {
                try fixups.append(allocator, index_ptr.* - 1);
            },
            else => {}, // Exhaustive switch requirement.
        }
    }
    return index_ptr.* - 1;
}

/// Converts a leaf node in the AST to a matching instruction.
fn atomToInstruction(leaf: ast_types.AtomNode) !instruction_types.Instruction {
    var ret: instruction_types.Instruction = undefined;
    switch (leaf.atom) {
        .any => {
            ret = .match_any;
        },
        .line_start_anchor => {
            ret = .match_line_start_anchor;
        },
        .line_end_anchor => {
            ret = .match_line_end_anchor;
        },
        .global_start_anchor => {
            ret = .match_global_start_anchor;
        },
        .global_end_anchor => {
            ret = .match_global_end_anchor;
        },
        .loose_global_end_anchor => {
            ret = .match_loose_global_end_anchor;
        },
        .word_boundary => {
            ret = .match_word_boundary;
        },
        .true_literal => |character| {
            ret = .{ .match_true_literal = character };
        },
        .digit => {
            ret = .{ .match_digit = leaf.inverted };
        },
        .word => {
            ret = .{ .match_word = leaf.inverted };
        },
        .whitespace => {
            ret = .{ .match_whitespace = leaf.inverted };
        },
        .backref, .range => {
            return core_types.CodegenError.UnreachableBranch;
        },
    }
    return ret;
}

/// Traverses the AST in pre-order and emits corresponding instructions.
fn emitRecursive(allocator: std.mem.Allocator, labels: *std.ArrayList(Label), instructions: *std.ArrayList(instruction_types.Instruction), 
    fixups: *std.ArrayList(usize), ast: *ast_types.ASTNode, head_ptr: *const ast_types.AnalyzedAST, instruction_ptr: *usize, recursion_level: usize) !void {
    switch (ast.*) {
        .subroutine => |subrout| {
            switch (subrout.data) {
                .name => |name| {
                    const id = head_ptr.map.name_to_id_map.get(name) orelse return core_types.CodegenError.UnreachableBranch;
                    _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = true }, 
                        instruction_types.Instruction{ .subroutine = .{ .id = id, .jmp = id } }, instruction_ptr);     
                },
                .id => |id| {
                    _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = true }, 
                        instruction_types.Instruction{ .subroutine = .{ .id = id, .jmp = id } }, instruction_ptr);     
                },
            }
            // For non-recursive subroutine calls, possibly emit grouping instruction later.
        },
        .atom => |leaf| {
            switch (leaf.atom) {
                .backref => |ref| {
                    switch (ref) {
                        .id => |id| {
                            _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .{ .backref = id }, instruction_ptr);
                        },
                        .name => |name| {
                            const id = head_ptr.map.name_to_id_map.get(name) orelse return core_types.CodegenError.UnreachableBranch;
                            _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .{ .backref = id, }, instruction_ptr);
                        }
                    }
                },
                else => {
                    _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, try atomToInstruction(leaf), instruction_ptr);
                },
            }
        },
        .repetition => |rep| {
            const rep_start_index = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .{ .repeat_start = .{ .min = rep.reps.min, .max = rep.reps.max, .mode = rep.rep_type, .escape_jmp_index = 0 } }, instruction_ptr);
            try emitRecursive(allocator, labels, instructions, fixups, rep.child, head_ptr, instruction_ptr, recursion_level + 1);
            const rep_end_index = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .{ .repeat_end = rep_start_index + 1 }, instruction_ptr); // *ast_types.ASTNode_end must just jump past the repeat_start instruction, to the next one, which may or may not be the repeat_end instruction itself.
            instructions.items[rep_start_index].repeat_start.escape_jmp_index = rep_end_index + 1; // for possessive matching frames to escape repetition when backtracking is attempted in range.
            try emitLabel(allocator, labels, instruction_ptr);
        },
        .alternation => |alt| {
            var jmp_instructions_indices = try std.ArrayList(usize).initCapacity(allocator, 2);
            defer jmp_instructions_indices.deinit(allocator);
            for (0..alt.parts.len - 1) |i| {
                try emitLabel(allocator, labels, instruction_ptr);
                const split_index = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = true }, .{ .split = .{ .left = labels.items.len, .right = 0 } }, instruction_ptr); // Left of the split is the label right after it; replaced with bytecode index after fixup.
                try emitLabel(allocator, labels, instruction_ptr);
                try emitRecursive(allocator, labels, instructions, fixups, alt.parts[i], head_ptr, instruction_ptr, recursion_level + 1);
                try jmp_instructions_indices.append(allocator, try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .{ .jmp = 0 }, instruction_ptr));
                instructions.items[split_index].split.right = labels.items.len; // Right side of split is the label that will be generated after all labels/code are generated on the left side.
            }
            try emitLabel(allocator, labels, instruction_ptr);
            try emitRecursive(allocator, labels, instructions, fixups, alt.parts[alt.parts.len - 1], head_ptr, instruction_ptr, recursion_level + 1);
            try jmp_instructions_indices.append(allocator, try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .{ .jmp = 0 }, instruction_ptr));
            for (0..jmp_instructions_indices.items.len) |i| {
                instructions.items[jmp_instructions_indices.items[i]].jmp = instructions.items.len; // Have every alternation jump to the end when complete; calculated without a fixup and therefore does not use a label pointer.
            }
        },
        .group => |grp| {
            switch (grp.type) {
                .capturing => {
                    if (grp.id) |id| {
                        try emitGroupLabel(allocator, labels, instruction_ptr, id); // Label at the start of the group. Subroutines use this to jump to on-call.
                        _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .{ .capture_start = id }, instruction_ptr);
                        try emitRecursive(allocator, labels, instructions, fixups, grp.expr, head_ptr, instruction_ptr, recursion_level + 1);
                        try emitLabel(allocator, labels, instruction_ptr);
                        _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .{ .capture_end = id }, instruction_ptr);
                    } else {
                        return core_types.CodegenError.UnreachableBranch;
                    }
                },
                .non_capturing => |grp_type| {
                    switch (grp_type) {
                        .atomic => {
                            try emitLabel(allocator, labels, instruction_ptr);
                            _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .atomic_start, instruction_ptr);
                            try emitRecursive(allocator, labels, instructions, fixups, grp.expr, head_ptr, instruction_ptr, recursion_level + 1);
                            try emitLabel(allocator, labels, instruction_ptr);
                            _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .atomic_end, instruction_ptr);
                        },
                        .generic => {
                            try emitRecursive(allocator, labels, instructions, fixups, grp.expr, head_ptr, instruction_ptr, recursion_level + 1);
                        },
                        .lookahead => {
                            if (grp.negated) {
                                try emitLabel(allocator, labels, instruction_ptr);
                                const start_index = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .{ .neg_lookahead_start = 0 }, instruction_ptr);
                                try emitRecursive(allocator, labels, instructions, fixups, grp.expr, head_ptr, instruction_ptr, recursion_level + 1);
                                try emitLabel(allocator, labels, instruction_ptr);
                                const end_index = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .neg_lookahead_end, instruction_ptr);
                                instructions.items[start_index].neg_lookahead_start = end_index;
                            } else {
                                try emitLabel(allocator, labels, instruction_ptr);
                                _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .lookahead_start, instruction_ptr);
                                try emitRecursive(allocator, labels, instructions, fixups, grp.expr, head_ptr, instruction_ptr, recursion_level + 1);
                                try emitLabel(allocator, labels, instruction_ptr);
                                _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .lookahead_end, instruction_ptr);
                            }
                        },
                        .lookbehind => |look| {
                            if (grp.negated) {
                                try emitLabel(allocator, labels, instruction_ptr);
                                const start_index = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .{ .neg_lookbehind_start = .{ .len = look, .jmp_index = 0 } }, instruction_ptr);
                                try emitRecursive(allocator, labels, instructions, fixups, grp.expr, head_ptr, instruction_ptr, recursion_level + 1);
                                try emitLabel(allocator, labels, instruction_ptr);
                                const end_index = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .neg_lookbehind_end, instruction_ptr);
                                instructions.items[start_index].neg_lookbehind_start.jmp_index = end_index;
                            } else {
                                try emitLabel(allocator, labels, instruction_ptr);
                                _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .{ .lookbehind_start = look }, instruction_ptr);
                                try emitRecursive(allocator, labels, instructions, fixups, grp.expr, head_ptr, instruction_ptr, recursion_level + 1);
                                try emitLabel(allocator, labels, instruction_ptr);
                                _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .lookbehind_end, instruction_ptr);
                            }
                        },
                    }
                },
            }
        },
        .concatenation => |concat| {
            for (0..concat.parts.len) |i| {
                try emitRecursive(allocator, labels, instructions, fixups, concat.parts[i], head_ptr, instruction_ptr, recursion_level + 1);
            }
        },
        .class => |class_item| {
            const DIGIT_MASK: u256 = ((2 << 10) - 1) << '0';
            const ALPHANUM_MASK: u256 = ((2 << 26) - 1) << 'a' | ((2 << 26) - 1) << 'A' | 1 << '_' | DIGIT_MASK;
            const WHITESPACE_MASK: u256 = 1 << ' ' | 1 << '\n' | 1 << '\t';
            var accepted_chars: u256 = 0;
            for (0..class_item.items.len) |i| { // Encode each item into the bitmask.
                var mask_change_val: u256 = undefined;
                switch (class_item.items[i].atom) {
                    .true_literal => |gen| {
                        mask_change_val = @as(u256, 1) << gen;
                    },
                    .digit => {
                        mask_change_val = DIGIT_MASK;
                    },
                    .word => {
                        mask_change_val = ALPHANUM_MASK;
                    },
                    .word_boundary, .line_start_anchor, .line_end_anchor, .global_start_anchor, .global_end_anchor, 
                    .loose_global_end_anchor, .any, .backref => {
                        return core_types.CodegenError.UnreachableBranch;
                    },
                    .whitespace => {
                        mask_change_val = WHITESPACE_MASK;
                    },
                    .range => |range| {
                        mask_change_val = ((@as(u256, 2) << (range.character_max - range.character_min)) - 1) << range.character_min;
                    },
                }
                if (class_item.items[i].inverted) {
                    mask_change_val = ~mask_change_val;
                }
                accepted_chars |= mask_change_val;
            }
            if (class_item.negated) {
                accepted_chars = ~accepted_chars;
            }
            _ = try emitInstruction(allocator, instructions, fixups, .{ .permit_fixups = false }, .{ .class = accepted_chars }, instruction_ptr);
        },
        .epsilon, .failed_parse => {},
    }
}
