/* Milestone 13: computed goto (`indirectbr` + `blockaddress`).
 * GCC's "labels as values", the trick behind every fast bytecode VM,
 * including Lua's LUA_USE_JUMPTABLE. In COBOL a label's address is a
 * number, and `goto *p` is an EVALUATE of GO TOs. */
int printf(const char *, ...);

enum { HALT, INC, DBL, DEC, SAY };
/* not const, not static: clang must not fold the program away */
unsigned char prog[] = { INC, INC, INC, INC, INC, SAY, DBL, DBL, SAY, INC, DBL, SAY, DEC, INC, HALT };

__attribute__((noinline)) int run(const unsigned char *pc) {
    static void *const ops[] = { &&op_halt, &&op_inc, &&op_dbl, &&op_dec, &&op_say };
    int acc = 0;
#define NEXT goto *ops[*pc++]
    NEXT;
op_inc: acc++;      NEXT;
op_dbl: acc *= 2;   NEXT;
op_dec: acc--;      NEXT;
op_say: printf("acc=%d\n", acc); NEXT;
op_halt: return acc;
}

/* label addresses as ordinary call arguments: blockaddress as an operand */
__attribute__((noinline)) void *choose(void *a, void *b, int which) { return which ? a : b; }
__attribute__((noinline)) int pick(int which) {
    goto *choose(&&yes, &&no, which);
yes: return 2;
no:  return 1;
}

int main(void) {
    volatile int one = 1, zero = 0;
    int acc = run(prog);
    printf("pick: %d %d\n", pick(one), pick(zero));
    return acc == 42 && pick(one) == 2 && pick(zero) == 1 ? 42 : 1;
}
