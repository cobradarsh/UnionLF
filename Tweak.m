/*
 * Noir Scroll: the scroll bars of every app in Miso Noir's gold.
 *
 * iOS 16 draws a scroll bar as a _UIScrollViewScrollIndicator holding one rounded view
 * ("roundedFillView") whose background colour comes from the indicator's visual style
 * (-[_UIScrollViewScrollIndicatorVisualStyle_iOS colorForIndicatorStyle:expanded:]): a dark or a
 * light grey, picked by the indicator style. Two things are changed here:
 *
 *   1. that colour becomes the theme's mid gold (#CDA560), so even the bar's anti-aliased edge is
 *      gold, and the bar is gold at once wherever iOS sets the colour;
 *   2. with the look "Gold Ramp" a gradient view sits inside the bar, with the very ramp that
 *      HyperTrade's edge tab and the Miso Noir icons use (#FFF8E6 #EFD49A #CDA560 #A27A3A),
 *      running along the bar. It follows the bar's size by autoresizing, so it also follows the
 *      bar when it grows while being dragged.
 *
 * Nothing runs unless a scroll bar is being laid out; no timer, no observer but the settings
 * notification. Hooks are made with the Objective-C runtime: no hooking library is linked.
 * Both private names were checked in the dyld shared cache of the phone's iOS 16.5 (20F66).
 */

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <notify.h>

@interface NoirScrollIndicatorShape : UIView
@property (nonatomic, strong) UIView *roundedFillView;
@end

#pragma mark - Settings

// enabled (bool, on), look (0 Gold Ramp, 1 Solid Gold), strength (1.0 Full, 0.8 Soft, 0.55 Subtle)
static BOOL gEnabled = YES;
static NSInteger gLook = 0;
static CGFloat gStrength = 1.0;
static int gGeneration = 0;      // bumped by every settings change, so bars dress themselves again

static NSString *NoirScrollRoot(void) {
	static NSString *root;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		root = @"";
		Dl_info info;
		memset(&info, 0, sizeof(info));
		if (dladdr((const void *)&NoirScrollRoot, &info) && info.dli_fname) {
			NSString *path = [NSString stringWithUTF8String:info.dli_fname];
			for (NSString *marker in @[@"/usr/lib/TweakInject/", @"/Library/MobileSubstrate/DynamicLibraries/"]) {
				NSRange range = [path rangeOfString:marker];
				if (range.location != NSNotFound) {
					root = [path substringToIndex:range.location];
					break;
				}
			}
		}
	});
	return root;
}

static NSString *NoirScrollPrefsPath(void) {
	const char *test = getenv("NOIRSCROLL_PREFS");             // simulator tests
	if (test && test[0]) return [NSString stringWithUTF8String:test];
	return [NoirScrollRoot() stringByAppendingPathComponent:@"var/mobile/Library/Preferences/com.adarsh.noirscroll.plist"];
}

#ifdef NOIRSCROLL_TEST
static NSString *gLastRead = @"(not read)";
__attribute__((visibility("default"))) NSString *NoirScrollDebugState(void) {
	return [NSString stringWithFormat:@"enabled %d look %ld strength %.2f generation %d; last read: %@",
	        gEnabled, (long)gLook, gStrength, gGeneration, gLastRead];
}
#endif

static void NoirScrollRefreshAll(void);

// At load the settings are taken at once (the app's first bars are drawn before the main queue
// runs anything); after a change they are handed to the main thread and every bar on screen is
// repainted, since iOS lays a bar out again only when it is made or changes size.
static void NoirScrollReadPrefs(BOOL atLoad) {
	NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:NoirScrollPrefsPath()] ?: @{};
#ifdef NOIRSCROLL_TEST
	gLastRead = [NSString stringWithFormat:@"%@ -> %@", NoirScrollPrefsPath(), [prefs.description stringByReplacingOccurrencesOfString:@"\n" withString:@" "]];
#endif
	id enabled = prefs[@"enabled"], look = prefs[@"look"], strength = prefs[@"strength"];
	BOOL e = [enabled respondsToSelector:@selector(boolValue)] ? [enabled boolValue] : YES;
	NSInteger l = [look respondsToSelector:@selector(integerValue)] ? [look integerValue] : 0;
	CGFloat s = [strength respondsToSelector:@selector(doubleValue)] ? [strength doubleValue] : 1.0;
	void (^apply)(void) = ^{
		CGFloat strengthNow = MAX(0.3, MIN(1.0, s));
		if (!atLoad && gEnabled == e && gLook == ((l == 1) ? 1 : 0) && gStrength == strengthNow) return;
		gEnabled = e;
		gLook = (l == 1) ? 1 : 0;
		gStrength = MAX(0.3, MIN(1.0, s));
		gGeneration++;
	};
	if (atLoad) {
		apply();
		return;
	}
	dispatch_async(dispatch_get_main_queue(), ^{
		int before = gGeneration;
		apply();
		if (gGeneration != before) NoirScrollRefreshAll();
	});
}

#pragma mark - The gold

static UIColor *NoirScrollColor(CGFloat r, CGFloat g, CGFloat b) {
	return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1];
}

// Miso Noir's ramp, top to bottom (miso-extras/src/noir.py; the same as HyperTrade's tab)
static NSArray *NoirScrollRamp(void) {
	static NSArray *ramp;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		ramp = @[ (id)NoirScrollColor(0xFF, 0xF8, 0xE6).CGColor, (id)NoirScrollColor(0xEF, 0xD4, 0x9A).CGColor,
		          (id)NoirScrollColor(0xCD, 0xA5, 0x60).CGColor, (id)NoirScrollColor(0xA2, 0x7A, 0x3A).CGColor ];
	});
	return ramp;
}

// The gradient inside a bar. Its own class, so it is found again by class and never mistaken.
@interface NoirScrollGoldView : UIView
@property (nonatomic) int generation;
@end

@implementation NoirScrollGoldView

+ (Class)layerClass {
	return [CAGradientLayer class];
}

- (instancetype)initWithFrame:(CGRect)frame {
	self = [super initWithFrame:frame];
	if (self) {
		self.userInteractionEnabled = NO;
		self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
		CAGradientLayer *g = (CAGradientLayer *)self.layer;
		g.colors = NoirScrollRamp();
		g.locations = @[ @0.0, @0.30, @0.62, @1.0 ];
		self.generation = -1;
	}
	return self;
}

- (void)layoutSubviews {
	[super layoutSubviews];
	CGSize size = self.bounds.size;
	CAGradientLayer *g = (CAGradientLayer *)self.layer;
	// along the bar: top to bottom on the vertical bar, left to right on the horizontal one
	BOOL vertical = size.height >= size.width;
	g.startPoint = vertical ? CGPointMake(0.5, 0) : CGPointMake(0, 0.5);
	g.endPoint = vertical ? CGPointMake(0.5, 1) : CGPointMake(1, 0.5);
	g.cornerRadius = MIN(size.width, size.height) / 2.0;
}

@end

#pragma mark - Hooks

// 1. The colour iOS gives the bar.
static id (*NoirScrollOrigColorForStyle)(id, SEL, long long, BOOL);
static id NoirScrollColorForStyle(id self, SEL _cmd, long long style, BOOL expanded) {
	if (!gEnabled) return NoirScrollOrigColorForStyle(self, _cmd, style, expanded);
	return [NoirScrollColor(0xCD, 0xA5, 0x60) colorWithAlphaComponent:gStrength];
}

static const char NoirScrollGoldKey = 0;

static void NoirScrollDress(NoirScrollIndicatorShape *indicator) {
	UIView *fill = nil;
	@try { fill = indicator.roundedFillView; } @catch (__unused NSException *e) { return; }
	if (![fill isKindOfClass:[UIView class]]) return;
	NoirScrollGoldView *gold = objc_getAssociatedObject(fill, &NoirScrollGoldKey);
	BOOL want = gEnabled && gLook == 0;
	if (!want) {
		gold.hidden = YES;            // the solid look and "off" live in the colour alone
		return;
	}
	if (!gold) {
		gold = [[NoirScrollGoldView alloc] initWithFrame:fill.bounds];
		objc_setAssociatedObject(fill, &NoirScrollGoldKey, gold, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		[fill addSubview:gold];
	}
	if (gold.superview != fill) [fill addSubview:gold];
	if (gold.generation != gGeneration) {
		gold.generation = gGeneration;
		gold.alpha = gStrength;
	}
	gold.hidden = NO;
}

// After a settings change the colour of a bar already on screen is not asked for again until iOS
// re-styles it, so the bar is given it here: once per bar and change, at its next layout.
static const char NoirScrollSeenKey = 0;
static void NoirScrollRefresh(UIView *indicator) {
	NSNumber *seen = objc_getAssociatedObject(indicator, &NoirScrollSeenKey);
	if (!seen || seen.intValue != gGeneration) {
		objc_setAssociatedObject(indicator, &NoirScrollSeenKey, @(gGeneration), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		if (seen) {                                  // a new bar was just given its colour by iOS itself
			@try {
				id style = [(NSObject *)indicator valueForKey:@"_visualStyle"];
				long long indicatorStyle = [[(NSObject *)indicator valueForKey:@"_style"] longLongValue];
				UIView *fill = ((NoirScrollIndicatorShape *)indicator).roundedFillView;
				if ([style respondsToSelector:@selector(colorForIndicatorStyle:expanded:)] && [fill isKindOfClass:[UIView class]]) {
					UIColor *color = ((id (*)(id, SEL, long long, BOOL))objc_msgSend)(style, @selector(colorForIndicatorStyle:expanded:), indicatorStyle, NO);
					if ([color isKindOfClass:[UIColor class]]) fill.backgroundColor = color;
				}
			} @catch (__unused NSException *e) {
			}
		}
	}
	NoirScrollDress((NoirScrollIndicatorShape *)indicator);
}

// 2. Each time the bar's fill is laid out (it moves and resizes as the content scrolls) ...
static void (*NoirScrollOrigLayoutFill)(id, SEL, BOOL);
static void NoirScrollLayoutFill(id self, SEL _cmd, BOOL animated) {
	NoirScrollOrigLayoutFill(self, _cmd, animated);
	NoirScrollRefresh(self);
}

// ... and each time the bar itself is laid out.
static void (*NoirScrollOrigLayoutSubviews)(id, SEL);
static void NoirScrollLayoutSubviews(UIView *self, SEL _cmd) {
	NoirScrollOrigLayoutSubviews(self, _cmd);
	NoirScrollRefresh(self);
}

static void NoirScrollRefreshTree(UIView *view, Class indicatorClass, int depth) {
	if (depth > 60) return;
	if ([view isKindOfClass:indicatorClass]) {
		NoirScrollRefresh(view);
		return;
	}
	for (UIView *sub in view.subviews) NoirScrollRefreshTree(sub, indicatorClass, depth + 1);
}

// Only after a settings change, on the main thread: every bar in every window of this app.
static void NoirScrollRefreshAll(void) {
	Class indicatorClass = objc_getClass("_UIScrollViewScrollIndicator");
	UIApplication *app = [UIApplication respondsToSelector:@selector(sharedApplication)] ? UIApplication.sharedApplication : nil;
	if (!app || !indicatorClass) return;
	for (UIScene *scene in app.connectedScenes) {
		if (![scene isKindOfClass:[UIWindowScene class]]) continue;
		for (UIWindow *window in ((UIWindowScene *)scene).windows) NoirScrollRefreshTree(window, indicatorClass, 0);
	}
}

static BOOL NoirScrollSwap(Class cls, SEL sel, IMP replacement, IMP *original, const char *wantTypes) {
	if (!cls) return NO;
	Method m = class_getInstanceMethod(cls, sel);
	if (!m) return NO;
	const char *types = method_getTypeEncoding(m);
	// same shape as the method we were written against, or no hook at all
	if (wantTypes && types && strncmp(types, wantTypes, 1) != 0) return NO;
	// a method inherited from a superclass is added to this class, not replaced in the superclass
	if (class_addMethod(cls, sel, replacement, types)) {
		*original = method_getImplementation(class_getInstanceMethod(class_getSuperclass(cls), sel));
		return *original != NULL;
	}
	*original = method_setImplementation(m, replacement);
	return YES;
}

__attribute__((constructor)) static void NoirScrollInit(void) {
	@autoreleasepool {
		Class style = objc_getClass("_UIScrollViewScrollIndicatorVisualStyle_iOS");
		Class indicator = objc_getClass("_UIScrollViewScrollIndicator");
		if (!style || !indicator) return;
		if (![indicator instancesRespondToSelector:@selector(roundedFillView)]) return;
		NoirScrollReadPrefs(YES);
		BOOL a = NoirScrollSwap(style, @selector(colorForIndicatorStyle:expanded:), (IMP)NoirScrollColorForStyle,
		                        (IMP *)&NoirScrollOrigColorForStyle, "@");
		BOOL b = NoirScrollSwap(indicator, @selector(_layoutFillViewAnimated:), (IMP)NoirScrollLayoutFill,
		                        (IMP *)&NoirScrollOrigLayoutFill, "v");
		BOOL c = NoirScrollSwap(indicator, @selector(layoutSubviews), (IMP)NoirScrollLayoutSubviews,
		                        (IMP *)&NoirScrollOrigLayoutSubviews, "v");
		if (getenv("NOIRSCROLL_PREFS")) NSLog(@"[NoirScroll] hooks: colour %d, layout %d, relayout %d", a, b, c);
		int token = 0;
		notify_register_dispatch("com.adarsh.noirscroll/prefs", &token, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(int t) {
			NoirScrollReadPrefs(NO);
			// Settings hands the change to cfprefsd, which writes the file a moment later
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
			               dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ NoirScrollReadPrefs(NO); });
		});
	}
}
