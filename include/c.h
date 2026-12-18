// #include <stdio.h> // Excluded for now; will return once translate_c bug is fixed.
#include <stddef.h>
#include <stdbool.h>
#include <stdint.h>

typedef struct _iobuf FILE;
extern size_t fread(void *ptr, size_t size, size_t count, FILE *stream);
extern int feof(FILE *fptr);
