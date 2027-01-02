//! # Analyzer
//! Module that performs syntax tree analysis and semantic optimization.
const std = @import("std");
const ast_types = @import("ast_types.zig");
const core_types = @import("core_types.zig");
const repetition_types = @import("repetition_types.zig");
const type_reflection = @import("type_reflection.zig");
const zregex_build_options = @import("zregex_build_options");
const generic_data_structure_types = @import("generic_data_structure_types.zig");
const Stack = generic_data_structure_types.Stack;

// -------------------- Build Options --------------------
const ast_optimization_unroll: usize = if (zregex_build_options.repunroll) |rep| rep else 8;

// -------------------- Public Functions --------------------

/// Generic lib-facing function that analyzes an AST and returns a decorated version of that AST.
pub fn analyze(allocator: std.mem.Allocator, ast: *ast_types.ASTNode) !ast_types.AnalyzedAST {
    var current_grp_id: usize = 1;
    var group_ast_stack = try Stack(*ast_types.ASTNode).init(allocator); // Stack of group AST nodes with IDs; allows subroutines to determine if they are recursive and so on.
    try group_ast_stack.push(ast); // Index 0 must be the main match.
    errdefer group_ast_stack.deinit();
    try setASTGroupIDs(ast, &current_grp_id, &group_ast_stack);
    var mapping = try mapNames(allocator, ast);
    errdefer {
        mapping.id_to_name_map.deinit();
        core_types.destroyNameMap(allocator, &mapping.name_to_id_map); // name map owns name string allocations; therefore, it frees them.
    }
    try genericASTAnalyze(ast, mapping, group_ast_stack); // Analysis tree-walks split from trimming to simplify debugging; may be merged at a later date.
    var initial_grp_stack: Stack(usize) = try Stack(usize).init(allocator); // Callstack for recursion resolution.
    defer initial_grp_stack.deinit();
    try resolveASTRecursion(ast, mapping, initial_grp_stack, group_ast_stack, null);
    try trimASTGeneric(allocator, ast);
    try trimASTConcatenations(allocator, ast);
    try groupIDAnalyze(ast, current_grp_id, mapping);
    const prefix = try fetchPrefix(allocator, ast, mapping, group_ast_stack);
    return ast_types.AnalyzedAST{
        .ast = ast,
        .map = mapping,
        .prefix = prefix,
        .group_count = current_grp_id,
        .group_ast_stack = group_ast_stack,
        .allocator = allocator,
    };
}

/// Checks the width of characters that may be represented by an AST; it does NOT check how many characters the resulting 
/// bytecode will consume. Should only be used for analysis length assertions, like lookbehinds, or debug printing.
pub fn matchRequirementRange(ast: *const ast_types.ASTNode, mapping: core_types.NameIDMap, 
    group_id_stack: Stack(*ast_types.ASTNode)) !repetition_types.RepetitionRangeType {
    var result = repetition_types.RepetitionRangeType{ .min = 0, .max = .{ .bounded = 0 } };
    switch (ast.*) {
        .group => |grp| { // set ID, increment, and then recurse for group.
            return try matchRequirementRange(grp.expr, mapping, group_id_stack);
        }, // outside of group, just recurse.
        .alternation => |alt| {
            result = try matchRequirementRange(alt.parts[0], mapping, group_id_stack);
            for (alt.parts[1..]) |item| {
                result = alternationBound(result, try matchRequirementRange(item, mapping, group_id_stack));
            }
            return result;
        },
        .concatenation => |concat| {
            for (concat.parts) |item| {
                result = addBound(result, try matchRequirementRange(item, mapping, group_id_stack));
            }
            return result;
        },
        .repetition => |rep| {
            return timesBound(rep.reps, try matchRequirementRange(rep.child, mapping, group_id_stack));
        },
        .class => {
            return repetition_types.RepetitionRangeType{ .min = 1, .max = .{ .bounded = 1 } };
        },
        .atom => |leaf| {
            switch (leaf.atom) {
                .word_boundary, .line_start_anchor, .line_end_anchor => {
                    return repetition_types.RepetitionRangeType{ .min = 0, .max = .{ .bounded = 0 } };
                },
                .backref => {
                    return core_types.AnalysisError.UnknownLength;
                },
                else => {
                    return repetition_types.RepetitionRangeType{ .min = 1, .max = .{ .bounded = 1 } };
                },
            }
        },
        .subroutine => |subrout| {
            if (subrout.recursive) {
                return core_types.AnalysisError.UnknownLength;
            } else {
                return matchRequirementRange(try group_id_stack.fetchAtIndex(try subrout.id(mapping)), mapping, group_id_stack);
            }
        },
        .epsilon, .failed_parse => {
            return repetition_types.RepetitionRangeType{ .min = 0, .max = .{ .bounded = 0 } };
        },
    }
}

// -------------------- Internal Generic Analysis Functions --------------------

fn mapNames(allocator: std.mem.Allocator, ast: *ast_types.ASTNode) !core_types.NameIDMap {
    var name_to_id_map = std.StringHashMap(usize).init(allocator);
    errdefer core_types.destroyNameMap(allocator, &name_to_id_map);
    var id_to_name_map = std.AutoHashMap(usize, []const u8).init(allocator);
    errdefer id_to_name_map.deinit();
    try mapNamesRecursive(allocator, &name_to_id_map, &id_to_name_map, ast);
    return .{ .name_to_id_map = name_to_id_map, .id_to_name_map = id_to_name_map, .allocator = allocator, };
}

fn mapNamesRecursive(allocator: std.mem.Allocator, name_to_id_map: *std.StringHashMap(usize), id_to_name_map: *std.AutoHashMap(usize, []const u8), ast: *ast_types.ASTNode) !void {
    switch (ast.*) {
        .concatenation => |concat| {
            for (concat.parts) |part| {
                try mapNamesRecursive(allocator, name_to_id_map, id_to_name_map, part);
            }
        },
        .alternation => |alt| {
            for (alt.parts) |part| {
                try mapNamesRecursive(allocator, name_to_id_map, id_to_name_map, part);
            }
        },
        .group => |grp| {
            if (grp.name) |name| {
                if (grp.id) |id| {
                    const name_alloc = try allocator.dupe(u8, name); // Both hashmaps will share the same memory for keys/values.
                    errdefer allocator.free(name_alloc);
                    if (!(try name_to_id_map.getOrPut(name_alloc)).found_existing) {
                        try name_to_id_map.put(name_alloc, id);
                        try id_to_name_map.put(id, name_alloc);
                    } else {
                        return core_types.AnalysisError.DuplicateGroupName;
                    }
                } else {
                    return core_types.AnalysisError.NullGroupID;
                }
            }
            try mapNamesRecursive(allocator, name_to_id_map, id_to_name_map, grp.expr);
        },
        .repetition => |rep| {
            try mapNamesRecursive(allocator, name_to_id_map, id_to_name_map, rep.child);
        },
        .class, .failed_parse, .epsilon, .atom,.subroutine => {},
        // Does not use an else clause so the compiler errors when other cases that might need to be handled aren't.
    }
}

/// Recursively walks through the AST tree after group IDs are set to mark subroutines that are recursive for later analysis.
fn resolveASTRecursion(ast: *ast_types.ASTNode, mapping: core_types.NameIDMap, group_id_stack: Stack(usize), 
    group_ast_stack: Stack(*ast_types.ASTNode), search_id: ?usize) !void {
    var local_group_id_stack = try group_id_stack.dupe();
    defer local_group_id_stack.deinit();
    switch (ast.*) {
        .group => |grp| { // set ID, increment, and then recurse for group.
            if (grp.id) |id| {
                try local_group_id_stack.push(id);
            }
            try resolveASTRecursion(grp.expr, mapping, local_group_id_stack, group_ast_stack, search_id);
        }, // outside of group, just recurse.
        .alternation => |alt| {
            for (alt.parts) |item| {
                try resolveASTRecursion(item, mapping, local_group_id_stack, group_ast_stack, search_id);
            }
        },
        .concatenation => |concat| {
            for (concat.parts) |item| {
                try resolveASTRecursion(item, mapping, local_group_id_stack, group_ast_stack, search_id);
            }
        },
        .repetition => |rep| {
            try resolveASTRecursion(rep.child, mapping, local_group_id_stack, group_ast_stack, search_id);
        },
        .subroutine => |*subrout| {
            const id: usize = switch(subrout.data) {
                .id => |sw_id| sw_id,
                .name => |name| mapping.name_to_id_map.get(name) orelse return core_types.AnalysisError.NonExistentGroupName,
            };
            if (local_group_id_stack.hasItem()) {
                for (local_group_id_stack.data) |item| {
                    if (search_id) |id_recursion_check| {
                        if (id_recursion_check == item) {
                            subrout.recursive = true;
                        } else if (!subrout.recursive) {
                            try resolveASTRecursion(try group_ast_stack.fetchAtIndex(id), mapping, group_id_stack, group_ast_stack, id);
                        } 
                    } else {
                        try resolveASTRecursion(try group_ast_stack.fetchAtIndex(id), mapping, group_id_stack, group_ast_stack, id);
                    }
                }
            }
            return;
        },
        .class => {
            return;
        },
        else => {
            return;
        },
    }
}

/// Recursively walks through the AST tree and sets group IDs. Must be done in its own pass.
/// Outvals to an array of AST pointers; when the function is finished, they will point to 
/// the AST node representing the group.
fn setASTGroupIDs(ast: *ast_types.ASTNode, id: *usize, grp_ptrs: *Stack(*ast_types.ASTNode)) !void {
    switch (ast.*) {
        .group => |grp| { // set ID, increment, and then recurse for group.
            switch (grp.type) {
                .capturing => {
                    ast.group.id = id.*;
                    id.* += 1;
                    try grp_ptrs.push(ast);
                    try setASTGroupIDs(grp.expr, id, grp_ptrs);
                },
                .non_capturing => {
                    ast.group.id = null;
                    try setASTGroupIDs(grp.expr, id, grp_ptrs);
                }
            }
        }, // outside of group, just recurse.
        .alternation => |alt| {
            for (alt.parts) |item| {
                try setASTGroupIDs(item, id, grp_ptrs);
            }
        },
        .concatenation => |concat| {
            for (concat.parts) |item| {
                try setASTGroupIDs(item, id, grp_ptrs);
            }
        },
        .repetition => |rep| {
            try setASTGroupIDs(rep.child, id, grp_ptrs);
        },
        .class => {
            return;
        },
        else => {
            return;
        },
    }
}

/// Recursively walks through the AST tree and asserts semantic rules.
/// Also sets fixed-width lookbehind match lengths.
fn genericASTAnalyze(ast: *ast_types.ASTNode, mapping: core_types.NameIDMap, group_id_stack: Stack(*ast_types.ASTNode)) !void {
    switch (ast.*) {
        .group => |*grp| { // set ID, increment, and then recurse for group.
            switch (grp.type) {
                .capturing => {
                    try genericASTAnalyze(grp.expr, mapping, group_id_stack);
                },
                .non_capturing => |*non_capt| {
                    try genericASTAnalyze(grp.expr, mapping, group_id_stack);
                    switch (non_capt.*) {
                        .lookbehind => |*look| {
                            const len = matchRequirementRange(grp.expr, mapping, group_id_stack) catch {
                                return core_types.AnalysisError.VariableLookbehindLength;
                            };
                            switch (len.max) {
                                .unbounded => {
                                    return core_types.AnalysisError.VariableLookbehindLength;
                                },
                                .bounded => {
                                    if (len.max.bounded != len.min) {
                                        return core_types.AnalysisError.VariableLookbehindLength;
                                    }
                                },
                            }
                            look.* = len.min;
                        }, 
                        else => {},
                    }
                }
            }
        }, // outside of group, just recurse.
        .alternation => |alt| {
            for (alt.parts) |item| {
                try genericASTAnalyze(item, mapping, group_id_stack);
            }
        },
        .concatenation => |concat| {
            for (concat.parts) |item| {
                try genericASTAnalyze(item, mapping, group_id_stack);
            }
        },
        .repetition => |rep| {
            try assertRepetitionAllowance(rep.child);
            try genericASTAnalyze(rep.child, mapping, group_id_stack);
        },
        .class => {
            return;
        },
        else => {
            return;
        },
    }
}

/// Ensures that backreferences and subroutines reference valid groups.
fn groupIDAnalyze(ast: *ast_types.ASTNode, group_count: usize, name_map: core_types.NameIDMap) !void {
    switch (ast.*) {
        .group => |grp| { 
            try groupIDAnalyze(grp.expr, group_count, name_map);
        }, // outside of group, just recurse.
        .alternation => |alt| {
            for (alt.parts) |item| {
                try groupIDAnalyze(item, group_count, name_map);
            }
        },
        .concatenation => |concat| {
            for (concat.parts) |item| {
                try groupIDAnalyze(item, group_count, name_map);
            }
        },
        .repetition => |rep| {
            try groupIDAnalyze(rep.child, group_count, name_map);
        },
        .class => {
            return;
        },
        .atom => |atom| {
            switch(atom.atom) {
                .backref => |ref| {
                    switch (ref) {
                        .name => |name| {
                            if (!name_map.name_to_id_map.contains(name)) {
                                return core_types.AnalysisError.NonExistentGroupName;
                            }
                        },
                        .id => |id| {
                            if (id >= group_count) {
                                return core_types.AnalysisError.NonExistentGroupID;
                            }
                        }
                    }
                },
                else => {},
            } 
        },
        .subroutine => |subrout| {
            switch (subrout.data) {
                .id => |id| {
                    if (id >= group_count) {
                        return core_types.AnalysisError.NonExistentGroupID;
                    }
                },
                .name => |name| {
                    if (!name_map.name_to_id_map.contains(name)) {
                        return core_types.AnalysisError.NonExistentGroupName; // May not be possible to reach this branch.
                    }
                },
            }
        },
        else => {
            return;
        },
    }
}

/// Asserts that a given atom node is allowed to be inside a repetition.
fn assertRepetitionAllowance(atom: *ast_types.ASTNode) !void {
    switch (atom.*) { // Validate that node is allowed to be repeated.
        .group => {},
        .repetition, .epsilon => { // If *somehow* either of these happen, throw an error.
            return core_types.AnalysisError.InvalidRepetition;
        },
        .atom => |leaf| {
            switch (leaf.atom) {
                .line_end_anchor, .line_start_anchor, .word_boundary => {
                    return core_types.AnalysisError.InvalidRepetition;
                },
                else => {},
            }
        },
        else => {},
    }
}

// -------------------- Internal Match Length Resolution Functions --------------------

/// Check that two RepetitionRangeType instances are identical.
fn isEqualRepetitionRange(a: repetition_types.RepetitionRangeType, b: repetition_types.RepetitionRangeType) bool {
    return a.min == b.min and isEqualMaxBound(a.max, b.max);
}

/// Check that two RepetitionBoundType instances (that are the max in a RepetitionRangeType) are identical.
fn isEqualMaxBound(a: repetition_types.RepetitionBoundType, b: repetition_types.RepetitionBoundType) bool {
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    switch (a) {
        .bounded => {
            return a.bounded == b.bounded;
        },
        .unbounded => {
            return true;
        }
    }
}

/// Adds two ranges together for character range matching analysis.
fn addBound(a: repetition_types.RepetitionRangeType, b: repetition_types.RepetitionRangeType) repetition_types.RepetitionRangeType {
    var result = a;
    result.min += b.min;
    switch (a.max) {
        .unbounded => {
            return result;
        },
        else => {
            switch (b.max) {
                .unbounded => {
                    result.max = .unbounded;
                    return result;
                },
                .bounded => {
                    result.max.bounded += b.max.bounded;
                    return result;
                },
            }
        },
    }
}

/// Multiplies two ranges together for character range matching analysis.
fn timesBound(a: repetition_types.RepetitionRangeType, b: repetition_types.RepetitionRangeType) repetition_types.RepetitionRangeType {
    var result = a;
    result.min *= b.min;
    switch (a.max) {
        .unbounded => {
            return result;
        },
        else => {
            switch (b.max) {
                .unbounded => {
                    result.max = .unbounded;
                    return result;
                },
                else => {
                    result.max.bounded *= b.max.bounded;
                    return result;
                },
            }
        },
    }
}

/// Constructs an AST length range by grabbing the smallest and largest length assertion of two given alternations.
/// i.e. (a){0,5}|(abc+) matches 0-5 characters on the left side and 3-inf on the right, therefore matches 0-inf.
fn alternationBound(a: repetition_types.RepetitionRangeType, b: repetition_types.RepetitionRangeType) repetition_types.RepetitionRangeType {
    var result = a;
    if (a.min > b.min) {
        result.min = b.min;
    }
    switch (a.max) {
        .unbounded => {
            return result;
        },
        else => {
            switch (b.max) {
                .unbounded => {
                    result.max = .unbounded;
                    return result;
                },
                else => {
                    if (a.max.bounded < b.max.bounded) {
                        result.max.bounded = b.max.bounded;
                    }
                    return result;
                },
            }
        },
    }
}

// -------------------- Internal AST Simplification Functions --------------------

/// Makes a copy of an array of AST nodes without duplicates, in-order. Assumes that pointer elements are heap-allocated and single-pointers.
fn trimASTDuplicates(allocator: std.mem.Allocator, arr: []*ast_types.ASTNode) !@TypeOf(arr) {
    const T = @TypeOf(arr[0]);
    var list = try std.ArrayList(T).initCapacity(allocator, 1);
    errdefer list.deinit(allocator);
    var freed = try allocator.alloc(bool, arr.len);
    defer allocator.free(freed);
    @memset(freed, false);
    for (arr, 0..) |item, i| {
        if (freed[i]) continue;
        try list.append(allocator, item);
        for (i + 1..arr.len) |j| {
            if (freed[j]) continue;
            if (arr[i].equals(arr[j])) {
                arr[j].deinit(allocator);
                freed[j] = true;
            }
        }
    }
    return try list.toOwnedSlice(allocator);
}

/// Type-generic duplicate removal function. Makes a copy of an array without duplicates, in-order. Assumes that pointer 
/// elements are heap-allocated and single-pointers. Types must be trivially comparable or structs/unions that implement 
/// an equals() method for duplicate checking.
fn trimClassDuplicates(allocator: std.mem.Allocator, arr: []ast_types.AtomNode) !@TypeOf(arr) {
    const T = @TypeOf(arr[0]);
    var list = try std.ArrayList(T).initCapacity(allocator, 1);
    errdefer list.deinit(allocator);
    var freed = try allocator.alloc(bool, arr.len);
    defer allocator.free(freed);
    @memset(freed, false);
    for (arr, 0..) |item, i| {
        if (freed[i]) continue;
        try list.append(allocator, item);
        for (i + 1..arr.len) |j| {
            if (freed[j]) continue;
            if (arr[i].equals(arr[j])) {
                freed[j] = true;
            }
        }
    }
    return try list.toOwnedSlice(allocator);
}
        
/// Trims repetition nodes when they do not express anything meaningful.
fn trimRedundantRepetition(allocator: std.mem.Allocator, ast: *ast_types.ASTNode) !bool {
    if (ast.repetition.reps.equals(.{.min = 0, .max = .{.bounded = 0}})) { // Replace 0 length repetitions with epsilon; they will never run anyway.
        const destroy = ast.repetition.child;
        ast.* = .epsilon;
        destroy.deinit(allocator);
        return true;
    } else if (ast.repetition.reps.equals(.{.min = 1, .max = .{.bounded = 1}})) { // Truncation trick similar to one-alternation alternations. 
        const rep_to_free = ast.repetition.child;                                 // This overwrites the current AST node with the repetition's 
        ast.* = ast.repetition.child.*;                                           // child when the repetition is meaningless (i.e. {1} or {1,1}).
        allocator.destroy(rep_to_free);                                           // Again, do NOT access "rep" after the AST overwrite!
        return true;
    }
    return false;
}

/// Unrolls repetitions based on the configured build options.
fn unrollRepetitions(allocator: std.mem.Allocator, ast: *ast_types.ASTNode) !void {
    const unroll_amount: usize = if (ast.repetition.reps.min >= ast_optimization_unroll) ast_optimization_unroll else ast.repetition.reps.min;
    var concat_alloc: []*ast_types.ASTNode = undefined;
    const repetition_at_end: bool = !repetition_types.repetitionCountCmp(unroll_amount, ast.repetition.reps.max, .EQ);
    if (repetition_at_end) {
        concat_alloc = try allocator.alloc(*ast_types.ASTNode, unroll_amount + 1);
    } else {
        concat_alloc = try allocator.alloc(*ast_types.ASTNode, unroll_amount);
    }
    var i: usize = 0; // Amount of successfully allocated copies in concatenation.
    errdefer { 
        for (0..i) |j| {
            concat_alloc[j].deinit(allocator);
        }
        allocator.free(concat_alloc);
    }
    while (i < unroll_amount) : (i += 1) {
        concat_alloc[i] = try ast.repetition.child.duplicate(allocator);
    }
    if (repetition_at_end) {
        concat_alloc[unroll_amount] = try ast_types.ASTNode.createWithData(allocator, ast.*); // Reuse the current repetition as the final one in concat.
                                                                                              // The parent AST will be set to the concatenation node that 
                                                                                              // contains concat_alloc, preventing any dangling pointers.
        i += 1; // Mark end as valid.
        concat_alloc[unroll_amount].repetition.reps.min -= unroll_amount; // Subtract what was unrolled from the remaining min and max.
        switch(concat_alloc[unroll_amount].repetition.reps.max) {
            .bounded => |*bound| {
                bound.* -= unroll_amount;
            },
            else => {},
        }
    } else {
        ast.repetition.child.deinit(allocator); // If there is no repetition at the end, destroy everything associated with the repetition node and leave only the duplicated ones.
    }
    ast.* = .{.concatenation = .{.parts = concat_alloc} }; // Overwrite main AST repetition node with concatenation.
}

/// Trims unecessary nesting of concatenations that the previous trimming steps can sometimes generate.
fn trimASTConcatenations(allocator: std.mem.Allocator, ast: *ast_types.ASTNode) !void {
    switch (ast.*) {
        .group => |grp| {
            try trimASTConcatenations(allocator, grp.expr);
        }, 
        .alternation => |*alt| {
            for (alt.parts) |item| {
                try trimASTConcatenations(allocator, item); // recurse after trimming.
            }
        },
        .concatenation => |*concat| {
            for (concat.parts) |item| {
                try trimASTConcatenations(allocator, item);
            }
            var concat_found: bool = true;
            var current_concat_index: usize = undefined;
            while (concat_found) {
                concat_found = false;
                for (concat.parts, 0..) |item, i| {
                    if (std.meta.activeTag(item.*) == .concatenation) {
                        concat_found = true;
                        current_concat_index = i;
                        break;
                    }
                }
                if (concat_found) {
                    const current_concat = concat.parts[current_concat_index].concatenation;
                    const current_concat_len = current_concat.parts.len;
                    const new_total_alloc_len = concat.parts.len + current_concat_len - 1; // -1 because this concat is already in concat.parts.
                    var new_concat_alloc = try allocator.alloc(*ast_types.ASTNode, new_total_alloc_len);
                    @memcpy(new_concat_alloc[0..current_concat_index], concat.parts[0..current_concat_index]); // Copy lefthand side into new arr.
                    @memcpy(new_concat_alloc[current_concat_index..current_concat_index + current_concat_len],
                            current_concat.parts[0..]); // Copy child concat nodes into new arr.
                    @memcpy(new_concat_alloc[current_concat_index + current_concat_len..], 
                        concat.parts[current_concat_index + 1..]); // Copy righthand side, excluding current concat.
                    allocator.free(current_concat.parts);
                    allocator.destroy(concat.parts[current_concat_index]);
                    const to_free = concat.parts;
                    concat.parts = new_concat_alloc;
                    allocator.free(to_free);
                }
            }
        },
        .repetition => |rep| {
            try trimASTConcatenations(allocator, rep.child);
        },
        .class => {},
        else => {
            return;
        },
    }
}

/// Parent function that trims redundant alternation, class, and repetition nodes. Note that concatenations
/// are to be trimmed after this step because trimming repetitions can introduce new 
/// concatenation nodes to be trimd.
fn trimASTGeneric(allocator: std.mem.Allocator, ast: *ast_types.ASTNode) !void {
    switch (ast.*) {
        .group => |grp| {
            try trimASTGeneric(allocator, grp.expr);
        }, 
        .alternation => |*alt| {
            const old_alt_parts = alt.parts;
            alt.parts = try trimASTDuplicates(allocator, alt.parts);
            allocator.free(old_alt_parts);
            if (alt.parts.len == 1) {
                const old_alt_item: *ast_types.ASTNode = alt.parts[0];
                allocator.free(alt.parts);
                ast.* = old_alt_item.*; // Truncation trick that overwrites the alternation node with its first and only alternation.
                                        // This simplifies the AST and prevents single-alternation alternation nodes after analysis.
                                        // DO NOT ACCESS "alt" AFTER THIS LINE IN THIS SCOPE! The alternation tag is no longer active
                                        // after this line.
                allocator.destroy(old_alt_item);
                try trimASTGeneric(allocator, ast); // Re-trim AST as the trimd alternation part.
            } else {
                for (alt.parts) |item| {
                    try trimASTGeneric(allocator, item); // recurse after trimming; no need to trim duplicates!
                }
            }
        },
        .concatenation => |concat| {
            for (concat.parts) |item| {
                try trimASTGeneric(allocator, item);
            }
        },
        .repetition => |rep| {
            if (std.meta.activeTag(rep.reps.max) == .bounded and rep.reps.min > rep.reps.max.bounded) {
                return core_types.AnalysisError.InvalidRepetition; 
            }
            if (try trimRedundantRepetition(allocator, ast)) return;
            try trimASTGeneric(allocator, rep.child);
            if (rep.reps.min != 0) {
                try unrollRepetitions(allocator, ast);
            }
        },
        .class => |*cls| {
            const old_cls_items = cls.items;
            cls.items = try trimClassDuplicates(allocator, cls.items);
            allocator.free(old_cls_items);
        },
        else => {
            return;
        },
    }
}

// -------------------- Internal Prefix Fetching Functions --------------------

/// Shorthand for verifying an AST node is a true literal.
fn isTrueLiteral(ast: *ast_types.ASTNode) bool {
    return std.meta.activeTag(ast.*) == .atom and std.meta.activeTag(ast.atom.atom) == .true_literal;
}

/// Shorthand for checking if a node is allowed to contain a prefix when read from left to right.
/// This is used primarily inside concatenation nodes for simplicity.
fn canContainTrueLiteralStart(ast: *const ast_types.ASTNode) bool {
    switch (ast.*) {
        .class => |class| {
            if (class.items.len != 1) return false;
            return canContainTrueLiteralStart(&.{ .atom = class.items[0] }) and class.negated == false;
        },
        .atom => |atom| {
            switch(atom.atom) {
                .true_literal => {
                    return true;
                },
                else => {
                    return false;
                },
            }
        },
        .concatenation => {
            return true;
        },
        .group => |grp| {
            switch (grp.type) {
                .non_capturing => |type2| {
                    switch (type2) {
                        .generic, .atomic => {
                            return !grp.negated;
                        },
                        else => {
                            return false;
                        }
                    }
                },
                .capturing => {
                    return !grp.negated;
                }
            }
        },
        .subroutine => |subrout| {
            return !subrout.recursive;
        },
        .repetition => {
            return true;
        },
        .epsilon => { // Prefixers will just skip past epsilon and 0-length repetitions subsequently.
            return true;
        },
        else => {
            return false;
        }
    }
}

/// Traverses the AST post-order, appending to an ArrayList of characters to create a prefix.
/// This function only checks if the relevant node is prefixable when necessary; the structure of 
/// traversal can often make this clear on its own.
fn traverseASTForPrefix(allocator: std.mem.Allocator, string_builder: *std.ArrayList(u8), ast: *const ast_types.ASTNode, mapping: core_types.NameIDMap, 
    group_ast_stack: Stack(*ast_types.ASTNode),
    concat_broken: *bool) !void {
    if (concat_broken.* or !canContainTrueLiteralStart(ast)) {
        concat_broken.* = true;
        return;
    }
    switch (ast.*) {
        .class => |class| {
            try string_builder.append(allocator, class.items[0].atom.true_literal);
        },
        .atom => |atom| {
            switch(atom.atom) {
                .true_literal => |lit| {
                    try string_builder.append(allocator, lit);
                },
                else => {
                    concat_broken.* = true;
                    return;
                },
            }
        },
        .concatenation => |concat| {
            for (concat.parts) |item| {
                if (concat_broken.*) { // Prevent further traversal if concatenation has already been broken.
                    return;
                }
                if (isTrueLiteral(item)) {
                    try string_builder.append(allocator, item.atom.atom.true_literal);
                } else if (canContainTrueLiteralStart(item)) {
                    if (std.meta.activeTag(item.*) == .repetition) {
                        var temp_string_builder = try std.ArrayList(u8).initCapacity(allocator, 1);
                        defer temp_string_builder.deinit(allocator);
                        try traverseASTForPrefix(allocator, &temp_string_builder, item.repetition.child, mapping, group_ast_stack, concat_broken);
                        if (isEqualMaxBound(.{ .bounded = temp_string_builder.items.len}, // if entire repetition is within prefix
                            (try matchRequirementRange(item.repetition.child, mapping, group_ast_stack)).max)){
                            for (0..item.repetition.reps.min) |_| {
                                try string_builder.appendSlice(allocator, temp_string_builder.items);
                            }
                        } else if (item.repetition.reps.min > 0) {
                            try string_builder.appendSlice(allocator, temp_string_builder.items);
                        } else {
                            concat_broken.* = true;
                            return;
                        }
                        if (!isEqualMaxBound(.{ .bounded = item.repetition.reps.min}, item.repetition.reps.max)) {
                            concat_broken.* = true;
                            return;
                        }
                    } else {
                        try traverseASTForPrefix(allocator, string_builder, item, mapping, group_ast_stack, concat_broken);
                    }
                } else {
                    concat_broken.* = true;
                    return;
                }
            }
        },
        .group => |grp| {
            switch (grp.type) {
                .non_capturing => |type2| {
                    switch (type2) {
                        .generic, .atomic => {
                            if (!grp.negated) {
                                try traverseASTForPrefix(allocator, string_builder, grp.expr, mapping, group_ast_stack, concat_broken);
                            } else {
                                concat_broken.* = true;
                                return;
                            }
                        },
                        else => {
                            concat_broken.* = true;
                            return;
                        }
                    }
                },
                .capturing => {
                    if (!grp.negated) { 
                        try traverseASTForPrefix(allocator, string_builder, grp.expr, mapping, group_ast_stack, concat_broken); 
                    } else {
                        concat_broken.* = true;
                        return;
                    }
                }
            }
        },
        .subroutine => |subrout| {
            if (!subrout.recursive) {
                const id: usize = switch(subrout.data) {
                    .id => |sw_id| sw_id,
                    .name => |name| mapping.name_to_id_map.get(name) orelse return core_types.AnalysisError.NonExistentGroupName,
                };
                try traverseASTForPrefix(allocator, string_builder, try group_ast_stack.fetchAtIndex(id), mapping, group_ast_stack, concat_broken);
            } else {
                concat_broken.* = true;
                return;
            }
        },
        .epsilon => {
            // successfully do nothing.
        },
        else => {
            concat_broken.* = true;
            return;
        }
    }
}

/// Create a prefix that the matching engine can skip through, if possible.
fn fetchPrefix(allocator: std.mem.Allocator, ast: *ast_types.ASTNode, mapping: core_types.NameIDMap, group_ast_stack: Stack(*ast_types.ASTNode)) !?[]const u8 {
    var string_builder = try std.ArrayList(u8).initCapacity(allocator, 1);
    defer string_builder.deinit(allocator);
    var concat_broken: bool = false;
    try traverseASTForPrefix(allocator, &string_builder, ast, mapping, group_ast_stack, &concat_broken);
    if (string_builder.items.len > 0) {
        return try string_builder.toOwnedSlice(allocator);
    } else {
        return null;
    }
}
