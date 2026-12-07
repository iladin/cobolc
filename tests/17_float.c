/* Milestone 7: floats. Bits live in ordinary slots; the math is softfloat.cob. */
int printf(const char *, ...);
float tbl[4] = { 1.5f, -0.25f, 3.1f, 1e-40f };          /* last one is a float subnormal */
double scale = 2.5, neg_zero = -0.0;
__attribute__((noinline)) double area(double r) { return 3.14159265358979 * r * r; }
__attribute__((noinline)) float half(float f) { return f / 2.0f; }
__attribute__((noinline)) double mean(const float *v, int n) {
    double s = 0;
    for (int i = 0; i < n; i++) s += v[i];
    return s / n;
}
int main(void) {
    double a = area(2.0);                 /* 12.566... */
    float h = half(59.0f);                /* 29.5 */
    printf("%.6f %.2f %.4f %f\n", a, (double)h, mean(tbl, 3) * scale, neg_zero);
    printf("%d %d\n", tbl[3] > 0.0f, tbl[3] * 1e30f < 1e-9f);
    return (int)a + (int)h + 1;           /* 12 + 29 + 1 */
}
