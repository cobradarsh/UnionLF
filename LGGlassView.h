#pragma once

#import <UIKit/UIKit.h>
#import "GlassPreferences.h"

static const CGFloat LGDarkGlassShadeOpacity = 0.24;

// Aura Glass Plus: the edge colour. One value per process, read from the preferences the first
// time it is asked for. Every LGGlassView follows a change by itself; other layers ask
// LGCurrentEdgeAccent() when they are laid out.
#ifdef __cplusplus
extern "C" {
#endif
extern NSNotificationName _Nonnull const LGEdgeAccentDidChangeNotification;
LGEdgeAccent LGCurrentEdgeAccent(void);
// Main thread. Posts LGEdgeAccentDidChangeNotification when the value changes.
void LGSetEdgeAccent(LGEdgeAccent accent);
// A colour of the edge light: step 0 is the brightest glint, 3 the deepest tone.
// With the White accent every step is white.
UIColor * _Nonnull LGEdgeColor(NSUInteger step, CGFloat alpha);
// The dark veil Noir Gold lays over the glass.
UIColor * _Nonnull LGNoirVeilColor(CGFloat alpha);
#ifdef __cplusplus
}
#endif

@interface LGGlassView : UIView
@property (nonatomic) BOOL suppressWallpaperRevealAnimation;
@property (nonatomic) BOOL keepsLightGlass;
@property (nonatomic) BOOL suppressAdaptiveTintAnimation;
@property (nonatomic, readonly, getter=isUsingBackdropFilters) BOOL usingBackdropFilters;
// A live backdrop can be inserted immediately below this layer.
@property (nonatomic, readonly, nonnull) CALayer *opticalOverlayAnchor;
- (void)setLiveRefractionActive:(BOOL)active;
@property (nonatomic) CGFloat wallpaperCoreFeatherWidth;
- (void)setWallpaperCoreImage:(nullable UIImage *)image;
- (void)setWallpaperCoreImage:(nonnull UIImage *)image contentsRect:(CGRect)rect;
- (void)updateRimWidth:(CGFloat)width;
- (void)updateRimIntensity:(CGFloat)intensity;
- (void)refreshAppearanceTint;
- (void)updateCornerRadius:(CGFloat)radius;
- (void)beginPressAtPoint:(CGPoint)point;
- (void)movePressToPoint:(CGPoint)point;
- (void)endPress;
- (void)updateRimLightingOffset:(CGPoint)offset;
// The same, gliding there over `duration` seconds from wherever the light is now.
- (void)updateRimLightingOffset:(CGPoint)offset duration:(NSTimeInterval)duration;
- (void)updateBackdropLuma:(CGFloat)luma tintStrength:(CGFloat)strength;
@end
