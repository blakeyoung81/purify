#ifndef MATCH_H
#define MATCH_H
#include <stddef.h>
#include <stdint.h>

/// One step of a compiled byte pattern. The scanner tries it with backtracking.
enum { MT_BYTE = 0, MT_SET = 1, MT_ANY = 2, MT_SPLIT = 3, MT_JUMP = 4, MT_DONE = 5 };
typedef struct { uint8_t kind, value, mask, fold; int32_t x, y; } mt_op;
typedef struct { uint64_t bits[4]; } mt_set;

typedef struct {
    int32_t ops;            // where its steps start
    int32_t before_min, before_max;   // bytes between the start of a match and the anchor
    int32_t string;         // the string this belongs to
    uint8_t fullword;       // 1 plain, 2 two bytes per letter
} mt_pattern;

typedef struct { int32_t string; int32_t length; int64_t at; } mt_hit;

typedef struct mt_scanner mt_scanner;
/// anchors: 2 to 4 bytes each, packed first byte highest, already lowercase.
mt_scanner *mt_make(const mt_op *ops, size_t nops, const mt_set *sets, size_t nsets, const mt_pattern *patterns,
                    const uint32_t *anchors, const uint8_t *lengths, size_t npatterns, int32_t nstrings);
void mt_free(mt_scanner *s);
/// Finds every string in the data. Returns how many hits were written, sorted by nothing. At most `each` per string.
size_t mt_scan(const mt_scanner *s, const uint8_t *data, size_t length, mt_hit *hits, size_t room, int32_t each);
#endif
