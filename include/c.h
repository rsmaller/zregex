// Basic headers that must be accessible to zregex's dynamic library for C interoperability.
#include <stddef.h>
#include <stdbool.h>
#include <stdint.h>

// The translate_c module in Zig cannot parse MinGW's fortified stdio.h header 
// due to a possible bug in its implementation, so the workaround is to provide 
// manual mingw impl of necessary io fns. stdio.h can be included in other
// implementations without issue.
#ifdef __MINGW32__     
    typedef struct _iobuf FILE;
    extern size_t fread(void *ptr, size_t size, size_t count, FILE *stream);
    extern int feof(FILE *fptr);
#else 
    #include <stdio.h>
#endif
