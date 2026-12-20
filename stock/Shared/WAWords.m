/*  WAWords.m — the keyboard's words: the list in Keyboard/wa_words_en.txt (wa_lex.c does the work), the words
    you keep, and the names iOS hands a keyboard. Loaded once, off the main thread, as the keyboard opens; used on
    the main thread only.

    Words you keep are stored on this phone only (this process's own settings), never sent anywhere.        */

#import "WAShared.h"
#include <string.h>
#include <strings.h>
#include <ctype.h>

static NSString *const kWALearnedKey = @"wa.kb.learned";
static NSUInteger const kWALearnedMax = 600;
static int const kWALearnedFreq = 128;
static int const kWANameFreq = 112;

NSString *WAMatchCase(NSString *typed, NSString *word) {
    if (!typed.length || !word.length) return word;
    NSCharacterSet *upper = [NSCharacterSet uppercaseLetterCharacterSet], *lower = [NSCharacterSet lowercaseLetterCharacterSet];
    BOOL anyUpper = [typed rangeOfCharacterFromSet:upper].location != NSNotFound;
    BOOL anyLower = [typed rangeOfCharacterFromSet:lower].location != NSNotFound;
    if (anyUpper && !anyLower && typed.length > 1) return word.uppercaseString;            // HELO -> HELLO
    if ([upper characterIsMember:[typed characterAtIndex:0]]) {                            // Helo -> Hello
        NSRange first = [word rangeOfComposedCharacterSequenceAtIndex:0];
        return [[[word substringWithRange:first] uppercaseString] stringByAppendingString:[word substringFromIndex:NSMaxRange(first)]];
    }
    return word;                                                  // as the list has it: I'm, Saturday
}

@implementation WAWords {
    dispatch_queue_t _queue;
    WALex *_lex;                  // main thread, once loaded
    WALex *_loaded;               // set on _queue
    NSString *_loadNote;
    NSMutableArray<NSString *> *_learned;
    BOOL _tried;
}

+ (instancetype)shared {
    static WAWords *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [WAWords new]; [shared _startLoading]; });
    return shared;
}

- (void)_startLoading {
    _queue = dispatch_queue_create("com.adarsh.wingman.words", DISPATCH_QUEUE_SERIAL);
    NSArray *kept = [[NSUserDefaults standardUserDefaults] stringArrayForKey:kWALearnedKey] ?: @[];
    _learned = [kept mutableCopy];
    dispatch_async(_queue, ^{
        CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
        NSString *path = [[NSBundle mainBundle] pathForResource:@"wa_words_en" ofType:@"txt"];
        NSString *where = @"the keyboard";
        if (!path) { path = [[WAStore keyboardBundle] pathForResource:@"wa_words_en" ofType:@"txt"]; where = @"the keyboard, read by the app"; }
        NSData *d = path ? [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL] : nil;
        WALex *lex = d.length ? wa_lex_create(d.bytes, d.length) : NULL;
        int listed = wa_lex_count(lex);
        for (NSString *w in kept) if (lex) wa_lex_add(lex, w.UTF8String, kWALearnedFreq);
        self->_loaded = lex;
        self->_loadNote = lex ? [NSString stringWithFormat:@"%d words from %@, %lu of your own, loaded in %.0f ms", listed, where,
                                 (unsigned long)kept.count, (CFAbsoluteTimeGetCurrent() - t0) * 1000]
                              : @"the word list is missing from this copy";
    });
}

// The list, waiting for it if it is still loading (the first swipe can come before it is in).
- (WALex *)_l {
    if (!_lex && !_tried) {
        dispatch_sync(_queue, ^{});
        _lex = _loaded;
        _tried = YES;
    }
    return _lex;
}

- (BOOL)waitUntilLoaded { return [self _l] != NULL; }

- (NSInteger)count { return [self _l] ? wa_lex_count(_lex) : 0; }

- (NSString *)note {
    [self _l];
    return _loadNote ?: @"not loaded";
}

- (NSArray<NSString *> *)_words:(const int *)ids count:(int)n {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (int i = 0; i < n; i++) {
        NSString *w = [NSString stringWithUTF8String:wa_lex_word(_lex, ids[i])];
        if (!w.length || [seen containsObject:w.lowercaseString]) continue;   // March and march: the first only
        [seen addObject:w.lowercaseString];
        [out addObject:w];
    }
    return out;
}

- (NSArray<NSString *> *)swipe:(const float *)points count:(int)count geometry:(WAKeyGeom)geometry {
    if (![self _l] || count < 2) return @[];
    int ids[8];
    int n = wa_lex_swipe(_lex, &geometry, points, count, ids, NULL, 8);
    return [self _words:ids count:n];
}

- (NSArray<NSString *> *)completionsOf:(NSString *)prefix max:(NSInteger)max {
    if (![self _l] || !prefix.length) return @[];
    int ids[16];
    int n = wa_lex_complete(_lex, prefix.UTF8String, ids, (int)MIN(16, MAX(1, max)));
    return [self _words:ids count:n];
}

- (BOOL)isWord:(NSString *)word {
    if (![self _l] || !word.length) return NO;
    return wa_lex_find(_lex, [word stringByReplacingOccurrencesOfString:@"\u2019" withString:@"'"].UTF8String) >= 0;
}

- (NSString *)apostropheFormOf:(NSString *)word {
    if (![self _l] || !word.length || [word containsString:@"'"]) return nil;
    int me = wa_lex_find(_lex, word.UTF8String);
    int same[8];
    int n = wa_lex_same_letters(_lex, word.UTF8String, same, 8);
    for (int i = 0; i < n; i++) {
        const char *w = wa_lex_word(_lex, same[i]);
        if (!strchr(w, '\'')) continue;
        // can't over cant, I'll over ill, I'd over id; never it's over its, we're over were (both common)
        if (me < 0 || wa_lex_frequency(_lex, same[i]) >= wa_lex_frequency(_lex, me) + 30)
            return WAMatchCase(word, [NSString stringWithUTF8String:w]);
    }
    return nil;
}

// Suggestions for a word being typed, best first, in the case it was typed in. *sure: the one word space should
// turn it into, only when the typed word is not a word and one fix stands out (nil otherwise).
- (NSArray<NSString *> *)fixesFor:(NSString *)typed geometry:(WAKeyGeom)geometry sure:(NSString **)sure {
    if (sure) *sure = nil;
    NSString *t = [typed stringByReplacingOccurrencesOfString:@"\u2019" withString:@"'"];
    if (![self _l] || !t.length) return @[];
    int ids[8];
    float score[8];
    int n = wa_lex_correct(_lex, &geometry, t.UTF8String, ids, score, 8);
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (int i = 0; i < n; i++) {
        NSString *w = WAMatchCase(t, [NSString stringWithUTF8String:wa_lex_word(_lex, ids[i])]);
        if (!w.length || [seen containsObject:w.lowercaseString]) continue;
        [seen addObject:w.lowercaseString];
        [out addObject:w];
    }
    if (sure && n > 0 && wa_lex_find(_lex, t.UTF8String) < 0) {
        const char *top = wa_lex_word(_lex, ids[0]);
        float slips = wa_lex_slips(_lex, ids[0], score[0]);
        int freq = wa_lex_frequency(_lex, ids[0]);
        float second = -1e9f;                                             // the next different word, case aside
        for (int i = 1; i < n; i++)
            if (strcasecmp(wa_lex_word(_lex, ids[i]), top) != 0) { second = score[i]; break; }
        NSUInteger letters = t.length, topLetters = strlen(top);
        BOOL sameLetters = slips < 0.5f;                                  // dont -> don't, im -> I'm
        BOOL clear = second < -1e8f || score[0] - second >= 0.8f;
        // the longer the word, the more slips a fix may take; past three, only into a common word
        float limit = letters <= 3 ? 2.5f : letters == 4 ? 3.0f : letters == 5 ? 4.0f : letters <= 7 ? 4.5f : 5.0f;
        BOOL cheap = slips <= limit && (slips <= 3.0f || freq >= 100);
        // never into a one-letter word ("fr" is not "r"), nor a small word into a name ("dosa" is not "Rosa")
        BOOL shape = topLetters >= 2 || letters == 1;
        BOOL name = isupper((unsigned char)top[0]) && !isupper((unsigned char)[t characterAtIndex:0]) && !(top[0] == 'I' && (top[1] == 0 || top[1] == '\''));
        if (sameLetters || (clear && cheap && shape && !name && freq >= 70 && letters >= 2)) *sure = out.firstObject;
    }
    return out;
}

- (void)learn:(NSString *)word {
    NSString *w = [word stringByReplacingOccurrencesOfString:@"\u2019" withString:@"'"];
    if (![self _l] || w.length < 2 || w.length > 30) return;
    if (wa_lex_add(_lex, w.UTF8String, kWALearnedFreq) < 0) return;
    [_learned removeObject:w];
    [_learned addObject:w];
    while (_learned.count > kWALearnedMax) [_learned removeObjectAtIndex:0];
    [[NSUserDefaults standardUserDefaults] setObject:_learned forKey:kWALearnedKey];
}

- (void)addNames:(NSArray<NSString *> *)names {
    if (![self _l]) return;
    for (NSString *n in names) if (n.length >= 2 && n.length <= 30) wa_lex_add(_lex, n.UTF8String, kWANameFreq);
}

@end
