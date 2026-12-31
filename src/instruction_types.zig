//! # Instruction Types
//! Instruction data types organized into a single file; accessible via core_types.zig.
const std = @import("std");
const repetition_types = @import("repetition_types.zig");

pub const AtomInstruction = struct {
    inverted: bool,
    data: union(enum) {
        true_literal: u8,
        digit: void,
        word: void,
        word_boundary: void,
        whitespace: void,
        start_anchor: void,
        end_anchor: void,
        any: void,
    },
};

pub const Instruction = union(enum) {
    header_start: void,
    allocate_groups: struct {
        size: usize,
    },
    auto_skip_str: []const u8,
    header_end: void,
    split: struct {
        left: usize,
        right: usize,
    },
    repeat_start: struct {
        min: usize,
        max: repetition_types.RepetitionBoundType, // Reused repetition bound
        mode: repetition_types.RepeaterType,
        escape_jmp_index: usize,
    },
    repeat_end: usize,
    jmp: usize,
    match_true_literal: u8,
    match_word_boundary: void,
    match_line_start_anchor: void,
    match_line_end_anchor: void,
    match_global_start_anchor: void,
    match_global_end_anchor: void,
    match_loose_global_end_anchor: void,
    match_any: void,
    // Invertable matching instructions.
    match_digit: bool,
    match_word: bool,
    match_whitespace: bool,
    end_match: void,
    capture_start: usize,
    capture_end: usize,
    atomic_start: void,
    atomic_end: void,
    lookahead_start: void,
    lookahead_end: void,
    lookbehind_start: usize,
    lookbehind_end: void,
    neg_lookahead_start: usize,
    neg_lookahead_end: void,
    neg_lookbehind_start: struct {
        len: usize,
        jmp_index: usize,
    },
    neg_lookbehind_end: void,
    subroutine: struct { 
        jmp: usize, 
        id: usize,
    },
    backref: usize,
    class: u256, // binary-optimized for every 8-bit character.
};
