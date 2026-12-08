/* String constants that look like IR. The translator reads LLVM IR as text,
   so its own source (string literals such as "blockaddress(") once tripped
   its own scanners. Found when cobolc compiled itself (ROADMAP 23). */
int puts(const char *);

__attribute__((noinline)) static int count(const char *s, char c) {
    int n = 0;
    for (; *s; s++) n += *s == c;
    return n;
}

int main(void) {
    const char *a = "blockaddress(@main, %bb)";
    const char *b = "getelementptr (i8, ptr @x, i32 1) indirectbr ptr %p, [label %a]";
    const char *c = "ptrtoint (ptr blockaddress(";
    puts(a); puts(b); puts(c);
    return count(a, '(') + count(b, '(') + count(c, '(') + count(a, '%') * 39 - 1;
}
