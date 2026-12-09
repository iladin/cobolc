/* long double under --wasi: musl's own printf and strtold, whose long
 * double arithmetic is compiler-rt's soft-float, all of it compiled to
 * COBOL. Expected output: gcc on x86-64, __float128 and libquadmath. */
#include <stdio.h>
#include <stdlib.h>

typedef unsigned long long ull;
static void bits(const char *what, long double v) {
    union { long double v; ull u[2]; } x = { v };
    printf("%s %016llx%016llx\n", what, x.u[1], x.u[0]);
}

int main(void) {
    volatile double one = 1.0;
    long double third = one / 3.0L, big = 1e4000L * one, tiny = 1e-4950L * one;
    printf("%.33Lf|%.30Le|%Lg|%Lg|%Le\n", third, third, third, big, tiny);
    printf("%.2Lf|%Lf|%+.5Le|%10.3Lg|\n", 1e30L * one, -0.0L * one, 6.02214076e23L * one, 2.5L * one);
    bits("0.1", strtold("0.1", 0));
    bits("pi", strtold("3.14159265358979323846264338327950288419716939937510", 0));
    bits("max", strtold("1.18973149535723176508575932662800702e4932", 0));
    bits("sub", strtold("6.5e-4966", 0));
    return 42;
}
