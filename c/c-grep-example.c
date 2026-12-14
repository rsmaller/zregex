#include "../include/zregex.h"
#include <stdio.h>

int main(int argc, char **argv) {
    if (argc < 3) {
        printf("Please provide a file path and pattern!\n");
        return -1;
    }
    zregex_init_c(stdout, fwrite);
    char *file_to_match = argv[2]; //"john.doe@gmail.com";
    char *pattern = argv[1];
    printf("File: %s, Pattern: %s\n", file_to_match, pattern); // So file and pattern print before errors.
    void *compiled_pattern = zregex_compile(pattern);
    printf("AST:\n");
    ASTPrintOptions x = { false };
    zregex_print_ast(compiled_pattern, x);
    printf("\nBytecode:\n");
    zregex_print_bytecode(compiled_pattern);
    printf("\nMatch against file %s:\n", file_to_match);
    FILE *file = fopen(file_to_match, "rb");
    if (file == NULL)
    {
        printf("File not found!\n");
        return -1;
    }
    Match *my_match = zregex_match_file(compiled_pattern, file);
    fclose(file);
    if (my_match != NULL) {
        const char *match_str = zregex_name_index(my_match, "test");
        if (match_str != NULL) {
            printf("Testing match name \"test\": \"%s\"\n", match_str);
        } else {
            printf("Testing match name \"test\": <NULL>\n");
        }
        const C_STYLE_OPTIONAL(size_t) match_id_container = zregex_name_to_id(compiled_pattern, "test");
        if (match_id_container.present) {
            printf("Testing id fetch from name \"test\": %zu\n", match_id_container.value);
        } else {
            printf("Testing id fetch from name \"test\": NULL\n");
        }
        for (size_t id=0; id<my_match->group_count; id++) {
            printf("Group %zu", id);
            const char *name = zregex_id_to_name(compiled_pattern, id);
            if (name != NULL) {
                printf(" <%s>", name);
                zregex_destroy_name(name);
            }
            printf(": ");
            const char *item = zregex_id_index(my_match, id);
            if (item != NULL) {
                printf("\"%s\"\n", item);
            } else {
                printf("<NULL>\n");
            }
        }
    }

    // All defer statements down here!
    if (my_match != NULL) {
        zregex_destroy_match(my_match);
    }
    zregex_destroy_pattern(compiled_pattern);
}
