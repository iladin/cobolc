/* Csmith's minimal mode (-DCSMITH_MINIMAL) includes this, but Ubuntu's
 * libcsmith-dev doesn't ship it. ILP32, which is wasm32's model and
 * i386's (the native side of tools/fuzz.sh is gcc -m32). */
#ifndef COBOLC_CSMITH_STDINT
#define COBOLC_CSMITH_STDINT
typedef signed char        int8_t;
typedef short              int16_t;
typedef int                int32_t;
typedef long long          int64_t;
typedef unsigned char      uint8_t;
typedef unsigned short     uint16_t;
typedef unsigned int       uint32_t;
typedef unsigned long long uint64_t;
#endif
