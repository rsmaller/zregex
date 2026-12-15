#include <stddef.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
typedef struct Match { // Expose abi.zig's Match struct type.
    char **groups;
    void *pattern_ptr;
    size_t group_count;
} Match;

typedef struct MultiMatch {
    Match **matches;
    size_t len;
} MultiMatch;

typedef size_t (*CallbackFunc)(const void *, size_t, size_t, FILE *);

#define C_STYLE_NON_PTR_OPTIONAL_DECL(T) typedef struct CStyleOptional_##T {\
    T value;\
    bool present;\
} ZOptional_##T;

#define C_STYLE_OPTIONAL(T) struct CStyleOptional_##T

C_STYLE_NON_PTR_OPTIONAL_DECL(size_t);

typedef struct ASTPrintOptions { // Expose root.zig's ASTPrintOptions struct type.
    bool show_match_width;
} ASTPrintOptions;

void *zregex_compile(const char *str);
Match *zregex_match(void *pattern_handle, const char *string);
MultiMatch *zregex_match_all(void *pattern_handle, const char *string);
Match *zregex_match_file(void *pattern_handle, FILE *file);
MultiMatch *zregex_match_all_file(void *pattern_handle, FILE *file);

void zregex_destroy_pattern(void *pattern_handle);
void zregex_destroy_match(Match *match_handle);
void zregex_destroy_multi_match(MultiMatch *match_handle);

void zregex_init_zig(void *io_handle); // Takes in the Zig IO handle.
void zregex_init_c(FILE *io_handle, CallbackFunc callback_fn); // Takes in a FILE ptr to stdout.

void zregex_print_test(void);
void zregex_print_test_match(Match *match_handle);
void zregex_print_bytecode(void *pattern_handle);
void zregex_print_ast(void *pattern_handle, ASTPrintOptions options);
void zregex_print_match(Match *match_handle);

const char *zregex_name_index(Match *match_handle, const char *name);
const char *zregex_id_index(Match *match_handle, size_t id);

const C_STYLE_OPTIONAL(size_t) zregex_name_to_id(void *pattern_handle, const char *name);
const char *zregex_id_to_name(void *pattern_handle, size_t id);
void zregex_destroy_name(const char *name);