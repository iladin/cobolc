/* Csmith's minimal mode wants these limits (see custom_stdint_x86.h). */
#ifndef COBOLC_CSMITH_LIMITS
#define COBOLC_CSMITH_LIMITS
#define INT8_MIN   (-128)
#define INT8_MAX   127
#define UINT8_MAX  255
#define INT16_MIN  (-32768)
#define INT16_MAX  32767
#define UINT16_MAX 65535
#define INT32_MIN  (-2147483647 - 1)
#define INT32_MAX  2147483647
#define UINT32_MAX 4294967295U
#define INT64_MIN  (-9223372036854775807LL - 1)
#define INT64_MAX  9223372036854775807LL
#define UINT64_MAX 18446744073709551615ULL
/* safe_math.h's float helpers use these without including anything */
#define FLT_MAX __FLT_MAX__
#define DBL_MAX __DBL_MAX__
#define fabsf __builtin_fabsf
#define fabs  __builtin_fabs
/* csmith_minimal.h calls printf (in a debug path) even with NO_PRINTF */
int printf(const char *, ...);
#endif
