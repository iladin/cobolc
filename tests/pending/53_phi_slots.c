/* Milestone 26: phi values in slots, not memory.
 *
 * opt's reg2mem turned every phi, and every value used outside its block,
 * into an alloca: a store on one side of a branch and a load on the other,
 * through CC-MEM. Now a phi is a slot, and each edge into its block moves
 * the incoming value there, all of a block's phis at once (a swap must
 * swap). The shapes below are the ones that make that hard: swaps, edges
 * from conditional branches and switches (two cases, one target), loops
 * whose phis feed each other, phis of i64, double and structs, and
 * computed goto.
 *
 * The last check is the milestone itself: the stack frame of `deep` holds
 * its 16-byte buffer and nothing else, so consecutive frames are 16 bytes
 * apart in CC-MEM. Under reg2mem, its phis and its values that live across
 * the recursive call took stack slots too. (This one is about cobolc's
 * frames, not C: gcc's frames are another size.) */
int printf(const char *, ...);
void *memset(void *, int, unsigned long);

/* a, b = b, a + b: the two phis read each other's old values */
__attribute__((noinline)) unsigned fib(unsigned n) {
    unsigned a = 0, b = 1;
    while (n--) { unsigned t = a + b; a = b; b = t; }
    return a;
}

/* rotate three values k times: x, y, z = y, z, x */
__attribute__((noinline)) int rot3(int k, int x, int y, int z) {
    for (int i = 0; i < k; i++) { int t = x; x = y; y = z; z = t; }
    return x * 100 + y * 10 + z;
}

/* phis fed by a switch whose cases share a target, and by an if/else */
__attribute__((noinline)) long long classify(int n) {
    long long acc = 0;
    for (int i = 0; i < n; i++) {
        long long v;
        switch (i % 7) {
        case 0: case 3: v = 1000000000000LL; break;
        case 1: v = -i; break;
        case 2: case 5: case 6: v = (long long)i * i; break;
        default: v = 7; break;
        }
        acc = (i & 1) ? acc + v : acc - v / 2;
    }
    return acc;
}

/* doubles through phis */
__attribute__((noinline)) double newton(double x, int steps) {
    double g = x > 1 ? x / 2 : 1;
    for (int i = 0; i < steps; i++) g = (g + x / g) / 2;
    return g;
}

/* a struct value through a phi */
struct pair { int lo, hi; };
__attribute__((noinline)) struct pair minmax(const int *v, int n) {
    struct pair p = { v[0], v[0] };
    for (int i = 1; i < n; i++) {
        if (v[i] < p.lo) p = (struct pair){ v[i], p.hi };
        else if (v[i] > p.hi) p = (struct pair){ p.lo, v[i] };
    }
    return p;
}

/* computed goto, with values carried around the dispatch loop */
__attribute__((noinline)) int vm(const unsigned char *code) {
    static void *ops[] = { &&op_push, &&op_add, &&op_mul, &&op_swap, &&op_halt };
    int st[8], sp = 0, pc = 0;
    goto *ops[code[pc]];
op_push: st[sp++] = code[pc + 1]; pc += 2; goto *ops[code[pc]];
op_add:  sp--; st[sp - 1] += st[sp]; pc++; goto *ops[code[pc]];
op_mul:  sp--; st[sp - 1] *= st[sp]; pc++; goto *ops[code[pc]];
op_swap: { int t = st[sp - 1]; st[sp - 1] = st[sp - 2]; st[sp - 2] = t; } pc++; goto *ops[code[pc]];
op_halt: return st[sp - 1];
}

/* the frame: a buffer, a loop (phis), values live across the call */
static long frame_gap;
__attribute__((noinline)) int deep(int n, char *above) {
    char buf[16];
    int s = n;
    for (int i = 0; i < n; i++) s = s * 3 + i;
    memset(buf, n, sizeof buf);
    if (above) frame_gap = (long)(above - buf);
    int r = n > 0 ? deep(n - 1, buf) : 0;
    return r + s + buf[n & 15];
}

int main(void) {
    int bad = 0;
    unsigned char prog[] = { 0, 6, 0, 7, 2, 0, 2, 3, 1, 4 };   /* 6*7, then 2 + it, swapped */
    int v[] = { 5, -3, 12, 9, -8, 40, 0 };
    struct pair p = minmax(v, 7);
    if (fib(40) != 102334155u) { printf("fib %u\n", fib(40)); bad++; }
    if (rot3(4, 1, 2, 3) != 231) { printf("rot3 %d\n", rot3(4, 1, 2, 3)); bad++; }
    if (classify(100) != 6500000037834LL) { printf("classify %lld\n", classify(100)); bad++; }
    if (newton(2.0, 6) != 1.4142135623730949) { printf("newton %.17g\n", newton(2.0, 6)); bad++; }
    if (p.lo != -8 || p.hi != 40) { printf("minmax %d %d\n", p.lo, p.hi); bad++; }
    if (vm(prog) != 44) { printf("vm %d\n", vm(prog)); bad++; }
    int d = deep(10, 0);
    printf("frame %ld bytes\n", frame_gap);
    if (frame_gap != 16) bad++;
    return bad ? 1 : 42 + 0 * d;
}
