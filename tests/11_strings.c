int printf(const char *, ...);
__attribute__((noinline)) void reverse(char *s) {
    int n = 0;
    while (s[n]) n++;
    for (int i = 0, j = n - 1; i < j; i++, j--) { char t = s[i]; s[i] = s[j]; s[j] = t; }
}
__attribute__((noinline)) int count(const char *s, char c) {
    int k = 0;
    for (; *s; s++) k += (*s == c);
    return k;
}
int main(void) {
    char word[] = "LOBOC";
    reverse(word);
    printf("%s\n", word);
    printf("%s|%s\n", "back\\slash \\n not newline", "100%% \\%d");   /* LLVM spells \\ as \\\\ */
    return count("DIVISION DIVISION DIVISION", 'I') * 4 + 6;   /* 9*4+6 */
}
