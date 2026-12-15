#include "../include/zregex.h"
#include <stdio.h>

int main(int argc, char **argv) {
    if (argc < 3) {
        printf("Please provide a string and pattern!\n");
        return -1;
    }
    zregex_init_c(stdout, fwrite);
    char *string_to_match = argv[2]; //"john.doe@gmail.com";
    char *pattern = argv[1];
    printf("String: %s, Pattern: %s\n", string_to_match, pattern); // So string and pattern print before errors.
    void *compiled_pattern = zregex_compile(pattern);
    printf("AST:\n");
    ASTPrintOptions x = { false };
    zregex_print_ast(compiled_pattern, x);
    printf("\nBytecode:\n");
    zregex_print_bytecode(compiled_pattern);
    printf("\nMatch against string %s:\n", string_to_match);
    MultiMatch *my_match = zregex_match_all(compiled_pattern, string_to_match);
    // zregex_print_test_match(my_match);
    // zregex_print_match(my_match);

    for (size_t i=0; i<my_match -> len; i++) {
        zregex_print_match(my_match->matches[i]);
    }

    // All defer statements down here!
    if (my_match != NULL) {
        zregex_destroy_multi_match(my_match);
    }
    zregex_destroy_pattern(compiled_pattern);
}
