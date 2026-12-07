/* Milestone 7: floats as COMP-2 (FLOAT-LONG), bit-cast through REDEFINES. */
__attribute__((noinline)) double area(double r) { return 3.14159265358979 * r * r; }
__attribute__((noinline)) float half(float f) { return f / 2.0f; }
int main(void) {
    double a = area(2.0);                 /* 12.566... */
    float h = half(59.0f);                /* 29.5 */
    return (int)a + (int)h + 1;           /* 12 + 29 + 1 */
}
