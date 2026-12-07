int printf(const char *, ...);
int counter = 40;
static const int table[5] = {3, 1, 4, 1, 5};
const char *names[] = {"MOVE", "PERFORM", "GOBACK"};
char buf[16];
__attribute__((noinline)) void bump(void) { counter++; }
int main(void) {
    bump(); bump();
    int s = 0;
    for (int i = 0; i < 5; i++) s += table[i];          /* 14 */
    for (int i = 0; i < 3; i++) printf("%s ", names[i]);
    printf("\n");
    for (int i = 0; i < 5; i++) buf[i] = 'A' + i;        /* zero-initialized tail */
    printf("%s\n", buf);
    return counter + s - 14;                             /* 42 */
}
