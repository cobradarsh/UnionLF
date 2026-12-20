/*  wa_lex.h — the Wingman keyboard's words: the word list, swipe decoding, completions and spelling corrections.

    Plain C with no iOS in it, so stock/tools/lex_test.c can build and test it on any computer. The word list is
    Keyboard/wa_words_en.txt (stock/tools/make_words.py says where it comes from).

    Swipe: the finger's path is compared with the path through the keys of each word that starts and ends near
    where the finger did. A word must pass near every one of its letters, in order; then its shape, length and
    ends are scored against the finger's, and common words get a small head start.                          */

#ifndef WA_LEX_H
#define WA_LEX_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct WALex WALex;

// Where the letter keys are: the centre of a..z in points, and the distance from one key's centre to the next,
// across (pitchX) and from row to row (pitchY).
typedef struct {
    float x[26], y[26];
    float pitchX, pitchY;
} WAKeyGeom;

// The text of wa_words_en.txt: lines "word<TAB>frequency", '#' lines skipped. Frequency 1..255, higher = more common.
// Frequency 0: a word that is known (typed, it is left alone) but never offered: no swipe, completion or correction
// gives it, and wa_lex_same_letters leaves it out.
WALex *wa_lex_create(const char *text, size_t length);
void wa_lex_free(WALex *lex);
int wa_lex_count(const WALex *lex);

// A word added while the keyboard runs (a word you keep, a name from your contacts). Returns its number, or -1 when it
// is not a word this list can hold (letters, apostrophes and hyphens only, at most 30 letters). Adding a word that
// is there raises its frequency to at least this one.
int wa_lex_add(WALex *lex, const char *word, int frequency);

// The word written exactly so, ignoring case ("dont" is not "don't"); -1 when it is not in the list.
int wa_lex_find(const WALex *lex, const char *word);
const char *wa_lex_word(const WALex *lex, int id);
int wa_lex_frequency(const WALex *lex, int id);

// Swipe decoding. points: x,y pairs in points, in the same space as the key centres; count: how many pairs.
// Writes the numbers of up to `max` words into out, best first, and their costs (lower = better) into cost when it
// is not NULL. Returns how many it wrote.
int wa_lex_swipe(WALex *lex, const WAKeyGeom *geom, const float *points, int count, int *out, float *cost, int max);

// Words that start with these letters (apostrophes and case do not count), most common first.
int wa_lex_complete(WALex *lex, const char *prefix, int *out, int max);

// Words a typed word may have meant: the same letters written another way ("dont" -> "don't"), or one or two slips
// away (a key next to the right one, two letters swapped, one missed or one too many). Best first; score: higher is
// better, the word's frequency less what the slips cost. Returns how many it wrote.
int wa_lex_correct(WALex *lex, const WAKeyGeom *geom, const char *typed, int *out, float *score, int max);

// What a correction cost in slips, for a word wa_lex_correct returned (0 = only apostrophes or case differ).
float wa_lex_slips(const WALex *lex, int id, float score);

// Every word with the same letters as this one, apostrophes and case aside ("its" and "it's"), in list order
// (frequency 0 left out).
int wa_lex_same_letters(const WALex *lex, const char *word, int *out, int max);

#ifdef __cplusplus
}
#endif

#endif
