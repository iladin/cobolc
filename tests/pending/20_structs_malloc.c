/* A linked list on the bump allocator. free() is a no-op; enjoy. */
int printf(const char *, ...);
void *malloc(unsigned long);
void free(void *);
struct node;
typedef struct node { int value; struct node *next; } node;
int main(void) {
    node *head = 0;
    for (int i = 1; i <= 6; i++) {
        node *n = malloc(sizeof *n);
        n->value = i * i;
        n->next = head;
        head = n;
    }
    int s = 0;
    for (node *p = head; p; p = p->next) { printf("%d ", p->value); s += p->value; }
    printf("\n");
    return s - 49;   /* 91 - 49 */
}
