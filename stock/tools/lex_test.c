/*  lex_test.c — tests the keyboard's word engine (Shared/wa_lex.c) on any computer, without iOS.

        cc -O2 -o lex_test stock/tools/lex_test.c stock/Shared/wa_lex.c -lm
        ./lex_test stock/Keyboard/wa_words_en.txt [swipes.txt]

    It checks spelling corrections and completions against a fixed list, and swipe decoding on paths a swiping
    finger could draw (in swipes.txt: "word x1 y1 x2 y2 ..." per line, points on a 440-point-wide keyboard, as
    stock/tools/make_swipes.py writes them). Prints FAIL lines and a summary; exits 1 when something failed.     */

#include "../Shared/wa_lex.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int fails = 0;

static void check(const char *name, int ok) {
    if (!ok) fails++;
    printf("  %s  %s\n", ok ? "ok  " : "FAIL", name);
}

// The letter keys of the Wingman keyboard on a 440-point-wide iPhone: keys 38 wide, 6 apart, rows 56 apart.
static WAKeyGeom geometry(void) {
    WAKeyGeom g;
    const char *rows[3] = { "qwertyuiop", "asdfghjkl", "zxcvbnm" };
    for (int r = 0; r < 3; r++) {
        int n = (int)strlen(rows[r]);
        float total = n * 38.0f + (n - 1) * 6.0f, x = (440.0f - total) / 2 + 19.0f;
        for (int i = 0; i < n; i++, x += 44.0f) {
            g.x[rows[r][i] - 'a'] = x;
            g.y[rows[r][i] - 'a'] = r * 56.0f + 22.5f;
        }
    }
    g.pitchX = 44.0f;
    g.pitchY = 56.0f;
    return g;
}

static char *slurp(const char *path, size_t *len) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    char *b = malloc((size_t)n + 1);
    if (b && fread(b, 1, (size_t)n, f) != (size_t)n) { free(b); b = NULL; }
    fclose(f);
    if (b) { b[n] = 0; *len = (size_t)n; }
    return b;
}

static const char *best_fix(WALex *lex, const WAKeyGeom *g, const char *typed, float *slips) {
    int ids[8];
    float sc[8];
    int n = wa_lex_correct(lex, g, typed, ids, sc, 8);
    if (!n) return "";
    if (slips) *slips = wa_lex_slips(lex, ids[0], sc[0]);
    return wa_lex_word(lex, ids[0]);
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: lex_test wa_words_en.txt [swipes.txt]\n"); return 2; }
    size_t len = 0;
    char *text = slurp(argv[1], &len);
    if (!text) { fprintf(stderr, "cannot read %s\n", argv[1]); return 2; }
    clock_t t0 = clock();
    WALex *lex = wa_lex_create(text, len);
    double loadMs = 1000.0 * (double)(clock() - t0) / CLOCKS_PER_SEC;
    free(text);
    WAKeyGeom g = geometry();
    printf("word list: %d words, loaded in %.0f ms\n", wa_lex_count(lex), loadMs);
    check("the list loads with tens of thousands of words", lex && wa_lex_count(lex) > 50000);
    if (!lex) return 1;

    printf("looking up\n");
    check("'the' is a word", wa_lex_find(lex, "the") >= 0);
    check("'The' is found whatever the case", wa_lex_find(lex, "The") >= 0);
    check("'dont' is not a word, 'don't' is", wa_lex_find(lex, "dont") < 0 && wa_lex_find(lex, "don't") >= 0);
    check("Hinglish is in: hai, yaar, nhi", wa_lex_find(lex, "hai") >= 0 && wa_lex_find(lex, "yaar") >= 0
          && wa_lex_find(lex, "nhi") >= 0);

    printf("corrections\n");
    struct { const char *typed, *want; } fixes[] = {
        { "dont", "don't" }, { "im", "I'm" }, { "teh", "the" }, { "becuase", "because" }, { "tomorow", "tomorrow" },
        { "beautful", "beautiful" }, { "recieve", "receive" }, { "helo", "hello" }, { "thnks", "thanks" },
        { "realy", "really" }, { "wierd", "weird" }, { "cant", "can't" }, { "didnt", "didn't" },
        { "youre", "you're" }, { "whats", "what's" }, { "goin", "going" }, { "wanna", "wanna" },
        { "tonigth", "tonight" }, { "probaly", "probably" }, { "freind", "friend" }, { "dinenr", "dinner" },
        { "coffe", "coffee" }, { "awsome", "awesome" }, { "thier", "their" }, { "gorgeus", "gorgeous" },
    };
    int nf = (int)(sizeof(fixes) / sizeof(fixes[0])), fixed = 0;
    t0 = clock();
    for (int i = 0; i < nf; i++) {
        float slips = 0;
        const char *got = best_fix(lex, &g, fixes[i].typed, &slips);
        int ok = strcmp(got, fixes[i].want) == 0;
        fixed += ok;
        if (!ok) printf("    %s -> %s (wanted %s)\n", fixes[i].typed, got, fixes[i].want);
    }
    double fixMs = 1000.0 * (double)(clock() - t0) / CLOCKS_PER_SEC / nf;
    printf("    %d of %d typos fixed, %.2f ms each\n", fixed, nf, fixMs);
    check("at least 22 of the 25 typos come out right", fixed >= 22);
    check("a correction takes under 5 ms here", fixMs < 5);

    printf("completions\n");
    int ids[8];
    int n = wa_lex_complete(lex, "tomo", ids, 3);
    check("'tomo' completes to tomorrow first", n > 0 && strcmp(wa_lex_word(lex, ids[0]), "tomorrow") == 0);
    n = wa_lex_complete(lex, "don", ids, 5);
    int dont = 0;
    for (int i = 0; i < n; i++) if (strcmp(wa_lex_word(lex, ids[i]), "don't") == 0) dont = 1;
    check("'don' offers don't", dont);
    n = wa_lex_same_letters(lex, "cant", ids, 8);
    int cant = 0;
    for (int i = 0; i < n; i++) if (strcmp(wa_lex_word(lex, ids[i]), "can't") == 0) cant = 1;
    check("'cant' has the letters of can't", cant);
    n = wa_lex_same_letters(lex, "its", ids, 8);
    check("'its' has two spellings, its and it's", n >= 2);

    printf("words added while typing\n");
    int added = wa_lex_add(lex, "Zorbaville", 120);
    check("a new word is added and found", added >= 0 && wa_lex_find(lex, "zorbaville") == added);
    n = wa_lex_complete(lex, "zorba", ids, 3);
    check("and completed", n > 0 && ids[0] == added);

    printf("words that are known but never offered (frequency 0: the list's offensive words)\n");
    int blocked = wa_lex_add(lex, "zorbquat", 0);
    check("such a word is found, so typed it is left alone", blocked >= 0 && wa_lex_find(lex, "zorbquat") == blocked);
    n = wa_lex_complete(lex, "zorbq", ids, 3);
    check("but never completed", n == 0);
    n = wa_lex_correct(lex, &g, "zorbquar", ids, NULL, 8);
    int offered = 0;
    for (int i = 0; i < n; i++) if (ids[i] == blocked) offered = 1;
    check("nor offered as a correction", !offered);
    float zp[64];
    int zn = 0;
    for (const char *c = "zorbquat"; *c && zn < 31; c++) { zp[2 * zn] = g.x[*c - 'a']; zp[2 * zn + 1] = g.y[*c - 'a']; zn++; }
    n = wa_lex_swipe(lex, &g, zp, zn, ids, NULL, 8);
    offered = 0;
    for (int i = 0; i < n; i++) if (ids[i] == blocked) offered = 1;
    check("nor given by a swipe right through its letters", !offered);
    int zeros = 0;
    for (int i = 0; i < wa_lex_count(lex); i++) if (wa_lex_frequency(lex, i) == 0) zeros++;
    printf("    %d words in the list are known but never offered\n", zeros - 1);

    if (argc > 2) {
        size_t sl = 0;
        char *sw = slurp(argv[2], &sl);
        if (!sw) { fprintf(stderr, "cannot read %s\n", argv[2]); return 2; }
        int total = 0, top1 = 0, top3 = 0, shown = 0;
        double ms = 0;
        float *pts = malloc(sizeof(float) * 2 * 4096);
        for (char *line = strtok(sw, "\n"); line; line = strtok(NULL, "\n")) {
            char word[64];
            int off = 0;
            if (sscanf(line, "%63s%n", word, &off) != 1) continue;
            char *p = line + off;
            int np = 0;
            while (np < 4096) {
                char *e1, *e2;
                float x = strtof(p, &e1);
                if (e1 == p) break;
                float y = strtof(e1, &e2);
                if (e2 == e1) break;
                pts[2 * np] = x;
                pts[2 * np + 1] = y;
                np++;
                p = e2;
            }
            int out[3];
            clock_t s0 = clock();
            int k = wa_lex_swipe(lex, &g, pts, np, out, NULL, 3);
            ms += 1000.0 * (double)(clock() - s0) / CLOCKS_PER_SEC;
            total++;
            if (k > 0 && strcmp(wa_lex_word(lex, out[0]), word) == 0) top1++;
            int in3 = 0;
            for (int i = 0; i < k; i++) if (strcmp(wa_lex_word(lex, out[i]), word) == 0) in3 = 1;
            top3 += in3;
            if (!in3 && shown < 15) {
                shown++;
                printf("    missed %s: %s, %s, %s\n", word, k > 0 ? wa_lex_word(lex, out[0]) : "-",
                       k > 1 ? wa_lex_word(lex, out[1]) : "-", k > 2 ? wa_lex_word(lex, out[2]) : "-");
            }
        }
        free(pts);
        free(sw);
        printf("swipes: %d, first guess right %.1f%%, in the three suggestions %.1f%%, %.2f ms each\n", total,
               100.0 * top1 / (total ? total : 1), 100.0 * top3 / (total ? total : 1), ms / (total ? total : 1));
        check("at least 88% of swipes come out right first time", total && top1 * 100 >= 88 * total);
        check("at least 96% are among the three suggestions", total && top3 * 100 >= 96 * total);
    }
    wa_lex_free(lex);
    printf("%s\n", fails ? "FAILED" : "ALL PASSED");
    return fails ? 1 : 0;
}
