// Contains other VM execution related types that are not directly baked into the VM's execution context.
const std = @import("std");
const core_types = @import("core_types.zig");
const repetition_types = @import("repetition_types.zig");
const generic_data_structure_types = @import("generic_data_structure_types.zig");
const Stack = generic_data_structure_types.Stack;

pub const VMExecutionContext = @import("vm_execution_context.zig"); // Execution context file exposed as a type.

pub const IntermediateMatch = struct { // Intermediary representation of matches before they are returned to the user.
    groups: []const IntermediateMatchGroup,
    pub fn deinit(self: *const @This(), allocator: anytype) void {
        allocator.free(self.groups);
    }
};

pub const IntermediateMatchGroup = struct {
    start: usize, // Slices of original string passed in.
    end: ?usize, // If the end is null, the group is not completed. If matching is finished with this at the top of the respective group's stack, the match is null.
};

pub const RepeatStackFrame = struct { // Reused RepeatStackFrame from repeat bytecode instruction. Unsure if needed.
    min: usize,
    max: repetition_types.RepetitionBoundType,
    mode: repetition_types.RepeaterType,
    previous_rep_ptr: ?usize,
    previous_str_ptr: usize,
    current_count: usize,
    escape_jmp_index: usize,
};

pub const SubroutineStartStackFrame = struct {
    previous_sub_ptr: ?usize,
    previous_ret_addr: ?usize,
    id: usize,
};

pub const SubroutineEndStackFrame = struct {
    ending_ret_addr: ?usize,
    jumped_from_ip: usize,
};

pub const ChoicePointStackFrame = struct {
    backtrack_ip: usize,
    stack_depth: usize,
    backtrack_str_ptr: usize,
    previous_count: usize, // Assumed as 0 when not present.
    previous_rep_ptr: ?usize,
};

pub const GroupStartStackFrame = struct {
    current_group: usize,
    previous_group_ptr: ?usize, // the index that points to the previous group frame.
};

pub const GroupEndStackFrame = struct {
    ending_group: usize,
    previous_group_ptr: ?usize,
};

pub const LookaheadStackFrame = struct {
    saved_str_ptr: usize,
    negative: bool,
    jmp_index: ?usize,
};

pub const StackFrame = union(enum) {
    choice_point: ChoicePointStackFrame,
    repeat: RepeatStackFrame,
    group_start: GroupStartStackFrame,
    group_end: GroupEndStackFrame,
    subroutine_start: SubroutineStartStackFrame, 
    subroutine_end: SubroutineEndStackFrame,
    lookahead: LookaheadStackFrame,
    atomic: void, // doesn't have to do anything for now.
};


pub const MainStack = Stack(StackFrame);
