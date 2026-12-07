/* Defining (not just calling) a variadic function needs va_arg lowering. */
#include <stdarg.h>
__attribute__((noinline)) int sum(int n, ...) {
    va_list ap; va_start(ap, n);
    int s = 0;
    for (int i = 0; i < n; i++) s += va_arg(ap, int);
    va_end(ap);
    return s;
}
int main(void) { return sum(4, 10, 20, 5, 7); }
