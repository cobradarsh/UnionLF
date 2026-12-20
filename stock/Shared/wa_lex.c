/*  wa_lex.c — see wa_lex.h.  */

#include "wa_lex.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define WA_MAXLEN 30          // letters in the longest word kept
#define WA_SHAPE 48           // points a path is resampled to for its shape
#define WA_NEAR 1.3f          // keys this near (in key pitches) to where a swipe starts or ends are tried as its ends
#define WA_PASS 1.0f          // a word's letter counts as passed when the path comes this near its key
// The score of a swiped word (lower is better), tuned on made-up swipes (stock/tools/lex_test.c):
#define WA_W_SHAPE 3.0f       // how far the path is from the word's own path, point by point
#define WA_W_PASS 2.0f        // how near the path came to each letter
#define WA_W_LENGTH 10.0f     // how much longer or shorter the path is than the word's
#define WA_W_START 0.5f       // where the finger came down
#define WA_W_END 0.5f         // where it lifted
#define WA_W_FREQ 0.006f      // the head start a common word gets
#define WA_C_FREQ 0.035f      // corrections: a frequency step, against the cost of one slip (about 2 to 5)
#define WA_C_SECOND 1.0f      // corrections: what a second slip in one word costs on top

struct WALex {
    char *text; size_t ntext, captext;          // each word as written ("I'm"), ending in a 0
    char *plain; size_t nplain, capplain;       // the same word in lower-case letters only ("im")
    uint32_t *off, *poff;                       // where word i starts in text and in plain
    uint8_t *freq;
    int32_t *next;                              // the next word with the same letters, or -1
    int n, cap;
    int32_t *hash; uint32_t hcap;               // letters -> the first word with them (-1 = empty slot)
    int32_t *sorted;                            // all words in the order of their letters, for completions
    int32_t bstart[26 * 26 + 1];                // swipe: words by first and last letter
    int32_t *bids;
    int dirty;                                  // sorted and bids need rebuilding
};

static uint32_t wa_hash(const char *s) {
    uint32_t h = 2166136261u;
    while (*s) { h ^= (uint8_t)*s++; h *= 16777619u; }
    return h;
}

// Lower-case letters only. -1 when anything but letters, apostrophes and hyphens is in it, or it is too long.
static int wa_plain(const char *w, char *out) {
    int n = 0;
    for (const unsigned char *p = (const unsigned char *)w; *p; p++) {
        unsigned char c = *p;
        if (c >= 'A' && c <= 'Z') c = (unsigned char)(c - 'A' + 'a');
        if (c >= 'a' && c <= 'z') {
            if (n >= WA_MAXLEN) return -1;
            out[n++] = (char)c;
        } else if (c != '\'' && c != '-') return -1;
    }
    out[n] = 0;
    return n;
}

static int wa_lower_equal(const char *a, const char *b) {
    for (;; a++, b++) {
        unsigned char x = (unsigned char)*a, y = (unsigned char)*b;
        if (x >= 'A' && x <= 'Z') x = (unsigned char)(x - 'A' + 'a');
        if (y >= 'A' && y <= 'Z') y = (unsigned char)(y - 'A' + 'a');
        if (x != y) return 0;
        if (!x) return 1;
    }
}

static int wa_grow(void **p, size_t elem, size_t *cap, size_t need) {
    if (need <= *cap) return 1;
    size_t c = *cap ? *cap : 1024;
    while (c < need) c *= 2;
    void *q = realloc(*p, c * elem);
    if (!q) return 0;
    *p = q;
    *cap = c;
    return 1;
}

static int32_t *wa_slot(const WALex *lex, const char *plain) {
    uint32_t mask = lex->hcap - 1, i = wa_hash(plain) & mask;
    for (;;) {
        int32_t id = lex->hash[i];
        if (id < 0 || strcmp(lex->plain + lex->poff[id], plain) == 0) return &lex->hash[i];
        i = (i + 1) & mask;
    }
}

static int wa_rehash(WALex *lex, uint32_t cap) {
    int32_t *h = malloc(sizeof(int32_t) * cap);
    if (!h) return 0;
    for (uint32_t i = 0; i < cap; i++) h[i] = -1;
    free(lex->hash);
    lex->hash = h;
    lex->hcap = cap;
    for (int id = 0; id < lex->n; id++) {          // chains are rebuilt in the order the words came
        const char *pl = lex->plain + lex->poff[id];
        int32_t *s = wa_slot(lex, pl);
        lex->next[id] = -1;
        if (*s < 0) *s = id;
        else {
            int32_t t = *s;
            while (lex->next[t] >= 0) t = lex->next[t];
            lex->next[t] = id;
        }
    }
    return 1;
}

static int wa_append(WALex *lex, const char *word, const char *plain, int f) {
    size_t wl = strlen(word) + 1, pl = strlen(plain) + 1;
    size_t cap = (size_t)lex->cap;
    if (!wa_grow((void **)&lex->text, 1, &lex->captext, lex->ntext + wl)) return -1;
    if (!wa_grow((void **)&lex->plain, 1, &lex->capplain, lex->nplain + pl)) return -1;
    if ((size_t)lex->n + 1 > cap) {
        size_t c1 = cap, c2 = cap, c3 = cap, c4 = cap;
        if (!wa_grow((void **)&lex->off, sizeof(uint32_t), &c1, (size_t)lex->n + 1)) return -1;
        if (!wa_grow((void **)&lex->poff, sizeof(uint32_t), &c2, (size_t)lex->n + 1)) return -1;
        if (!wa_grow((void **)&lex->freq, 1, &c3, (size_t)lex->n + 1)) return -1;
        if (!wa_grow((void **)&lex->next, sizeof(int32_t), &c4, (size_t)lex->n + 1)) return -1;
        lex->cap = (int)c1;
    }
    int id = lex->n++;
    memcpy(lex->text + lex->ntext, word, wl);
    memcpy(lex->plain + lex->nplain, plain, pl);
    lex->off[id] = (uint32_t)lex->ntext;
    lex->poff[id] = (uint32_t)lex->nplain;
    lex->ntext += wl;
    lex->nplain += pl;
    lex->freq[id] = (uint8_t)(f < 0 ? 0 : f > 255 ? 255 : f);
    lex->next[id] = -1;
    lex->dirty = 1;
    return id;
}

static int wa_link(WALex *lex, int id) {
    if ((uint32_t)lex->n * 2 > lex->hcap) return wa_rehash(lex, lex->hcap ? lex->hcap * 2 : 1u << 17);
    int32_t *s = wa_slot(lex, lex->plain + lex->poff[id]);
    if (*s < 0) *s = id;
    else {
        int32_t t = *s;
        while (lex->next[t] >= 0) t = lex->next[t];
        lex->next[t] = id;
    }
    return 1;
}

// ── completions need the words in the order of their letters; swipes need them by first and last letter ──

static int wa_cmp(const WALex *lex, int32_t a, int32_t b) {
    int c = strcmp(lex->plain + lex->poff[a], lex->plain + lex->poff[b]);
    return c ? c : (lex->freq[b] - lex->freq[a]);
}

static void wa_sort(const WALex *lex, int32_t *v, int32_t *tmp, int n) {      // merge sort, bottom up
    for (int w = 1; w < n; w *= 2) {
        for (int i = 0; i < n; i += 2 * w) {
            int a = i, am = i + w < n ? i + w : n, b = am, bm = i + 2 * w < n ? i + 2 * w : n, k = i;
            while (a < am && b < bm) tmp[k++] = wa_cmp(lex, v[a], v[b]) <= 0 ? v[a++] : v[b++];
            while (a < am) tmp[k++] = v[a++];
            while (b < bm) tmp[k++] = v[b++];
        }
        memcpy(v, tmp, sizeof(int32_t) * (size_t)n);
    }
}

static int wa_rebuild(WALex *lex) {
    if (!lex->dirty) return 1;
    int n = lex->n;
    int32_t *s = realloc(lex->sorted, sizeof(int32_t) * (size_t)(n ? n : 1));
    int32_t *tmp = malloc(sizeof(int32_t) * (size_t)(n ? n : 1));
    int32_t *b = realloc(lex->bids, sizeof(int32_t) * (size_t)(n ? n : 1));
    if (!s || !tmp || !b) { free(tmp); if (s) lex->sorted = s; if (b) lex->bids = b; return 0; }
    lex->sorted = s;
    lex->bids = b;
    for (int i = 0; i < n; i++) s[i] = i;
    wa_sort(lex, s, tmp, n);
    free(tmp);
    memset(lex->bstart, 0, sizeof(lex->bstart));
    for (int i = 0; i < n; i++) {
        const char *pl = lex->plain + lex->poff[i];
        size_t len = strlen(pl);
        if (len < 2) continue;
        lex->bstart[(pl[0] - 'a') * 26 + (pl[len - 1] - 'a') + 1]++;
    }
    for (int k = 0; k < 26 * 26; k++) lex->bstart[k + 1] += lex->bstart[k];
    int32_t fill[26 * 26];
    memcpy(fill, lex->bstart, sizeof(fill));
    for (int i = 0; i < n; i++) {
        const char *pl = lex->plain + lex->poff[i];
        size_t len = strlen(pl);
        if (len < 2) continue;
        b[fill[(pl[0] - 'a') * 26 + (pl[len - 1] - 'a')]++] = i;
    }
    lex->dirty = 0;
    return 1;
}

// ── the list ──

WALex *wa_lex_create(const char *text, size_t length) {
    WALex *lex = calloc(1, sizeof(WALex));
    if (!lex) return NULL;
    char word[128], plain[WA_MAXLEN + 1];
    size_t i = 0;
    while (i < length) {
        size_t e = i;
        while (e < length && text[e] != '\n') e++;
        size_t tab = i;
        while (tab < e && text[tab] != '\t') tab++;
        if (e > i && text[i] != '#' && tab < e && tab - i < sizeof(word)) {
            memcpy(word, text + i, tab - i);
            word[tab - i] = 0;
            int f = atoi(text + tab + 1);           // stops at the end of the number
            if (wa_plain(word, plain) > 0 && wa_append(lex, word, plain, f) < 0) { wa_lex_free(lex); return NULL; }
        }
        i = e + 1;
    }
    uint32_t cap = 1u << 10;
    while (cap < (uint32_t)lex->n * 2 + 2) cap *= 2;
    if (!wa_rehash(lex, cap) || !wa_rebuild(lex)) { wa_lex_free(lex); return NULL; }
    return lex;
}

void wa_lex_free(WALex *lex) {
    if (!lex) return;
    free(lex->text); free(lex->plain); free(lex->off); free(lex->poff); free(lex->freq); free(lex->next);
    free(lex->hash); free(lex->sorted); free(lex->bids);
    free(lex);
}

int wa_lex_count(const WALex *lex) { return lex ? lex->n : 0; }

int wa_lex_find(const WALex *lex, const char *word) {
    char plain[WA_MAXLEN + 1];
    if (!lex || !word || wa_plain(word, plain) <= 0) return -1;
    for (int32_t id = *wa_slot(lex, plain); id >= 0; id = lex->next[id])
        if (wa_lower_equal(lex->text + lex->off[id], word)) return id;
    return -1;
}

int wa_lex_add(WALex *lex, const char *word, int frequency) {
    char plain[WA_MAXLEN + 1];
    if (!lex || !word || strlen(word) >= 64 || wa_plain(word, plain) <= 0) return -1;
    int id = wa_lex_find(lex, word);
    if (id >= 0) {
        if (frequency > lex->freq[id]) lex->freq[id] = (uint8_t)(frequency > 255 ? 255 : frequency);
        return id;
    }
    id = wa_append(lex, word, plain, frequency);
    if (id < 0 || !wa_link(lex, id)) return -1;
    return id;
}

const char *wa_lex_word(const WALex *lex, int id) { return (lex && id >= 0 && id < lex->n) ? lex->text + lex->off[id] : ""; }
int wa_lex_frequency(const WALex *lex, int id) { return (lex && id >= 0 && id < lex->n) ? lex->freq[id] : 0; }

// ── the best few, kept in order ──

typedef struct { int n, max; int id[64]; float v[64]; } WABest;      // v: lower is better

static void wa_best_put(WABest *b, int id, float v) {
    for (int i = 0; i < b->n; i++)
        if (b->id[i] == id) {                       // seen: keep the better one
            if (v >= b->v[i]) return;
            memmove(&b->id[i], &b->id[i + 1], sizeof(int) * (size_t)(b->n - i - 1));
            memmove(&b->v[i], &b->v[i + 1], sizeof(float) * (size_t)(b->n - i - 1));
            b->n--;
            break;
        }
    if (b->n == b->max && v >= b->v[b->n - 1]) return;
    int i = b->n < b->max ? b->n++ : b->n - 1;
    while (i > 0 && b->v[i - 1] > v) { b->id[i] = b->id[i - 1]; b->v[i] = b->v[i - 1]; i--; }
    b->id[i] = id;
    b->v[i] = v;
}

// ── swipes ──

// count points (x,y pairs) to `want` points spaced evenly along the path; returns the path's length
static float wa_resample(const float *p, int count, float *out, int want) {
    float total = 0;
    for (int i = 1; i < count; i++) total += hypotf(p[2 * i] - p[2 * i - 2], p[2 * i + 1] - p[2 * i - 1]);
    if (count < 2 || total < 1e-6f) {
        for (int k = 0; k < want; k++) { out[2 * k] = p[0]; out[2 * k + 1] = p[1]; }
        return total;
    }
    int seg = 1;
    float done = 0, segLen = hypotf(p[2] - p[0], p[3] - p[1]);
    for (int k = 0; k < want; k++) {
        float t = total * (float)k / (float)(want - 1);
        while (seg < count - 1 && done + segLen < t) {
            done += segLen;
            seg++;
            segLen = hypotf(p[2 * seg] - p[2 * seg - 2], p[2 * seg + 1] - p[2 * seg - 1]);
        }
        float u = segLen > 1e-6f ? (t - done) / segLen : 0;
        if (u < 0) u = 0;
        if (u > 1) u = 1;
        out[2 * k] = p[2 * seg - 2] + (p[2 * seg] - p[2 * seg - 2]) * u;
        out[2 * k + 1] = p[2 * seg - 1] + (p[2 * seg + 1] - p[2 * seg - 1]) * u;
    }
    return total;
}

int wa_lex_swipe(WALex *lex, const WAKeyGeom *g, const float *points, int count, int *out, float *cost, int max) {
    if (!lex || !g || !points || count < 2 || max <= 0 || g->pitchX <= 0 || g->pitchY <= 0) return 0;
    if (!wa_rebuild(lex)) return 0;
    if (max > 64) max = 64;
    const float sx = 1.0f / g->pitchX, sy = 1.0f / g->pitchY;
    float *q = malloc(sizeof(float) * 2 * (size_t)count);
    if (!q) return 0;
    float lenPts = 0;
    for (int i = 0; i < count; i++) {
        q[2 * i] = points[2 * i] * sx;
        q[2 * i + 1] = points[2 * i + 1] * sy;
        if (i) lenPts += hypotf(points[2 * i] - points[2 * i - 2], points[2 * i + 1] - points[2 * i - 1]);
    }
    int nd = (int)(lenPts / 6.0f);
    if (nd < 64) nd = 64;
    if (nd > 400) nd = 400;
    float P[2 * WA_SHAPE], *D = malloc(sizeof(float) * 2 * (size_t)nd), *dd = malloc(sizeof(float) * 26 * (size_t)nd);
    if (!D || !dd) { free(q); free(D); free(dd); return 0; }
    float Lu = wa_resample(q, count, P, WA_SHAPE);
    wa_resample(q, count, D, nd);
    free(q);
    if (Lu < 1.0f) Lu = 1.0f;

    float kx[26], ky[26];
    for (int c = 0; c < 26; c++) { kx[c] = g->x[c] * sx; ky[c] = g->y[c] * sy; }
    for (int c = 0; c < 26; c++)
        for (int i = 0; i < nd; i++) dd[c * nd + i] = hypotf(D[2 * i] - kx[c], D[2 * i + 1] - ky[c]);

    int S[26], E[26], ns = 0, ne = 0, bs = 0, be = 0;
    float best_s = 1e9f, best_e = 1e9f;
    for (int c = 0; c < 26; c++) {
        float ds = hypotf(P[0] - kx[c], P[1] - ky[c]);
        float de = hypotf(P[2 * WA_SHAPE - 2] - kx[c], P[2 * WA_SHAPE - 1] - ky[c]);
        if (ds < WA_NEAR) S[ns++] = c;
        if (de < WA_NEAR) E[ne++] = c;
        if (ds < best_s) { best_s = ds; bs = c; }
        if (de < best_e) { best_e = de; be = c; }
    }
    if (!ns) S[ns++] = bs;
    if (!ne) E[ne++] = be;

    WABest best = { 0, max, { 0 }, { 0 } };
    char ks[WA_MAXLEN + 1];
    float I[2 * WA_SHAPE], poly[2 * (WA_MAXLEN + 1)];
    for (int a = 0; a < ns; a++)
        for (int z = 0; z < ne; z++) {
            int bucket = S[a] * 26 + E[z];
            for (int32_t bi = lex->bstart[bucket]; bi < lex->bstart[bucket + 1]; bi++) {
                int id = lex->bids[bi];
                if (!lex->freq[id]) continue;                  // known, never offered
                const char *pl = lex->plain + lex->poff[id];
                int k = 0;
                for (const char *c = pl; *c; c++) if (!k || ks[k - 1] != *c) ks[k++] = *c;
                if (k < 2) continue;
                // every letter passed, in order
                int j = 0, ok = 1;
                float dsum = 0;
                for (int i = 0; i < k && ok; i++) {
                    const float *d = dd + (ks[i] - 'a') * nd;
                    int t = j;
                    while (t < nd && d[t] >= WA_PASS) t++;
                    if (t == nd) { ok = 0; break; }
                    while (t + 1 < nd && d[t + 1] <= d[t]) t++;
                    dsum += d[t] * d[t];
                    j = t;
                }
                if (!ok) continue;
                for (int i = 0; i < k; i++) { poly[2 * i] = kx[ks[i] - 'a']; poly[2 * i + 1] = ky[ks[i] - 'a']; }
                float Lw = wa_resample(poly, k, I, WA_SHAPE);
                if (Lw < 0.3f) Lw = 0.3f;
                float dl = 0;
                for (int i = 0; i < WA_SHAPE; i++) dl += hypotf(P[2 * i] - I[2 * i], P[2 * i + 1] - I[2 * i + 1]);
                dl /= WA_SHAPE;
                float lr = logf(Lu / Lw);
                float dS = (P[0] - I[0]) * (P[0] - I[0]) + (P[1] - I[1]) * (P[1] - I[1]);
                float dE = (P[2 * WA_SHAPE - 2] - I[2 * WA_SHAPE - 2]) * (P[2 * WA_SHAPE - 2] - I[2 * WA_SHAPE - 2])
                         + (P[2 * WA_SHAPE - 1] - I[2 * WA_SHAPE - 1]) * (P[2 * WA_SHAPE - 1] - I[2 * WA_SHAPE - 1]);
                float v = WA_W_SHAPE * dl * dl + WA_W_PASS * dsum / (float)k + WA_W_LENGTH * lr * lr
                        + WA_W_START * dS + WA_W_END * dE - WA_W_FREQ * (float)lex->freq[id];
                wa_best_put(&best, id, v);
            }
        }
    free(D);
    free(dd);
    for (int i = 0; i < best.n; i++) {
        out[i] = best.id[i];
        if (cost) cost[i] = best.v[i];
    }
    return best.n;
}

// ── completions ──

int wa_lex_complete(WALex *lex, const char *prefix, int *out, int max) {
    char p[WA_MAXLEN + 1];
    if (!lex || !prefix || max <= 0 || !wa_rebuild(lex)) return 0;
    int pl = wa_plain(prefix, p);
    if (pl <= 0) return 0;
    if (max > 64) max = 64;
    int lo = 0, hi = lex->n;                        // the first word whose letters are not below the prefix
    while (lo < hi) {
        int mid = (lo + hi) / 2;
        if (strcmp(lex->plain + lex->poff[lex->sorted[mid]], p) < 0) lo = mid + 1;
        else hi = mid;
    }
    WABest best = { 0, max, { 0 }, { 0 } };
    for (int i = lo; i < lex->n; i++) {
        int id = lex->sorted[i];
        if (strncmp(lex->plain + lex->poff[id], p, (size_t)pl) != 0) break;
        if (lex->freq[id]) wa_best_put(&best, id, -(float)lex->freq[id]);
    }
    for (int i = 0; i < best.n; i++) out[i] = best.id[i];
    return best.n;
}

// ── corrections ──

typedef struct {
    const WALex *lex;
    const WAKeyGeom *g;
    const char *typed;              // as typed, for telling "dont" from "don't"
    WABest *best;
} WAFix;

static int wa_near(const WAKeyGeom *g, char a, char b) {
    if (a < 'a' || a > 'z' || b < 'a' || b > 'z' || a == b) return 0;
    float dx = (g->x[a - 'a'] - g->x[b - 'a']) / g->pitchX, dy = (g->y[a - 'a'] - g->y[b - 'a']) / g->pitchY;
    return dx * dx + dy * dy < 1.69f;            // the keys around it, the corners too
}

static void wa_fix_try(WAFix *f, const char *s, float slips) {
    for (int32_t id = *wa_slot(f->lex, s); id >= 0; id = f->lex->next[id]) {
        if (!f->lex->freq[id]) continue;                // known, never offered
        float c = slips;
        if (slips == 0 && !wa_lower_equal(f->lex->text + f->lex->off[id], f->typed)) c = 0.3f;   // dont -> don't
        wa_best_put(f->best, id, c - WA_C_FREQ * (float)f->lex->freq[id]);
    }
}

// Every way of making one slip in s (n letters). cheap: only the slips people make most (a key next to the
// right one, two letters swapped, a letter doubled or not); those are also tried a second time.
static void wa_fix_edits(WAFix *f, const char *s, int n, float spent, int cheap) {
    char b[WA_MAXLEN + 2];
    const WAKeyGeom *g = f->g;
    for (int i = 0; i < n && n > 1; i++) {                       // one letter too many
        char prev = i ? s[i - 1] : 0, nxt = i + 1 < n ? s[i + 1] : 0;
        float c = (prev == s[i] || nxt == s[i]) ? 1.5f : (wa_near(g, s[i], prev) || wa_near(g, s[i], nxt)) ? 2.5f : 3.5f;
        if (cheap && c > 2.5f) continue;
        memcpy(b, s, (size_t)i);
        memcpy(b + i, s + i + 1, (size_t)(n - i));
        wa_fix_try(f, b, spent + c);
        if (!cheap && c <= 2.5f) wa_fix_edits(f, b, n - 1, spent + c + WA_C_SECOND, 1);
    }
    for (int i = 0; i + 1 < n; i++) {                            // two letters swapped
        if (s[i] == s[i + 1]) continue;
        memcpy(b, s, (size_t)n + 1);
        b[i] = s[i + 1];
        b[i + 1] = s[i];
        wa_fix_try(f, b, spent + 2.5f);
        if (!cheap) wa_fix_edits(f, b, n, spent + 2.5f + WA_C_SECOND, 1);
    }
    for (int i = 0; i < n; i++)                                  // a wrong letter
        for (char c = 'a'; c <= 'z'; c++) {
            if (c == s[i]) continue;
            float k = wa_near(g, s[i], c) ? 2.0f : 5.0f;
            if (cheap && k > 2.0f) continue;
            memcpy(b, s, (size_t)n + 1);
            b[i] = c;
            wa_fix_try(f, b, spent + k);
            if (!cheap && k <= 2.0f) wa_fix_edits(f, b, n, spent + k + WA_C_SECOND, 1);
        }
    if (n < WA_MAXLEN)
        for (int i = 0; i <= n; i++)                             // a letter missed
            for (char c = 'a'; c <= 'z'; c++) {
                char prev = i ? s[i - 1] : 0, nxt = i < n ? s[i] : 0;
                float k = (c == prev || c == nxt) ? 1.5f : (wa_near(g, c, prev) || wa_near(g, c, nxt)) ? 3.0f : 4.0f;
                if (cheap && k > 2.0f) continue;
                memcpy(b, s, (size_t)i);
                b[i] = c;
                memcpy(b + i + 1, s + i, (size_t)(n - i) + 1);
                wa_fix_try(f, b, spent + k);
                if (!cheap && k <= 2.0f) wa_fix_edits(f, b, n + 1, spent + k + WA_C_SECOND, 1);
            }
}

int wa_lex_correct(WALex *lex, const WAKeyGeom *g, const char *typed, int *out, float *score, int max) {
    char p[WA_MAXLEN + 1];
    if (!lex || !g || !typed || max <= 0 || g->pitchX <= 0 || g->pitchY <= 0) return 0;
    int n = wa_plain(typed, p);
    if (n <= 0) return 0;
    if (max > 64) max = 64;
    WABest best = { 0, 64, { 0 }, { 0 } };
    WAFix f = { lex, g, typed, &best };
    wa_fix_try(&f, p, 0);
    if (n >= 2) wa_fix_edits(&f, p, n, 0, n < 4);           // two slips only in words of four letters or more
    int k = best.n < max ? best.n : max;
    for (int i = 0; i < k; i++) {
        out[i] = best.id[i];
        if (score) score[i] = -best.v[i];
    }
    return k;
}

float wa_lex_slips(const WALex *lex, int id, float score) {
    return WA_C_FREQ * (float)wa_lex_frequency(lex, id) - score;
}

int wa_lex_same_letters(const WALex *lex, const char *word, int *out, int max) {
    char p[WA_MAXLEN + 1];
    if (!lex || !word || max <= 0 || wa_plain(word, p) <= 0) return 0;
    int k = 0;
    for (int32_t id = *wa_slot(lex, p); id >= 0 && k < max; id = lex->next[id]) if (lex->freq[id]) out[k++] = id;
    return k;
}
