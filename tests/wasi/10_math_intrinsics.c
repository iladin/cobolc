/* clang turns sin(x), exp(x), pow(x, y)... into LLVM intrinsics
 * (llvm.sin.f64, llvm.pow.f32, ...) unless errno matters, and it never does
 * on wasm32. cobolc calls musl's libm for them (gcc torture 20030125-1).
 * Printed to 12 significant digits: libms differ in the last bit.
 * Expected output: gcc -m32 -msse2 -mfpmath=sse with glibc's libm. */
#include <stdio.h>
#include <math.h>

__attribute__((noinline)) double f(double x) {
    return sin(x) + cos(x) * 2 + exp(x / 4) - log(x + 1) + log2(x + 3) + log10(x + 9) + exp2(x / 3) + pow(x, 1.5);
}
__attribute__((noinline)) float g(float x) {
    return sinf(x) + cosf(x) + expf(x / 4) + logf(x + 1) + powf(x, 0.5f) + floorf(x) + log2f(x + 1);
}

int main(void) {
    volatile double v[] = { 0.5, 1.25, 3.0, 10.0 };
    for (int i = 0; i < 4; i++)
        printf("%.12g %.6g\n", f(v[i]), (double)g((float)v[i]));
    printf("%.12g %.12g\n", sin(0.0) + floor(0.0), pow(2.0, 10.0));
    return 42;
}
