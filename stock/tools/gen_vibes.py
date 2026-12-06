"""Write stock/Shared/WAVibes.m from the lists in WPSheet.m, so both builds show the same vibes in the same order."""
import io, re, sys

repo = sys.argv[1]
src = io.open(repo + "/WPSheet.m", encoding="utf-8").read()
a = src.index("static WMReplyMode const kWPDatingModes[]")
b = src.index("static UIWindow *gWPWindow;")
block = src[a:b].rstrip() + "\n"
assert "WPPhotoStyleBrief" in block and "kWPGeneralModes" in block and "kWPPhotoStyleLabels" in block

head = '''/*  WAVibes.m — the vibe order and the Photo Opener styles of the stock app.

    The block between the two markers is a copy of the same lists in WPSheet.m (the Wingman Plus sheet).
    tests/test_wingman.py fails when the two differ, so a vibe added to one cannot be forgotten in the other.
    Regenerate with the script named in stock/README.md rather than editing the block by hand.            */

#import "WAShared.h"

// ── copied from WPSheet.m: begin ──
'''
tail = '''// ── copied from WPSheet.m: end ──

@implementation WAVibes

+ (NSArray<NSNumber *> *)datingModes {
    NSMutableArray *a = [NSMutableArray array];
    for (NSInteger i = 0; i < kWPDatingCount; i++) [a addObject:@(kWPDatingModes[i])];
    return a;
}

+ (NSArray<NSNumber *> *)generalModes {
    NSMutableArray *a = [NSMutableArray array];
    for (NSInteger i = 0; i < kWPGeneralCount; i++) [a addObject:@(kWPGeneralModes[i])];
    return a;
}

+ (NSArray<NSString *> *)photoStyleLabels {
    NSMutableArray *a = [NSMutableArray array];
    for (NSInteger i = 0; i < kWPPhotoStyleCount; i++) [a addObject:kWPPhotoStyleLabels[i]];
    return a;
}

+ (NSString *)photoStyleBrief:(NSInteger)i { return WPPhotoStyleBrief(i); }

@end
'''
io.open(repo + "/stock/Shared/WAVibes.m", "w", encoding="utf-8", newline="\n").write(head + block + tail)
print("WAVibes.m written:", len(block.splitlines()), "copied lines")
