/* Variadic functions with mixed types: alignment padding between an int
   and a double, long long, pointers, va_copy, va_list forwarding, a call
   through a pointer, and a home-made printf built on va_arg. */
#include <stdarg.h>
int printf(const char *, ...);
int putchar(int);

__attribute__((noinline)) double vmix(const char *fmt, va_list ap) {
    double s = 0;
    for (; *fmt; fmt++) {
        switch (*fmt) {
        case 'i': s += va_arg(ap, int); break;
        case 'd': s += va_arg(ap, double); break;
        case 'L': s += (double)va_arg(ap, long long); break;
        case 's': { const char *p = va_arg(ap, const char *); while (*p) s += *p++; } break;
        }
    }
    return s;
}
__attribute__((noinline)) double mix(const char *fmt, ...) {
    va_list ap, again;
    va_start(ap, fmt);
    va_copy(again, ap);
    double a = vmix(fmt, ap), b = vmix(fmt, again);    /* both walks see the same args */
    va_end(again);
    va_end(ap);
    return a == b ? a : -1;
}

/* a tiny printf of our own: %d %x %s %c, written in C, compiled to COBOL */
static void put_uint(unsigned v, unsigned base) {
    char buf[16]; int n = 0;
    do { buf[n++] = "0123456789abcdef"[v % base]; v /= base; } while (v);
    while (n) putchar(buf[--n]);
}
__attribute__((noinline)) int myprintf(const char *f, ...) {
    va_list ap; va_start(ap, f);
    int count = 0;
    for (; *f; f++, count++) {
        if (*f != '%') { putchar(*f); continue; }
        switch (*++f) {
        case 'd': { int v = va_arg(ap, int); if (v < 0) { putchar('-'); v = -v; } put_uint(v, 10); } break;
        case 'x': put_uint(va_arg(ap, unsigned), 16); break;
        case 's': for (const char *s = va_arg(ap, const char *); *s; s++) putchar(*s); break;
        case 'c': putchar(va_arg(ap, int)); break;
        }
    }
    va_end(ap);
    return count;
}

int main(void) {
    double r = mix("idLsd", 7, 0.5, -3000000000LL, "AB", 1e3);     /* 7+.5-3e9+131+1000 */
    printf("%.1f\n", r);
    double (*fp)(const char *, ...) = mix;
    printf("%.2f\n", fp("did", 1.25, 2, 3.75));                      /* 7.00 */
    int n = myprintf("COBOL %s %d %x %c%c\n", "says", -42, 0xC0B01u, 'o', 'k');
    return n + 27;                                                    /* 15 + 27 */
}
