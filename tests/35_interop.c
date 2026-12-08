/* Milestone 21: C and COBOL, calling each other.
 *
 * C -> COBOL: compound_interest() is a hand-written COBOL program in
 * 35_interop.cob (PROGRAM-ID ... AS "c_compound_interest"). It does what
 * COBOL is for: money in PIC S9(13)V99 COMP-3, rounded half-to-even each
 * year, which C has no type for. Arguments arrive in CC-ARG, the result
 * goes back in CC-RET, and a pointer is an offset into CC-MEM.
 *
 * COBOL -> C: ledger_report(), also COBOL, calls back into C's
 * sort_accounts(), which sorts through a C comparator (a function
 * pointer, so cobolc_dispatch too), then DISPLAYs the sorted report.
 * Expected numbers: Python's decimal module, ROUND_HALF_EVEN. */
int printf(const char *, ...);

struct account { int id; long long cents; };

long long compound_interest(long long cents, int rate_basis_points, int years);   /* COBOL */
void ledger_report(struct account *a, int n);                                      /* COBOL */

__attribute__((noinline)) int by_balance_desc(const struct account *x, const struct account *y) {
    return (x->cents < y->cents) - (x->cents > y->cents);
}

/* called from COBOL; sorts through a comparator, insertion-sort style */
void sort_accounts(struct account *a, int n, int (*cmp)(const struct account *, const struct account *)) {
    for (int i = 1; i < n; i++) {
        struct account k = a[i];
        int j = i - 1;
        while (j >= 0 && cmp(&a[j], &k) > 0) { a[j + 1] = a[j]; j--; }
        a[j + 1] = k;
    }
}

/* COBOL can't take a C function's address, so C hands it out */
int (*comparator(void))(const struct account *, const struct account *) { return by_balance_desc; }

struct account book[5] = { {101, 100000}, {102, 12345}, {103, 99999999}, {104, 50}, {105, 1000001} };

int main(void) {
    volatile int years = 10, rate = 375;          /* 3.75% a year */
    for (int i = 0; i < 5; i++) {
        long long before = book[i].cents;
        book[i].cents = compound_interest(before, rate, years);
        printf("C: account %d: %lld -> %lld cents\n", book[i].id, before, book[i].cents);
    }
    ledger_report(book, 5);
    printf("C: top account is %d\n", book[0].id);
    return book[0].id == 103 && book[4].id == 104 ? 42 : 1;
}
