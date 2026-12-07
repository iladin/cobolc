/* A small Forth, in C, compiled to COBOL. One interpreted language hosting
   another on a third. The Forth source below is the actual test program.

   Indirect-threaded-ish: a colon definition compiles to an array of cells;
   each cell is either a primitive (a C function pointer, so the COBOL side
   dispatches through cobolc_dispatch) or a call into another definition. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>

typedef long cell;
typedef void (*prim)(void);

enum { T_PRIM, T_COLON, T_VAR, T_CONST };
typedef struct word {
    char name[24];
    int type, immediate;
    prim fn;          /* T_PRIM */
    int body;         /* T_COLON: index into code[] */
    cell value;       /* T_VAR: address into mem[], T_CONST: value */
} word;

/* code cells: >= 0 is a word index, negative values are special ops */
enum { OP_LIT = -1, OP_BRANCH = -2, OP_0BRANCH = -3, OP_EXIT = -4,
       OP_DO = -5, OP_LOOP = -6, OP_DOTQ = -7, OP_I = -8, OP_PLOOP = -9 };

static word dict[160];  static int nwords;
static cell code[4096]; static int here;
static cell ds[256];    static int sp;          /* data stack */
static cell rs[256];    static int rp;          /* return stack */
static cell mem[256];   static int memtop;      /* VARIABLE storage */
static char strs[2048]; static int strtop;      /* ." strings */
static int compiling, cur_def;
static int cstack[64], csp;                     /* control-flow fixups */

static const char *src; static size_t pos;

static void push(cell v) { if (sp >= 256) { puts("stack overflow"); exit(3); } ds[sp++] = v; }
static cell pop(void)    { if (sp <= 0) { puts("stack underflow"); exit(4); } return ds[--sp]; }

/* ---- primitives ---- */
static void p_add(void)  { cell b = pop(); push(pop() + b); }
static void p_sub(void)  { cell b = pop(); push(pop() - b); }
static void p_mul(void)  { cell b = pop(); push(pop() * b); }
static void p_div(void)  { cell b = pop(); push(pop() / b); }
static void p_mod(void)  { cell b = pop(); push(pop() % b); }
static void p_dup(void)  { cell a = pop(); push(a); push(a); }
static void p_drop(void) { (void)pop(); }
static void p_swap(void) { cell b = pop(), a = pop(); push(b); push(a); }
static void p_over(void) { cell b = pop(), a = pop(); push(a); push(b); push(a); }
static void p_rot(void)  { cell c = pop(), b = pop(), a = pop(); push(b); push(c); push(a); }
static void p_eq(void)   { cell b = pop(); push(pop() == b ? -1 : 0); }
static void p_lt(void)   { cell b = pop(); push(pop() < b ? -1 : 0); }
static void p_gt(void)   { cell b = pop(); push(pop() > b ? -1 : 0); }
static void p_and(void)  { cell b = pop(); push(pop() & b); }
static void p_or(void)   { cell b = pop(); push(pop() | b); }
static void p_not(void)  { push(pop() == 0 ? -1 : 0); }
static void p_dot(void)  { printf("%ld ", pop()); }
static void p_emit(void) { putchar((int)pop()); }
static void p_cr(void)   { putchar('\n'); }
static void p_fetch(void){ push(mem[pop()]); }
static void p_store(void){ cell a = pop(); mem[a] = pop(); }
static void p_plusstore(void) { cell a = pop(); mem[a] += pop(); }
static void p_depth(void){ push(sp); }

static int find(const char *name) {
    for (int i = nwords - 1; i >= 0; i--)
        if (strcmp(dict[i].name, name) == 0) return i;
    return -1;
}
static int add_word(const char *name, int type) {
    word *w = &dict[nwords];
    memset(w, 0, sizeof *w);
    strncpy(w->name, name, sizeof w->name - 1);
    w->type = type;
    return nwords++;
}
static void add_prim(const char *name, prim fn) { dict[add_word(name, T_PRIM)].fn = fn; }

/* ---- the inner interpreter ---- */
static void execute(int wi);
static void run(int ip) {
    for (;;) {
        cell c = code[ip++];
        switch (c) {
        case OP_EXIT: return;
        case OP_LIT: push(code[ip++]); break;
        case OP_BRANCH: ip = (int)code[ip]; break;
        case OP_0BRANCH: { cell t = code[ip++]; if (pop() == 0) ip = (int)t; } break;
        case OP_DO: { cell start = pop(), limit = pop(); rs[rp++] = limit; rs[rp++] = start; } break;
        case OP_LOOP: case OP_PLOOP: {
            cell back = code[ip++];
            cell step = (c == OP_LOOP) ? 1 : pop();
            rs[rp - 1] += step;
            if (rs[rp - 1] < rs[rp - 2]) ip = (int)back; else rp -= 2;
        } break;
        case OP_I: push(rs[rp - 1]); break;
        case OP_DOTQ: { cell off = code[ip++]; fputs(strs + off, stdout); } break;
        default: execute((int)c); break;
        }
    }
}
static void execute(int wi) {
    word *w = &dict[wi];
    switch (w->type) {
    case T_PRIM:  w->fn(); break;
    case T_COLON: run(w->body); break;
    case T_VAR:   push(w->value); break;
    case T_CONST: push(w->value); break;
    }
}

/* ---- the outer interpreter ---- */
static int next_token(char *out, size_t cap) {
    while (src[pos] && isspace((unsigned char)src[pos])) pos++;
    if (!src[pos]) return 0;
    size_t n = 0;
    while (src[pos] && !isspace((unsigned char)src[pos])) {
        if (n + 1 < cap) out[n++] = (char)toupper((unsigned char)src[pos]);
        pos++;
    }
    out[n] = 0;
    return 1;
}
static void compile(cell c) { code[here++] = c; }

static int is_number(const char *t, cell *v) {
    char *end;
    *v = strtol(t, &end, 10);
    return *t && *end == 0;
}

static void interpret(const char *program) {
    char tok[64];
    src = program; pos = 0;
    while (next_token(tok, sizeof tok)) {
        cell v;
        if (strcmp(tok, ":") == 0) {
            next_token(tok, sizeof tok);
            cur_def = add_word(tok, T_COLON);
            dict[cur_def].body = here;
            dict[cur_def].type = -1;          /* hidden until ; (so RECURSE is explicit) */
            compiling = 1;
        } else if (strcmp(tok, ";") == 0) {
            compile(OP_EXIT); compiling = 0; dict[cur_def].type = T_COLON;
        } else if (strcmp(tok, "(") == 0) {
            while (src[pos] && src[pos] != ')') pos++;
            if (src[pos]) pos++;
        } else if (strcmp(tok, "VARIABLE") == 0) {
            next_token(tok, sizeof tok);
            dict[add_word(tok, T_VAR)].value = memtop++;
        } else if (strcmp(tok, "CONSTANT") == 0) {
            next_token(tok, sizeof tok);
            dict[add_word(tok, T_CONST)].value = pop();
        } else if (compiling && strcmp(tok, ".\"") == 0) {
            pos++;                                  /* skip the space after ." */
            int start = strtop;
            while (src[pos] && src[pos] != '"') strs[strtop++] = src[pos++];
            strs[strtop++] = 0;
            if (src[pos]) pos++;
            compile(OP_DOTQ); compile(start);
        } else if (compiling && strcmp(tok, "IF") == 0) {
            compile(OP_0BRANCH); cstack[csp++] = here; compile(0);
        } else if (compiling && strcmp(tok, "ELSE") == 0) {
            int ifslot = cstack[--csp];
            compile(OP_BRANCH); cstack[csp++] = here; compile(0);
            code[ifslot] = here;
        } else if (compiling && strcmp(tok, "THEN") == 0) {
            code[cstack[--csp]] = here;
        } else if (compiling && strcmp(tok, "DO") == 0) {
            compile(OP_DO); cstack[csp++] = here;
        } else if (compiling && (strcmp(tok, "LOOP") == 0 || strcmp(tok, "+LOOP") == 0)) {
            compile(tok[0] == '+' ? OP_PLOOP : OP_LOOP); compile(cstack[--csp]);
        } else if (compiling && strcmp(tok, "I") == 0) {
            compile(OP_I);
        } else if (compiling && strcmp(tok, "BEGIN") == 0) {
            cstack[csp++] = here;
        } else if (compiling && strcmp(tok, "UNTIL") == 0) {
            compile(OP_0BRANCH); compile(cstack[--csp]);
        } else if (compiling && strcmp(tok, "RECURSE") == 0) {
            compile(cur_def);
        } else {
            int wi = find(tok);
            if (wi >= 0 && dict[wi].type >= 0) {
                if (compiling) compile(wi); else execute(wi);
            } else if (is_number(tok, &v)) {
                if (compiling) { compile(OP_LIT); compile(v); } else push(v);
            } else {
                printf("\n%s ?\n", tok);
                exit(2);
            }
        }
    }
}

static const char *program =
    ": SQUARE ( n -- n*n ) DUP * ;\n"
    ": FACT ( n -- n! ) DUP 2 < IF DROP 1 ELSE DUP 1 - RECURSE * THEN ;\n"
    ": FIB ( n -- f ) DUP 2 < IF ELSE DUP 1 - RECURSE SWAP 2 - RECURSE + THEN ;\n"
    ": FIZZ ( n -- ) DUP 15 MOD 0 = IF DROP .\" FizzBuzz \" ELSE\n"
    "   DUP 3 MOD 0 = IF DROP .\" Fizz \" ELSE\n"
    "   DUP 5 MOD 0 = IF DROP .\" Buzz \" ELSE . THEN THEN THEN ;\n"
    ": FIZZBUZZ ( n -- ) 1 + 1 DO I FIZZ LOOP CR ;\n"
    ": STARS ( n -- ) 0 DO 42 EMIT LOOP ;\n"
    ": COUNTDOWN ( n -- ) BEGIN DUP . 1 - DUP 0 = UNTIL DROP .\" LIFTOFF\" CR ;\n"
    "VARIABLE TOTAL\n"
    ": SUMSQ ( n -- ) 0 TOTAL ! 1 + 1 DO I SQUARE TOTAL +! LOOP TOTAL @ ;\n"
    "42 CONSTANT ANSWER\n"
    ".\" placeholder\" \n";   /* replaced below: ." is compile-only */

int main(void) {
    add_prim("+", p_add);   add_prim("-", p_sub);   add_prim("*", p_mul);
    add_prim("/", p_div);   add_prim("MOD", p_mod); add_prim("DUP", p_dup);
    add_prim("DROP", p_drop); add_prim("SWAP", p_swap); add_prim("OVER", p_over);
    add_prim("ROT", p_rot); add_prim("=", p_eq);    add_prim("<", p_lt);
    add_prim(">", p_gt);    add_prim("AND", p_and); add_prim("OR", p_or);
    add_prim("0=", p_not);  add_prim(".", p_dot);   add_prim("EMIT", p_emit);
    add_prim("CR", p_cr);   add_prim("@", p_fetch); add_prim("!", p_store);
    add_prim("+!", p_plusstore); add_prim("DEPTH", p_depth);

    /* the definitions (minus the placeholder line) */
    char defs[1024];
    strcpy(defs, program);
    *strstr(defs, ".\" placeholder\"") = 0;
    interpret(defs);

    interpret(": BANNER 3 STARS .\"  FORTH, ON C, ON COBOL \" 3 STARS CR ; BANNER");
    interpret(": SHOWFACTS 11 1 DO I FACT . LOOP CR ; SHOWFACTS");
    interpret(": SHOWFIBS 16 0 DO I FIB . LOOP CR ; SHOWFIBS");
    interpret("15 FIZZBUZZ");
    interpret("5 COUNTDOWN");
    interpret(": REPORT .\" sum of squares 1..10 = \" 10 SUMSQ . CR ; REPORT");
    interpret(": EVENS 20 0 DO I . 2 +LOOP CR ; EVENS");
    interpret("1 2 3 ROT . . . CR");
    interpret("DEPTH . CR");

    /* exit code computed by Forth itself */
    interpret("ANSWER");
    return (int)pop();
}
