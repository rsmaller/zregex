//! # VM
//! This module is the main interface for initializing and 
//! executing the matching VM.
const std = @import("std");
const core_types = @import("core_types.zig");
const vm_execution_types = @import("vm_execution_types.zig");
const instruction_types = @import("instruction_types.zig");
const ascii_assertion = @import("ascii_assertion.zig");
const VMExecutionContext = vm_execution_types.VMExecutionContext;
const generic_data_structure_types = @import("generic_data_structure_types.zig");
const Stack = generic_data_structure_types.Stack;

// -------------------- Public Functions --------------------

/// Returns a single match item from the VM.
pub fn match(allocator: std.mem.Allocator, pattern: *const core_types.Pattern, string: []const u8) !?core_types.Match {
    try ascii_assertion.assert_ascii_string(string);
    var i: usize = 0;
    const bytecode = pattern.bytecode;
    var main_context = try matchContextStart(allocator, string, bytecode, &i);
    defer main_context.deinit(allocator); // Should deinit the stack and the groups array.
    var test_start_ptr: usize = 0;
    while (test_start_ptr < string.len) : (test_start_ptr += 1) {
        main_context.ip = i; // ensure to reset ip every time. ip index 0 should be the ALLOC_GROUPS() instruction, which is run only once at the start.
        main_context.str_ptr = test_start_ptr;
        main_context.current_group_ptr = null;
        if (main_context.auto_skip_char) |char| {
            if (string[test_start_ptr] != char) {
                test_start_ptr += std.mem.findScalar(u8, string[test_start_ptr..], char) orelse break;
                main_context.str_ptr = test_start_ptr;
            }
        }
        if (main_context.auto_skip_str) |str| {
            if (
                    string.len - test_start_ptr < str.len
                or !std.mem.eql(
                    u8,
                    string[test_start_ptr..test_start_ptr+str.len],
                    str[0..]
            )) {
                continue;
            }
        }
        const current_match = try main_context.internalMatch(allocator, bytecode, string);
        if (current_match) |success| { // check the match value for null
            defer success.deinit(allocator);
            return try matchIndexCorrelate(allocator, pattern, string, success);
        }
    }
    return null;
}

/// Returns every non-overlapping match item from the VM.
pub fn matchAll(allocator: std.mem.Allocator, pattern: *const core_types.Pattern, string: []const u8) !?[]core_types.Match {
    var result = try std.ArrayList(core_types.Match).initCapacity(allocator, 1);
    defer result.deinit(allocator);
    try ascii_assertion.assert_ascii_string(string);
    var i: usize = 0;
    const bytecode = pattern.bytecode;
    var main_context = try matchContextStart(allocator, string, bytecode, &i);
    defer main_context.deinit(allocator); // Should deinit the stack and the groups array.
    var test_start_ptr: usize = 0;
    while (test_start_ptr < string.len) : (test_start_ptr += 1) {
        main_context.ip = i; // ensure to reset ip every time. ip index 0 should be the ALLOC_GROUPS() instruction, which is run only once at the start.
        main_context.str_ptr = test_start_ptr;
        main_context.current_group_ptr = null;
        if (main_context.auto_skip_char) |char| {
            if (string[test_start_ptr] != char) {
                test_start_ptr += std.mem.findScalar(u8, string[test_start_ptr..], char) orelse break;
                main_context.str_ptr = test_start_ptr;
            }
        }
        if (main_context.auto_skip_str) |str| {
            if (!std.mem.eql(
                u8,
                string[test_start_ptr..test_start_ptr+str.len],
                str[0..]
            )) {
                continue;
            }
        }
        const current_match = try main_context.internalMatch(allocator, bytecode, string);
        if (current_match) |success| { // check the match value for null
            defer success.deinit(allocator);
            const this_result = try matchIndexCorrelate(allocator, pattern, string, success);
            try result.append(allocator, this_result);
            test_start_ptr = main_context.str_ptr; // Skip past the current match to ensure no overlap.
        }
    }
    if (result.items.len > 0) {
        return try result.toOwnedSlice(allocator);
    } else {
        return null;
    }
}
// -------------------- Internal Functions --------------------

/// Assign groups as part of intermediate matches to a polished match object for the VM to return on a successful match.
fn matchIndexCorrelate(allocator: std.mem.Allocator, pattern: *const core_types.Pattern, string: []const u8, match_item: vm_execution_types.IntermediateMatch) !core_types.Match {
    var group_arr = try allocator.alloc(?[:0]const u8, match_item.groups.len);
    @memset(group_arr[0..group_arr.len], null);
    errdefer {
        for (0..group_arr.len) |i| {
            if (group_arr[i]) |item| {
                allocator.free(item);
            }
        }
        allocator.free(group_arr);
    }
    for (match_item.groups, 0..) |group, i| {
        if (group.end) |non_null_end| {
            if (group.end == group.start) { // Handle length 0 groups separately because they can appear outside the end string.
                const allocation = try allocator.allocSentinel(u8, 0, 0);
                group_arr[i] = allocation;
            } else if (group.start > non_null_end or group.start >= string.len or non_null_end > string.len) { // End can be equal to string.len if match slices to the very end of string.
                std.debug.print("Group {d}:: Strlen: {d}, start: {d}, end: {d}\n", .{i, string.len, group.start, non_null_end});
                return core_types.MatchError.EndOfString;
            } else {
                const string_slice = string[group.start..non_null_end];
                const allocation = try allocator.allocSentinel(u8, string_slice.len, 0);
                @memcpy(allocation[0..string_slice.len], string_slice);
                allocation[string_slice.len] = 0;
                group_arr[i] = allocation[0..string_slice.len :0];
            }
        } else {
            group_arr[i] = null;
        }
    }
    return core_types.Match{ .groups = group_arr, .pattern_ptr = pattern, .allocator = allocator };
}

/// Read the header of bytecode and do initial setup for the VM context.
fn matchContextStart(allocator: std.mem.Allocator, string: []const u8, bytecode: []instruction_types.Instruction, i: *usize) !VMExecutionContext {
    i.* = 0;
    var group_alloc: ?[]Stack(vm_execution_types.IntermediateMatchGroup) = null;
    var auto_skip_char: ?u8 = null;
    var auto_skip_str: ?[]const u8 = null;
    errdefer {
        if (group_alloc) |_| {
            allocator.free(group_alloc.?);
        }
    }
    switch (bytecode[i.*]) {
        .header_start => {
            i.* += 1;
        },
        else => {
            return core_types.MatchError.BadHeaderScan;
        },
    }
    while (i.* < bytecode.len) : (i.* += 1) {
        switch (bytecode[i.*]) {
            .auto_skip_str => |str| { // Reuses string allocation from bytecode. Bytecode owns string allocation and is responsible for freeing it.
                if (str.len > 1) { // Don't do string comparison if unnecessary.
                    auto_skip_str = str;
                }
                auto_skip_char = str[0];
            },
            .allocate_groups => |alloc_instr| {
                if (group_alloc) |_| {
                    return core_types.MatchError.DuplicateGroupAllocation;
                } else {
                    group_alloc = try allocator.alloc(Stack(vm_execution_types.IntermediateMatchGroup), alloc_instr.size);
                    for (0..group_alloc.?.len) |j| {
                        group_alloc.?[j] = try .init(allocator);
                    }
                }
            },
            .header_end => {
                i.* += 1; // Skip past header end for VM to use next instruction as the start.
                break;
            },
            else => {
                return core_types.MatchError.BadHeaderScan;
            },
        }
    }
    if (i.* >= bytecode.len) {
        return core_types.MatchError.BadHeaderScan;
    }
    const result = try VMExecutionContext.init(allocator, string, group_alloc orelse {
        return core_types.MatchError.NoGroupAllocation;
    }, 0, auto_skip_char, auto_skip_str);
    return result;
}

