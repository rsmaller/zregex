#include <stddef.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef __MINGW32__ // translate_c module in Zig cannot parse stdio.h due to fortfication. Workaround is to provide manual mingw impl of necessary io fns.
    typedef struct _iobuf FILE;
    extern size_t fread(void *ptr, size_t size, size_t count, FILE *stream);
    extern int feof(FILE *fptr);
#else 
    #include <stdio.h>
#endif
