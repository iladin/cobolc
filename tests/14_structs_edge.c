/* Struct edge cases: packing, unions, arrays of structs, nested global
   initializers, pass/return by value. Layout must match clang's exactly,
   or the pointer walks below read garbage. */
int printf(const char *, ...);

typedef struct { char tag; int value; } loose;                        /* 8 bytes, padded */
typedef struct __attribute__((packed)) { char tag; int value; } tight; /* 5 bytes */
typedef union { int i; unsigned char b[4]; } pun;
typedef struct { const char *name; short code; long long big; char tail[3]; } entry;
typedef struct { int x, y; } pt;

entry table[] = {
    { "MOVE",    1, 10000000000LL, "ab" },
    { "PERFORM", 2, -5,            "cd" },
    { "GOBACK",  3, 7,             "ef" },
};
tight packed_arr[3] = { {'a', 100}, {'b', 200}, {'c', 300} };
struct { pt corners[2]; int id; } box = { { {1, 2}, {3, 4} }, 9 };

__attribute__((noinline)) pt add(pt a, pt b) { pt r = { a.x + b.x, a.y + b.y }; return r; }
__attribute__((noinline)) int sum_tight(const tight *t, int n) {
    int s = 0;
    for (int i = 0; i < n; i++) s += t[i].value + t[i].tag;
    return s;
}
__attribute__((noinline)) long long walk(const entry *e, int n) {
    long long s = 0;
    for (int i = 0; i < n; i++) { s += e[i].big + e[i].code; printf("%s:%c ", e[i].name, e[i].tail[1]); }
    printf("\n");
    return s;
}
pt gq = { 1, 2 };
/* byval: the callee owns a COPY. Scribbling on it must not touch gq. */
__attribute__((noinline)) int scribble(pt p) { p.x += 100; return p.x + p.y; }
__attribute__((noinline)) int punned(int v) { pun p; p.i = v; return p.b[0] + p.b[3]; }

int main(void) {
    int ok = 1;
    ok &= walk(table, 3) == 10000000002LL + 6;
    ok &= sum_tight(packed_arr, 3) == 600 + 'a' + 'b' + 'c';
    ok &= punned(0x05000007) == 12;                     /* little-endian bytes */
    pt s = add((pt){1, 2}, (pt){box.corners[1].x, box.corners[1].y});
    ok &= s.x == 4 && s.y == 6 && box.id == 9 && box.corners[0].y == 2;
    ok &= scribble(gq) == 103 && gq.x == 1;
    loose l[2] = { {'x', 1}, {'y', 2} };
    ok &= (char *)&l[1] - (char *)&l[0] == 8;
    printf("%s\n", ok ? "LAYOUT OK" : "LAYOUT BROKEN");
    return ok ? 42 : 1;
}
