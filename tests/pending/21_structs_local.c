/* Milestone 4b: structs on the stack, nested, passed by pointer. */
typedef struct { int x, y; } point;
typedef struct { point lo, hi; char tag; long long area; } rect;
__attribute__((noinline)) void grow(rect *r, int d) { r->hi.x += d; r->hi.y += d; }
int main(void) {
    rect r = { {1, 2}, {4, 6}, 'R', 0 };
    grow(&r, 2);
    r.area = (long long)(r.hi.x - r.lo.x) * (r.hi.y - r.lo.y);   /* 5 * 6 = 30 */
    return (int)r.area + (r.tag == 'R') * 12;
}
