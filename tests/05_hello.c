/* No headers on wasm32 without a sysroot, so we declare what we use. */
int puts(const char *);
int main(void) {
    puts("Hello from COBOL.");
    puts("IDENTIFICATION DIVISION. PROGRAM-ID. JOKE.");
    return 42;
}
