int printf(const char *, ...);
__attribute__((noinline)) const char *verb(int n) {
    switch (n) {
    case 0: return "MOVE";
    case 1: return "ADD";
    case 2: return "SUBTRACT";
    case 7: return "PERFORM";
    case -3: return "ALTER";
    default: return "GO TO";
    }
}
__attribute__((noinline)) int score(int n) {
    switch (n) { case 1: return 10; case 2: return 20; case 3: return 12; default: return 0; }
}
/* Side effects defeat clang's lookup-table trick, so this one becomes EVALUATE. */
__attribute__((noinline)) int dispatch(int op) {
    switch (op) {
    case 1:  return printf("ADD ");
    case 2:  return printf("SUBTRACT ");
    case 3:  return printf("MULTIPLY ");
    case 99: return printf("ALTER ");
    default: return printf("? ");
    }
}
int main(void) {
    int n = dispatch(1) + dispatch(3) + dispatch(99) + dispatch(5);  /* 4+9+6+2 */
    printf("= %d\n", n);
    for (int i = -3; i <= 7; i += 5) printf("%d %s\n", i, verb(i));
    printf("%s\n", verb(7));
    return score(1) + score(2) + score(3) + n - 21;
}
