/* Callbacks, vtables, pointers to libc, and re-entrant dispatch. */
int printf(const char *, ...);
int putchar(int);

/* A hand-rolled qsort: the comparator is called through a pointer. */
__attribute__((noinline)) void sort(int *a, int n, int (*cmp)(const int *, const int *)) {
    for (int i = 1; i < n; i++)
        for (int j = i; j > 0 && cmp(&a[j - 1], &a[j]) > 0; j--) {
            int t = a[j]; a[j] = a[j - 1]; a[j - 1] = t;
        }
}
static int asc(const int *x, const int *y)  { return *x - *y; }
static int desc(const int *x, const int *y) { return *y - *x; }

/* A vtable, the way every C "object system" starts. */
typedef struct shape shape;
struct shape { const struct vt *vt; int a, b; };
struct vt { const char *name; int (*area)(const shape *); };
static int rect_area(const shape *s) { return s->a * s->b; }
static int tri_area(const shape *s)  { return s->a * s->b / 2; }
static const struct vt RECT = { "rect", rect_area }, TRI = { "tri", tri_area };

/* Dispatch re-entered: a callback that calls through another pointer. */
typedef int (*unop)(int);
static int twice(int x) { return 2 * x; }
static unop chosen = twice;
static int via(int x) { return chosen(x) + 1; }
__attribute__((noinline)) int apply(unop f, int x) { return f(x); }

__attribute__((noinline)) unop pick(int which) { return which ? via : twice; }

int main(void) {
    int v[6] = { 5, 3, 9, 1, 7, 2 };
    sort(v, 6, asc);
    for (int i = 0; i < 6; i++) printf("%d ", v[i]);
    sort(v, 6, desc);
    printf("| %d %d\n", v[0], v[5]);

    shape s[2] = { { &RECT, 3, 4 }, { &TRI, 6, 5 } };
    int total = 0;
    for (int i = 0; i < 2; i++) { total += s[i].vt->area(&s[i]); printf("%s ", s[i].vt->name); }
    printf("= %d\n", total);                                  /* 12 + 15 = 27 */

    int (*out)(int) = putchar;                                /* pointer into the COBOL libc */
    out('O'); out('K'); out('\n');

    int ok = apply(pick(1), 10) == 21 && apply(pick(0), 10) == 20;
    ok &= pick(0) == twice && pick(1) != pick(0) && pick(1) != 0;
    return ok ? total + 15 : 1;                               /* 42 */
}
