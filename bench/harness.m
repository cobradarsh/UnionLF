/*
 * Simulator check for Noir Scroll: a dark list like Settings, its scroll bar looked at in code and
 * in pictures.
 *
 * Environment (set by tools/sim_test.sh through SIMCTL_CHILD_):
 *   NS_VARIANT       none | ramp | solid | live
 *   NS_OUT           a folder: result-<variant>.txt goes there; a screenshot is asked for by
 *                    creating shot-request-<variant>-<name> and waiting until the script deletes it
 *   NS_DYLIB         the simulator build of Tweak.m (not loaded for "none")
 *   NOIRSCROLL_PREFS the settings file the tweak reads (written here before it is loaded)
 *
 * Every check writes a PASS or FAIL line; the script fails the run on any FAIL.
 */

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <notify.h>

static NSString *gVariant, *gOut;
static NSMutableString *gLog;
static int gFails;

static void Say(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void Say(NSString *format, ...) {
	va_list args;
	va_start(args, format);
	NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	[gLog appendFormat:@"%@\n", line];
	NSLog(@"[NSHarness] %@", line);
	[gLog writeToFile:[gOut stringByAppendingPathComponent:[NSString stringWithFormat:@"result-%@.txt", gVariant]]
	       atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

static void Check(BOOL ok, NSString *what) {
	if (!ok) gFails++;
	Say(@"%@ %@", ok ? @"PASS" : @"FAIL", what);
}

static void WritePrefs(NSDictionary *prefs) {
	[prefs writeToFile:[NSString stringWithUTF8String:getenv("NOIRSCROLL_PREFS")] atomically:YES];
}

static NSString *Hex(UIColor *color) {
	if (!color) return @"(none)";
	CGFloat r = 0, g = 0, b = 0, a = 0;
	if (![color getRed:&r green:&g blue:&b alpha:&a]) {
		CGFloat w = 0;
		if ([color getWhite:&w alpha:&a]) r = g = b = w; else return color.description;
	}
	return [NSString stringWithFormat:@"#%02X%02X%02X a%.2f", (int)lround(r * 255), (int)lround(g * 255), (int)lround(b * 255), a];
}

static BOOL IsGold(UIColor *color, CGFloat alpha) {
	CGFloat r = 0, g = 0, b = 0, a = 0;
	if (![color getRed:&r green:&g blue:&b alpha:&a]) return NO;
	return fabs(r - 0xCD / 255.0) < 0.02 && fabs(g - 0xA5 / 255.0) < 0.02 && fabs(b - 0x60 / 255.0) < 0.02 && fabs(a - alpha) < 0.02;
}

@interface NSHarnessDelegate : UIResponder <UIApplicationDelegate, UITableViewDataSource>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UITableView *table;
@end

@implementation NSHarnessDelegate

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	return 120;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"row"];
	cell.textLabel.text = [NSString stringWithFormat:@"Row %ld", (long)indexPath.row + 1];
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	return cell;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
	self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
	self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	UIViewController *vc = [UIViewController new];
	self.table = [[UITableView alloc] initWithFrame:vc.view.bounds style:UITableViewStyleInsetGrouped];
	self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	self.table.dataSource = self;
	self.table.backgroundColor = UIColor.blackColor;
	[vc.view addSubview:self.table];
	self.window.rootViewController = vc;
	[self.window makeKeyAndVisible];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self run]; });
	return YES;
}

// the vertical bar of the list
- (UIView *)indicator {
	Class cls = objc_getClass("_UIScrollViewScrollIndicator");
	UIView *best = nil;
	for (UIView *v in self.table.subviews) {
		if (![v isKindOfClass:cls]) continue;
		if (!best || v.bounds.size.height > best.bounds.size.height) best = v;
	}
	return best;
}

- (void)wait:(double)seconds then:(dispatch_block_t)block {
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

// scroll a little and show the bar, so it is laid out and on screen
- (void)nudge:(CGFloat)y {
	[self.table setContentOffset:CGPointMake(0, y) animated:NO];
	[self.table flashScrollIndicators];
	[self.table layoutIfNeeded];
}

// the colour on screen at a point of the bar (fraction 0 = top end, 1 = bottom end)
- (UIColor *)screenColorAt:(CGFloat)fraction of:(UIView *)bar {
	CGRect r = [bar convertRect:bar.bounds toView:self.window];
	CGPoint p = CGPointMake(CGRectGetMidX(r), r.origin.y + 2 + (r.size.height - 4) * fraction);
	UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
	format.scale = 1;
	UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1, 1) format:format];
	UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
		CGContextTranslateCTM(ctx.CGContext, -p.x, -p.y);
		[self.window.layer renderInContext:ctx.CGContext];
	}];
	CGImageRef cg = image.CGImage;
	unsigned char px[4] = {0};
	CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
	CGContextRef c = CGBitmapContextCreate(px, 1, 1, 8, 4, space, kCGImageAlphaPremultipliedLast);
	CGContextDrawImage(c, CGRectMake(0, 0, 1, 1), cg);
	CGContextRelease(c);
	CGColorSpaceRelease(space);
	return [UIColor colorWithRed:px[0] / 255.0 green:px[1] / 255.0 blue:px[2] / 255.0 alpha:1];
}

- (void)describe:(NSString *)when {
	NSString *(*state)(void) = (NSString *(*)(void))dlsym(RTLD_DEFAULT, "NoirScrollDebugState");
	if (state) Say(@"   tweak: %@", state());
	UIView *bar = [self indicator];
	UIView *fill = [bar respondsToSelector:@selector(roundedFillView)] ? [bar valueForKey:@"roundedFillView"] : nil;
	Say(@"-- %@: indicator %@ frame %@ alpha %.2f", when, bar ? NSStringFromClass(bar.class) : @"(none)",
	    NSStringFromCGRect(bar.frame), bar.alpha);
	Say(@"   fill %@ frame %@ colour %@ corner %.1f", fill ? NSStringFromClass(fill.class) : @"(none)",
	    NSStringFromCGRect(fill.frame), Hex(fill.backgroundColor), fill.layer.cornerRadius);
	for (UIView *sub in fill.subviews) {
		Say(@"   in fill: %@ frame %@ hidden %d alpha %.2f layer %@", NSStringFromClass(sub.class), NSStringFromCGRect(sub.frame),
		    sub.hidden, sub.alpha, NSStringFromClass(sub.layer.class));
	}
	for (UIView *sub in bar.subviews) {
		if (sub != fill) Say(@"   in indicator: %@ frame %@", NSStringFromClass(sub.class), NSStringFromCGRect(sub.frame));
	}
	if (bar) Say(@"   on screen: top %@  middle %@  bottom %@", Hex([self screenColorAt:0.05 of:bar]),
	             Hex([self screenColorAt:0.5 of:bar]), Hex([self screenColorAt:0.95 of:bar]));
}

- (UIView *)goldView {
	UIView *fill = [[self indicator] valueForKey:@"roundedFillView"];
	for (UIView *sub in fill.subviews) {
		if ([NSStringFromClass(sub.class) isEqualToString:@"NoirScrollGoldView"]) return sub;
	}
	return nil;
}

- (void)checkLook:(NSString *)look strength:(CGFloat)strength when:(NSString *)when {
	UIView *bar = [self indicator];
	UIView *fill = [bar valueForKey:@"roundedFillView"];
	UIView *gold = [self goldView];
	Check(bar != nil && fill != nil, [NSString stringWithFormat:@"%@: the list has a scroll bar with a fill view", when]);
	if ([look isEqualToString:@"off"]) {
		Check(!IsGold(fill.backgroundColor, fill.backgroundColor ? CGColorGetAlpha(fill.backgroundColor.CGColor) : 0),
		      [NSString stringWithFormat:@"%@: the bar keeps iOS's own colour (%@)", when, Hex(fill.backgroundColor)]);
		Check(!gold || gold.hidden, [NSString stringWithFormat:@"%@: no gold ramp shown", when]);
		return;
	}
	Check(IsGold(fill.backgroundColor, strength),
	      [NSString stringWithFormat:@"%@: the bar's colour is the mid gold #CDA560 at %.2f (%@)", when, strength, Hex(fill.backgroundColor)]);
	if ([look isEqualToString:@"ramp"]) {
		Check(gold && !gold.hidden, [NSString stringWithFormat:@"%@: the gold ramp is inside the bar", when]);
		Check(gold && CGRectEqualToRect(gold.frame, fill.bounds),
		      [NSString stringWithFormat:@"%@: the ramp covers the bar exactly (%@ in %@)", when, NSStringFromCGRect(gold.frame), NSStringFromCGRect(fill.bounds)]);
		Check(gold && fabs(gold.alpha - strength) < 0.01, [NSString stringWithFormat:@"%@: the ramp's strength is %.2f (%.2f)", when, strength, gold.alpha]);
		// on screen, the top end is lighter than the bottom end
		// (the bar fades a moment after a scroll: show it again first, or the picture is of a fading bar)
		[self.table flashScrollIndicators];
		[self.table layoutIfNeeded];
		bar.alpha = 1;
		CGFloat r1 = 0, g1 = 0, b1 = 0, a1 = 0, r2 = 0, g2 = 0, b2 = 0, a2 = 0;
		UIColor *top = [self screenColorAt:0.05 of:bar], *bottom = [self screenColorAt:0.95 of:bar];
		[top getRed:&r1 green:&g1 blue:&b1 alpha:&a1];
		[bottom getRed:&r2 green:&g2 blue:&b2 alpha:&a2];
		Check(r1 + g1 + b1 > r2 + g2 + b2 + 0.3 && r2 > b2 + 0.1,
		      [NSString stringWithFormat:@"%@: on screen the bar runs from light gold at the top to deep gold at the bottom (%@ to %@)", when, Hex(top), Hex(bottom)]);
	} else {
		Check(!gold || gold.hidden, [NSString stringWithFormat:@"%@: solid look, no ramp shown", when]);
		CGFloat r = 0, g = 0, b = 0, a = 0;
		[[self screenColorAt:0.5 of:bar] getRed:&r green:&g blue:&b alpha:&a];
		Check(r > b + 0.1 && g > b + 0.05, [NSString stringWithFormat:@"%@: on screen the bar is gold (%@)", when, Hex([self screenColorAt:0.5 of:bar])]);
	}
}

- (void)shot:(NSString *)name then:(dispatch_block_t)block {
	[self nudge:self.table.contentOffset.y];
	NSString *path = [gOut stringByAppendingPathComponent:[NSString stringWithFormat:@"shot-request-%@-%@", gVariant, name]];
	[@"" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
	__block int tries = 0;
	__block dispatch_block_t poll;
	__weak typeof(self) weakSelf = self;
	dispatch_block_t step = ^{
		if (![NSFileManager.defaultManager fileExistsAtPath:path] || ++tries > 40) {
			if (tries > 40) Say(@"(no screenshot taken for %@)", name);
			block();
			return;
		}
		[weakSelf.table flashScrollIndicators];
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), poll);
	};
	poll = step;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), poll);
}

- (void)finish {
	Say(@"%@: %d failed check(s)", gVariant, gFails);
	[@"" writeToFile:[gOut stringByAppendingPathComponent:[NSString stringWithFormat:@"done-%@", gVariant]] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

- (void)change:(NSDictionary *)prefs then:(dispatch_block_t)block {
	WritePrefs(prefs);
	notify_post("com.adarsh.noirscroll/prefs");
	[self wait:0.6 then:^{
		// a scroll after the change, as on the phone
		[self nudge:self.table.contentOffset.y + 40];
		[self wait:0.3 then:block];
	}];
}

- (void)run {
	[self nudge:900];
	[self wait:0.4 then:^{
		[self describe:@"first"];
		NSString *v = gVariant;
		if ([v isEqualToString:@"none"]) {
			[self checkLook:@"off" strength:1 when:@"without the tweak"];
			[self shot:@"list" then:^{ [self finish]; }];
		} else if ([v isEqualToString:@"ramp"]) {
			[self checkLook:@"ramp" strength:1 when:@"default settings"];
			[self nudge:2400];
			[self wait:0.3 then:^{
				[self checkLook:@"ramp" strength:1 when:@"after scrolling further"];
				[self shot:@"list" then:^{ [self finish]; }];
			}];
		} else if ([v isEqualToString:@"solid"]) {
			[self checkLook:@"solid" strength:0.8 when:@"Solid Gold, Soft"];
			[self shot:@"list" then:^{ [self finish]; }];
		} else {
			// live: settings changed while the bar is on screen
			[self checkLook:@"ramp" strength:1 when:@"live, start"];
			[self change:@{ @"look": @1, @"strength": @0.55 } then:^{
				[self describe:@"after Solid Gold, Subtle"];
				[self checkLook:@"solid" strength:0.55 when:@"live, changed to Solid Gold Subtle"];
				[self change:@{ @"enabled": @NO } then:^{
					[self describe:@"after off"];
					[self checkLook:@"off" strength:1 when:@"live, switched off"];
					[self shot:@"off" then:^{
						[self change:@{ @"look": @0, @"strength": @0.8 } then:^{
							[self describe:@"after back on, Gold Ramp Soft"];
							[self checkLook:@"ramp" strength:0.8 when:@"live, back on as Gold Ramp Soft"];
							[self finish];
						}];
					}];
				}];
			}];
		}
	}];
}

@end

int main(int argc, char *argv[]) {
	@autoreleasepool {
		gVariant = [NSString stringWithUTF8String:getenv("NS_VARIANT") ?: "none"];
		gOut = [NSString stringWithUTF8String:getenv("NS_OUT") ?: "/tmp"];
		gLog = [NSMutableString new];
		Say(@"variant %@, iOS %@", gVariant, UIDevice.currentDevice.systemVersion);
		if (![gVariant isEqualToString:@"none"]) {
			if ([gVariant isEqualToString:@"solid"]) WritePrefs(@{ @"look": @1, @"strength": @0.8 });
			else [[NSFileManager defaultManager] removeItemAtPath:[NSString stringWithUTF8String:getenv("NOIRSCROLL_PREFS")] error:NULL];
			const char *dylib = getenv("NS_DYLIB");
			void *handle = dylib ? dlopen(dylib, RTLD_NOW) : NULL;
			Check(handle != NULL, [NSString stringWithFormat:@"the tweak loads (%s)", handle ? "ok" : dlerror()]);
		}
		return UIApplicationMain(argc, argv, nil, NSStringFromClass(NSHarnessDelegate.class));
	}
}
