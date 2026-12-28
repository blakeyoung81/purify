#include "match.h"
#include <stdlib.h>
#include <string.h>

struct mt_scanner {
    mt_op *ops; mt_set *sets; mt_pattern *patterns; size_t npatterns; int32_t nstrings;
    uint32_t *anchors; uint8_t *lengths;
    uint8_t *maybe;          // one bit for each 20-bit hash of four bytes
    int32_t *heads, *next;   // four-byte anchors by hash
    int32_t *pairs;          // two-byte anchors, by both bytes
    int32_t *pair_next;
    uint8_t pair_maybe[8192];

};
static uint8_t lower[256];
#define HASH(w) (((w) * 2654435761u) >> 12)
#define BUCKETS (1u << 20)

mt_scanner *mt_make(const mt_op *ops, size_t nops, const mt_set *sets, size_t nsets, const mt_pattern *patterns,
                    const uint32_t *anchors, const uint8_t *lengths, size_t n, int32_t nstrings) {
    for (int i = 0; i < 256; i++) lower[i] = (i >= 'A' && i <= 'Z') ? i + 32 : i;
    mt_scanner *s = calloc(1, sizeof *s);
    s->ops = malloc((nops + 1) * sizeof *ops); memcpy(s->ops, ops, nops * sizeof *ops);
    s->sets = malloc((nsets + 1) * sizeof *sets); if (nsets) memcpy(s->sets, sets, nsets * sizeof *sets);
    s->patterns = malloc((n + 1) * sizeof *patterns); memcpy(s->patterns, patterns, n * sizeof *patterns);
    s->anchors = malloc((n + 1) * 4); memcpy(s->anchors, anchors, n * 4);
    s->lengths = malloc(n + 1); memcpy(s->lengths, lengths, n);
    s->npatterns = n; s->nstrings = nstrings;
    s->maybe = calloc(BUCKETS / 8, 1); s->heads = malloc(BUCKETS * 4); memset(s->heads, 0xff, BUCKETS * 4);
    s->next = malloc((n + 1) * 4); s->pairs = malloc(65536 * 4); memset(s->pairs, 0xff, 65536 * 4); s->pair_next = malloc((n + 1) * 4);
    for (size_t i = 0; i < n; i++) {
        if (lengths[i] == 4) { uint32_t h = HASH(anchors[i]); s->maybe[h >> 3] |= 1 << (h & 7); s->next[i] = s->heads[h]; s->heads[h] = (int32_t)i; }
        else { uint32_t p = lengths[i] == 3 ? anchors[i] >> 8 : anchors[i]; s->pair_next[i] = s->pairs[p]; s->pairs[p] = (int32_t)i; s->pair_maybe[p >> 3] |= 1 << (p & 7); }
    }
    return s;
}
void mt_free(mt_scanner *s) {
    if (!s) return;
    free(s->ops); free(s->sets); free(s->patterns); free(s->anchors); free(s->lengths); free(s->maybe); free(s->heads); free(s->next); free(s->pairs); free(s->pair_next); free(s);
}

/// Length of the match starting at `at`, or -1.
static int64_t run(const mt_scanner *s, int32_t pc, const uint8_t *d, size_t n, size_t at) {
    struct { int32_t pc; size_t p; } stack[512]; int depth = 0; size_t p = at; int budget = 4000000;
    for (;;) {
        if (--budget == 0) return -1;
        const mt_op *o = &s->ops[pc]; int ok = 1;
        switch (o->kind) {
            case MT_BYTE: ok = p < n && ((o->fold ? lower[d[p]] : d[p]) & o->mask) == o->value; p++; pc++; break;
            case MT_SET: ok = p < n && (s->sets[o->x].bits[d[p] >> 6] >> (d[p] & 63) & 1); p++; pc++; break;
            case MT_ANY: ok = p < n; p++; pc++; break;
            case MT_SPLIT: if (depth < 512) { stack[depth].pc = o->y; stack[depth].p = p; depth++; } pc = o->x; break;
            case MT_JUMP: pc = o->x; break;
            default: return (int64_t)(p - at);
        }
        if (!ok) { if (!depth) return -1; depth--; pc = stack[depth].pc; p = stack[depth].p; }
    }
}
static int word(uint8_t c) { return (c >= '0' && c <= '9') || (lower[c] >= 'a' && lower[c] <= 'z'); }
static int alone(uint8_t kind, const uint8_t *d, size_t n, size_t at, size_t len) {
    if (kind == 1) return !(at > 0 && word(d[at - 1])) && !(at + len < n && word(d[at + len]));
    return !(at > 1 && d[at - 1] == 0 && word(d[at - 2])) && !(at + len + 1 < n && d[at + len + 1] == 0 && word(d[at + len]));
}

size_t mt_scan(const mt_scanner *s, const uint8_t *d, size_t n, mt_hit *hits, size_t room, int32_t each) {
    if (n < 2) return 0;
    int32_t *count = calloc(s->nstrings + 1, 4); size_t used = 0;
    uint32_t w = lower[d[0]];
    #define TRY(i, first) do { const mt_pattern *p = &s->patterns[i]; if (count[p->string] >= each) break; \
        for (int64_t b = p->before_min; b <= p->before_max; b++) { int64_t at = (int64_t)(first) - b; if (at < 0) break; \
            int64_t len = run(s, p->ops, d, n, (size_t)at); \
            if (len >= 0 && (!p->fullword || alone(p->fullword, d, n, (size_t)at, (size_t)len)) && used < room) { hits[used].string = p->string; hits[used].at = at; hits[used].length = (int32_t)len; used++; count[p->string]++; } } } while (0)
    for (size_t i = 1; i < n; i++) {
        w = (w << 8) | lower[d[i]];
        uint32_t p2 = w & 0xffff;
        if (s->pair_maybe[p2 >> 3] >> (p2 & 7) & 1) for (int32_t k = s->pairs[p2]; k >= 0; k = s->pair_next[k]) {
            if (s->lengths[k] == 3 && (i + 1 >= n || lower[d[i + 1]] != (s->anchors[k] & 0xff))) continue;
            TRY(k, i - 1);
        }
        if (i < 3) continue;
        uint32_t h = HASH(w);
        if (s->maybe[h >> 3] >> (h & 7) & 1) for (int32_t k = s->heads[h]; k >= 0; k = s->next[k]) if (s->anchors[k] == w) TRY(k, i - 3);
    }
    free(count);
    return used;
}
