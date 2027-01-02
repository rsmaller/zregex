//! # VM Execution Context
//! This module represents the VMExecutionContext struct.
//! It is exposed as a type in vm_execution_types.
const std = @import("std");
const vm_execution_types = @import("vm_execution_types.zig");
const core_types = @import("core_types.zig");
const instruction_types = @import("instruction_types.zig");
const repetition_types = @import("repetition_types.zig");
const type_reflection = @import("type_reflection.zig");
const zregex_build_options = @import("zregex_build_options");
const generic_data_structure_types = @import("generic_data_structure_types.zig");

// -------------------- VM Execution Types Namespacing --------------------

const Stack = generic_data_structure_types.Stack;
const MainStack = vm_execution_types.MainStack;
const RepeatStackFrame = vm_execution_types.RepeatStackFrame;
const GroupStartStackFrame = vm_execution_types.GroupStartStackFrame;
const GroupEndStackFrame = vm_execution_types.GroupEndStackFrame;
const SubroutineStartStackFrame = vm_execution_types.SubroutineStartStackFrame;
const SubroutineEndStackFrame = vm_execution_types.SubroutineEndStackFrame;
const StackFrame = vm_execution_types.StackFrame;
const IntermediateMatchGroup = vm_execution_types.IntermediateMatchGroup;
const IntermediateMatch = vm_execution_types.IntermediateMatch;

// -------------------- VM Execution Context --------------------

stack: MainStack,
ip: usize,
ret_addr: ?usize,
jmp_queued: bool,
repetition_consumed_input: bool, // Used to stop infinite looping of repetition.
str_ptr: usize,
current_group_ptr: ?usize, // the index that points to the current group frame.
current_rep_ptr: ?usize,
current_subroutine_ptr: ?usize,
recursion_depth: usize,
groups: []Stack(IntermediateMatchGroup),
string: []const u8,
auto_skip_char: ?u8,
auto_skip_str: ?[]const u8,


// -------------------- Public Functions --------------------

pub fn init(allocator: std.mem.Allocator, string: []const u8, groups: []Stack(IntermediateMatchGroup), start_ptr: usize, auto_skip_char: ?u8,
    auto_skip_str: ?[]const u8,) !@This() {
    return .{
        .stack = try MainStack.init(allocator),
        .ip = 0,
        .ret_addr = null,
        .jmp_queued = false,
        .repetition_consumed_input = true,
        .current_rep_ptr = null,
        .str_ptr = start_ptr,
        .current_group_ptr = null,
        .current_subroutine_ptr = null,
        .recursion_depth = 0,
        .groups = groups,
        .string = string,
        .auto_skip_char = auto_skip_char,
        .auto_skip_str = auto_skip_str,
    };
}

pub fn deinit(self: *@This(), allocator: std.mem.Allocator) void {
    self.stack.deinit();
    for (self.groups) |*stack| {
        stack.deinit();
    }
    allocator.free(self.groups);
}

pub fn incrementStrPtr(self: *@This(), amount: usize) !void {
    if (self.str_ptr + amount > self.string.len) { 
        return core_types.MatchError.EndOfString;
    } else {
        self.str_ptr += amount;
    }
}

pub fn setStrPtr(self: *@This(), ptr: usize) !void {
    if (ptr > self.string.len) {
        return core_types.MatchError.EndOfString;
    } else {
        self.str_ptr = ptr;
    }
}

pub fn internalMatch(self: *@This(), allocator: std.mem.Allocator, bytecode: []instruction_types.Instruction, string: []const u8) anyerror!?IntermediateMatch {
    var instruction_iterations: usize = 0;
    while (self.ip < bytecode.len) {
        if (comptime zregex_build_options.codelim) |codelim| {
            instruction_iterations += 1;
            if (instruction_iterations > codelim) {
                return core_types.DebugError.PossibleInfiniteLoop;
            }
        }
        self.jmp_queued = false;
        switch (bytecode[self.ip]) {
            .allocate_groups, .header_start, .auto_skip_str, .header_end => { // This should only be done once per higher-level call to the VM, at bytecode index 0.
                return core_types.MatchError.BadHeaderScan;
            },
            .subroutine => |subrout| {
                if (self.recursion_depth >= zregex_build_options.recurselim) {
                    return core_types.MatchError.ExceededRecursionDepth;
                }
                self.recursion_depth += 1;
                try self.stack.push(.{ .subroutine_start = .{ .previous_ret_addr = self.ret_addr, .previous_sub_ptr = self.current_subroutine_ptr, .id = subrout.id } });
                self.current_subroutine_ptr = self.stack.elementCount() - 1;
                self.ret_addr = self.ip + 1;
                self.jmp(subrout.jmp);
                // Jump to the represented group. 
            },
            .split => |split_instr| {
                const current_count = try self.currentCount() orelse 0;
                try self.stack.push(.{ .choice_point = .{ .backtrack_ip = split_instr.right, .backtrack_str_ptr = self.str_ptr, .stack_depth = self.stack.len(), .previous_count = current_count, .previous_rep_ptr = self.current_rep_ptr } });
                self.jmp(split_instr.left);
            },
            .repeat_start => |rep| {
                const current_count = try self.currentCount() orelse 0;
                try self.stack.push(.{ .repeat = .{ .min = rep.min, .mode = rep.mode, .max = rep.max, .previous_rep_ptr = self.current_rep_ptr, .previous_str_ptr =  self.str_ptr, .current_count = 0, .escape_jmp_index = rep.escape_jmp_index } });
                self.current_rep_ptr = self.stack.elementCount() - 1;
                if (rep.min == 0 and rep.mode != .possessive) { // allow a backtrack before doing any repetition iterations.
                    if (rep.mode == .lazy) {
                        try self.stack.push(.{ .choice_point = .{ .backtrack_ip = self.ip+1, .backtrack_str_ptr = self.str_ptr, .stack_depth = self.stack.len(), .previous_count = current_count, .previous_rep_ptr = self.current_rep_ptr } });
                        self.current_rep_ptr = (try self.currentRepFrameReference()).?.previous_rep_ptr;
                        self.jmp(rep.escape_jmp_index); // Get out early.
                    } else {
                        try self.stack.push(.{ .choice_point = .{ .backtrack_ip = rep.escape_jmp_index, .backtrack_str_ptr = self.str_ptr, .stack_depth = self.stack.len(), .previous_count = current_count, .previous_rep_ptr = self.current_rep_ptr } });
                    }
                } // repeat_end points to the instruction after the repeat_start, which is the instruction in the context here.
            },
            .repeat_end => |end| {
                try self.repeatNextIteration(end);
            },
            .jmp => |jmp_instr| {
                self.jmp(jmp_instr);
            },
            .match_digit => |inverted| { 
                // str_ptr bounds check only necessary because the backtrack code branch would otherwise not run if inverted was true
                // when str_ptr is out of bounds.
                if (self.str_ptr >= string.len or (isDigit(self.string, self.str_ptr) == inverted)) {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                } else {
                    try self.incrementStrPtr(1);
                }
            },
            .match_word => |inverted| {
                if (self.str_ptr >= string.len or (isWord(self.string, self.str_ptr) == inverted)) {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                } else {
                    try self.incrementStrPtr(1);
                }
            },
            .match_whitespace => |inverted| {
                if (self.str_ptr >= string.len or (isWhitespace(self.string, self.str_ptr) == inverted)) {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                } else {
                    try self.incrementStrPtr(1);
                }
            },
            .match_any => {
                if (!isAny(self.string, self.str_ptr)) {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                } else {
                    try self.incrementStrPtr(1);
                }
            },
            .match_true_literal => |lit| {
                if (!isChar(self.string, self.str_ptr, lit)) {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                } else {
                    try self.incrementStrPtr(1);
                }
            },
            .match_word_boundary => {
                if (!isWordBoundary(self.string, self.str_ptr)) {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                }
            },
            .match_line_start_anchor => {
                if (!isStartAnchor(self.string, self.str_ptr)) {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                }
            },
            .match_line_end_anchor => {
                if (!isEndAnchor(self.string, self.str_ptr)) {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                }
            },
            .match_global_start_anchor => {
                if (self.str_ptr != 0) {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                }
            },
            .match_global_end_anchor => {
                if (self.str_ptr < self.string.len) {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                }
            },
            .match_loose_global_end_anchor => {
                if (!isLooseEndAnchor(string, self.str_ptr)) {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                }
            },
            .end_match => {
                var group_items = try allocator.alloc(IntermediateMatchGroup, self.groups.len);
                errdefer allocator.free(group_items);
                for (self.groups, 0..) |group_stack, i| {
                       group_items[i] = group_stack.peek() catch .{ .start = 0, .end = null}; // If no stack frame is present in the group, the group is null, so return a bogus null-end value.
                }
                return IntermediateMatch{ .groups = group_items };
            },
            .capture_start => |cap| {
                try self.stack.push(.{ .group_start = .{ .current_group = cap, .previous_group_ptr = self.current_group_ptr } });
                self.current_group_ptr = self.stack.elementCount() - 1; // Top of the stack just pushed to is the group_ptr.
                try (try self.currentGroupReference()).*.push(.{ .start = self.str_ptr, .end = null }); // End remainds null until match is complete; may be re-set to null during backtrack or completely popped depending on state of VM.
            },
            .capture_end => |id| {
                if (self.current_subroutine_ptr != null and self.current_subroutine_ptr.? > self.current_group_ptr.? and 
                    (try self.currentSubroutineFrame()).id == id) {
                    try self.stack.push(.{ .subroutine_end = .{ .ending_ret_addr = self.ret_addr, .jumped_from_ip = self.ip } });
                    self.recursion_depth -= 1;
                    try self.ret();
                } else {
                    if (self.str_ptr > string.len) {
                        return core_types.MatchError.EndOfString;
                    }
                    (try (try self.currentGroupReference()).peekPtr()).end = self.str_ptr;
                    const group_frame = try self.currentGroupFrame();
                    const old_group_ptr = self.current_group_ptr;
                    self.current_group_ptr = group_frame.previous_group_ptr;
                    if (id != 0) { // Push a backtrack-within frame if not ending the global group.
                        try self.stack.push(.{ .group_end = .{ .ending_group = try self.currentGroupId(), .previous_group_ptr = old_group_ptr } });
                    }
                } 
            },
            .atomic_start => {
                try self.stack.push(.atomic);
            },
            .atomic_end => {
                _ = try self.restoreState(self.str_ptr, self.ip, StackFrame.atomic); 
            },
            .lookahead_start => {
                try self.stack.push(.{ .lookahead = .{ .saved_str_ptr = self.str_ptr, .negative = false, .jmp_index = null } });
            },
            .lookahead_end => {
                const lookahead_frame = try self.restoreState(null, self.ip, StackFrame.lookahead);
                self.str_ptr = lookahead_frame.lookahead.saved_str_ptr;
            },
            .lookbehind_start => |len| {
                try self.stack.push(.{ .lookahead = .{ .saved_str_ptr = self.str_ptr, .negative = false, .jmp_index = null } });
                if (self.str_ptr >= len) {
                    try self.setStrPtr(self.str_ptr - len);
                } else {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                }
            },
            .lookbehind_end => {
                const lookbehind_frame = try self.restoreState(null, self.ip, StackFrame.lookahead);
                self.str_ptr = lookbehind_frame.lookahead.saved_str_ptr;
            },
            .neg_lookahead_start => |jmp_index| {
                try self.stack.push(.{ .lookahead = .{ .saved_str_ptr = self.str_ptr, .negative = true, .jmp_index = jmp_index } });
            },
            .neg_lookahead_end => { // if this is reached that means the inside matched, which means the assertion failed, so backtrack.
                if (!try self.backtrack(.{ .allow_across_lookthroughs = false })) {
                    return null;
                }
            },
            .neg_lookbehind_start => |neg_lookbehind| {
                try self.stack.push(.{ .lookahead = .{ .saved_str_ptr = self.str_ptr, .negative = true, .jmp_index = neg_lookbehind.jmp_index } });
                if (self.str_ptr >= neg_lookbehind.len) {
                    try self.setStrPtr(self.str_ptr - neg_lookbehind.len);
                } else {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                }
            },
            .neg_lookbehind_end => {
                if (!try self.backtrack(.{ .allow_across_lookthroughs = false })) {
                    return null;
                }
            },
            .class => |class| {
                if (isClass(class, string, self.str_ptr)) {
                    try self.incrementStrPtr(1);
                } else {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                }
            },
            .backref => |id| {
                const group_compare_slice = (try self.groupIndex(id)).peek() catch |err| {
                    switch(err) {
                        core_types.MatchError.EmptyStack => { // If there are no groups on that group stack, they are being referenced before ever being pushed to, so backtrack.
                            if (!try self.backtrack(.{})) {
                                return null;
                            }
                            continue;
                        },
                        else => {
                            return err;
                        }
                    }
                };
                const end_nullable = group_compare_slice.end;
                if (end_nullable) |end| {
                    const len: usize = end - group_compare_slice.start;
                    if (std.mem.eql(u8, string[group_compare_slice.start..end], string[self.str_ptr..])) {
                        try self.incrementStrPtr(len);
                    } else {
                        if (!try self.backtrack(.{})) {
                            return null;
                        }
                    }
                } else {
                    if (!try self.backtrack(.{})) {
                        return null;
                    }
                }
            },
        }
        if (!self.jmp_queued) {
            self.ip += 1; // don't skip past the instruction that was just set.
        }
    }
    return null;
}

// -------------------- Internal Functions --------------------

fn jmp(self: *@This(), jmp_point: usize) void {
    self.ip = jmp_point;
    self.jmp_queued = true;
}

fn ret(self: *@This()) !void {
    const current_sub_frame = try self.currentSubroutineFrame();
    if (self.ret_addr) |ret_addr| {
        self.jmp(ret_addr);
        self.ret_addr = current_sub_frame.previous_ret_addr;
        self.current_subroutine_ptr = current_sub_frame.previous_sub_ptr; 
    } else {
        return core_types.MatchError.NullReturnAddress;
    }
}

fn currentRepFrameReference(self: *@This()) !?*RepeatStackFrame {
    if (self.current_rep_ptr) |rep_ptr| {
        switch ((try self.stack.fetchPtrAtIndex(rep_ptr)).*) {
            .repeat => |*rep| {
                return rep;
            },
            else => {
                return core_types.MatchError.BadStackFrameType;
            },
        }
    } else {
        return null;
    }
}

fn currentCount(self: *@This()) !?usize {
    if (try self.currentRepFrameReference()) |frame_ref| {
        return frame_ref.current_count;
    } else {
        return null;
    }
}
 
fn currentGroupFrame(self: *@This()) !GroupStartStackFrame { // Returns the value of the frame representing the current group.
    const frame = try self.stack.fetchAtIndex(self.current_group_ptr orelse return core_types.MatchError.InvalidStackFrameMemberAccess);
    switch (frame) {
        .group_start => |grp| {
            return grp;
        },
        else => {
            return core_types.MatchError.BadStackFrameType;
        },
    }
}

fn currentSubroutineFrame(self: *@This()) !SubroutineStartStackFrame {
    const frame = try self.stack.fetchAtIndex(self.current_subroutine_ptr orelse return core_types.MatchError.InvalidStackFrameMemberAccess);
    switch (frame) {
        .subroutine_start => |subrout| {
            return subrout;
        },
        else => {
            return core_types.MatchError.BadStackFrameType;
        },
    }
}

fn currentGroupId(self: *@This()) !usize { // Uses the frame of the current group to grab the current group ID.
    return (try self.currentGroupFrame()).current_group;
}

fn currentGroupReference(self: *@This()) !*Stack(IntermediateMatchGroup) {
    return &self.groups[(try self.currentGroupId())];
}

fn groupIndex(self: *@This(), id: usize) !Stack(IntermediateMatchGroup) {
    return self.groups[id];
}

/// Sets the VM to the next repetition iteration and returns true if the given repetition has incremented the str pointer successfully.
fn repeatNextIteration(self: *@This(), jump_index: usize) !void {
    var current_frame_ref: *RepeatStackFrame = undefined;
    if (try self.currentRepFrameReference()) |frame_ref| { // Iterating means the repetition frame should never be null.
        current_frame_ref = frame_ref;
    } else {
        return core_types.MatchError.InvalidStackFrameMemberAccess;
    }
    current_frame_ref.current_count += 1;
    self.repetition_consumed_input = self.str_ptr > current_frame_ref.previous_str_ptr;
    current_frame_ref.previous_str_ptr = self.str_ptr; // Prevent nefarious repetitions not properly setting previous_str_ptr for no-progress repetition checking.
    const min: usize = current_frame_ref.min;
    const max: repetition_types.RepetitionBoundType = current_frame_ref.max;
    const mode: repetition_types.RepeaterType = current_frame_ref.mode;
    const current_count = try self.currentCount() orelse {
        return core_types.MatchError.InvalidStackFrameMemberAccess;
    };
    if (current_count < min) {
        self.jmp(jump_index); // there should not be a choice point saved here; there is no backtracking to be done with a different amount because min is the minimum allowed in range.
    } else if (repetition_types.repetitionCountCmp(current_count, max, .GE) or !self.repetition_consumed_input) { // Exit if within range and repetition did not consume anything, or if past max.
        self.current_rep_ptr = current_frame_ref.previous_rep_ptr; // set to previous rep frame when exiting.
        self.jmp(self.ip + 1);
        self.repetition_consumed_input = true; // Set back to true when exiting to ensure future repetitions do not exit early.
    } else {
        switch (mode) {
            .greedy => {
                try self.stack.push(.{ .choice_point = .{ .backtrack_ip = self.ip + 1, .backtrack_str_ptr = self.str_ptr, .stack_depth = self.stack.len(), .previous_count = current_count, .previous_rep_ptr = self.current_rep_ptr } });
                self.jmp(jump_index);
            },
            .lazy => {
                // Repetition pointer should not be changed here; it is implicitly set in later repetition starts if needed.
                try self.stack.push(.{ .choice_point = .{ .backtrack_ip = jump_index, .backtrack_str_ptr = self.str_ptr, .stack_depth = self.stack.len(), .previous_count = current_count, .previous_rep_ptr = self.current_rep_ptr } });
                self.jmp(self.ip + 1);
            },
            .possessive => {
                self.jmp(jump_index);
            },
        }
    }
}

/// Wipes frames for completed non-backtrackable constructs (i.e. lookaheads, lookbehinds, and atomics) and restores the VM state with an expected 
/// input position and instruction pointer.
fn restoreState(self: *@This(), str_ptr: ?usize, ip: ?usize, recover_frame_tag: std.meta.Tag(vm_execution_types.StackFrame)) !StackFrame {
    while (self.stack.hasItem()) {
        if (std.meta.activeTag(try self.stack.peek()) == recover_frame_tag) {
            if (str_ptr) |ptr| self.str_ptr = ptr;
            if (ip) |ptr| self.ip = ptr;
            return try self.stack.pop();
        }
        const current_item = try self.stack.pop();
        switch (current_item) {
            .group_start => {},
            .group_end => {},
            .repeat => |rep| { // Forced stack restoration should hand back repetitions to the VM where they left off where the stack is being restored to.
                 self.current_rep_ptr = rep.previous_rep_ptr;
            },
            .choice_point => {},
            .lookahead => {},
            .atomic => {},
            .subroutine_start => {},
            .subroutine_end => {},
        }
    }
    return core_types.MatchError.BadStackFrameType;
}

fn backtrack(self: *@This(), options: BacktrackOptions) !bool { // Returns false when there is no fallback.
    while (self.stack.hasItem()) {
        const current_item = try self.stack.pop();
        switch (current_item) {
            .subroutine_start => |subrout| {
                self.ret_addr = subrout.previous_ret_addr;
                self.current_subroutine_ptr = subrout.previous_sub_ptr;
                self.recursion_depth -= 1;
            },
            .subroutine_end => |subrout| {
                self.recursion_depth += 1;
                _ = subrout;
            },
            .group_start => |grp| { 
                if (grp.previous_group_ptr) |_| {
                    try self.groups[grp.current_group].trimTop(); // Most recent group is not valid; give it back.
                    self.current_group_ptr = grp.previous_group_ptr;
                } else { // This branch can be reached when no choice points are pushed and a backtrack occurs.
                    return false; // If resetting group ptr to null, match 0 failed so the whole match failed. This is true even in a forced lookahead, though that should never happen.
                }
            },
            .group_end => |grp| {
                self.current_group_ptr = grp.previous_group_ptr;
                (try self.groups[grp.ending_group].peekPtr()).end = null; // Only set the most recent match's end to null; try re-matching from the same start point.
            },
            .repeat => |rep| { // Forced stack restoration should hand back repetitions to the VM where they left off where the stack is being restored to.
                const current_count = rep.current_count; // DO NOT use self.currentCount() here. That function tries to stack access the repetition frame that was just popped here.
                switch (rep.mode) {
                    .greedy => {
                        self.current_rep_ptr = rep.previous_rep_ptr;
                    },
                    .lazy => {
                        self.current_rep_ptr = rep.previous_rep_ptr;
                    },
                    .possessive => { // Exit repetition if within range; otherwise fail the match.
                        self.current_rep_ptr = rep.previous_rep_ptr;
                        if (repetition_types.repetitionCountCmp(current_count, rep.max, .LE) and current_count >= rep.min) {
                            self.jmp(rep.escape_jmp_index);
                            return true;
                        } else {
                            return false;
                        }
                    },
                }
            },
            .choice_point => |choice| {
                try self.setStrPtr(choice.backtrack_str_ptr);
                self.current_rep_ptr = choice.previous_rep_ptr;
                if (try self.currentRepFrameReference()) |frame_ref| { // Don't null error if there is no frame; there may be no current counter.
                    frame_ref.current_count = choice.previous_count;
                }
                self.jmp(choice.backtrack_ip);
                return true; // no failure incurred when backtracking has a fallback.
            },
            .lookahead => |look| {
                if (look.negative and options.allow_across_lookthroughs) {
                    if (look.jmp_index) |look_jmp_index| {
                        try self.setStrPtr(look.saved_str_ptr);
                        self.jmp(look_jmp_index + 1);
                        return true; // did NOT incur a failing state.
                    } else {
                        return core_types.MatchError.InvalidStackFrameMemberAccess;
                    }
                    // jump past end instruction; past the end instruction should only be reached when neg lookahead "fails".
                }
            },
            .atomic => {
                return false;
            },
        }
    }
    return false;
}

// -------------------- Internal Inlined Functions --------------------
// These functions assume bounds checks have already been done and will return false for out-of-bounds checks.

inline fn isClass(class: u256, string: []const u8, index: usize) bool {
    return index < string.len and ((@as(u256, 1) << string[index]) & class) != 0;
}

inline fn isChar(string: []const u8, index: usize, char: u8) bool {
    return index < string.len and string[index] == char;
}

inline fn isDigit(string: []const u8, index: usize) bool {
    if (index >= string.len) return false;
    const char: u8 = string[index];
    return char >= '0' and char <= '9';
}

inline fn isWord(string: []const u8, index: usize) bool {
    if (index >= string.len) return false;
    const char: u8 = string[index];
    return isDigit(string, index) or (char >= 'a' and char <= 'z') or (char >= 'A' and char <= 'Z');
}

inline fn isWhitespace(string: []const u8, index: usize) bool {
    if (index >= string.len) return false;
    const char: u8 = string[index];
    return char == ' ' or char == '\n' or char == '\t' or char == '\r';
}

inline fn isWordBoundary(string: []const u8, index: usize) bool {
    if (index == 0 and index >= string.len) {
        return false;
    } else if (index == 0) {
        return isWord(string, index);
    } else if (index == string.len) {
        return isWord(string, index - 1);
    } else if (index != 0 and index <= string.len) {
        return isWord(string, index - 1) != isWord(string, index);
    } else {
        return false; // failsafe.
    }
}

inline fn isAny(string: []const u8, index: usize) bool {
    return index < string.len and string[index] != '\n' and string[index] != '\r';
}

inline fn isStartAnchor(string: []const u8, index: usize) bool {
    return index == 0 or string[index - 1] == '\n' or string[index - 1] == '\r';
}

inline fn isEndAnchor(string: []const u8, index: usize) bool {
    return index == string.len or ((index + 1) < string.len and 
        (string[index + 1] == '\n' or string[index + 1] == '\r'));
}

inline fn isLooseEndAnchor(string: []const u8, index: usize) bool {
    return index == string.len 
        or (index + 2 == string.len and string[index] == '\r' and string[index + 1] == '\n')
        or (index + 1 == string.len and string[index] == '\n')
        or (index + 1 == string.len and string[index] == '\r');
}

// -------------------- Internal Types --------------------

const BacktrackOptions = struct {
    allow_across_lookthroughs: bool = true, // when false, prevents always allowing backtracks to a negative lookthrough 
                                            // frame to succeed 
                                            // if the backtrack is triggered by a negative end instruction.
};
