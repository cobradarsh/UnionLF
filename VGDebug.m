// Test commands. Off unless a marker file exists:
//   on the phone   <jailbreak root>/var/mobile/Library/VidGrab/diag      (tools/phone.sh diag on)
//   in tests       $VIDGRAB_DIR/diag
// While it exists, an app with VidGrab looks twice a second for a command file in that folder
// (cmd-<executable name>.txt, or cmd.txt for whichever app is running). Its first line is a
// token; a file is run once per token. The answers go to the log (vidgrab.log in the app's
// temporary folder), pictures next to it.
//
//   state                 version, hooks, settings, windows
//   layers [full]         every player layer: where, ready, playing, what it plays, its button
//   press [x y]           what a hold at that point does (default: the middle of the first video)
//   tap                   what a tap on the first download button does (saves, unless Settings say otherwise)
//   buttonhold            what a hold on the first download button does (the menu)
//   pictures              every picture with a button or a claim to one: what it is, where, its button
//   pictap [n]            what a tap on the button of the n-th picture with a button does (default the first)
//   pichold [n]           the same for a hold on that button (the menu)
//   scan                  everything on screen drawn as a large image, known to VidGrab or not
//   fields [n] [a.b]      the n-th video's own loader (an app's, as Reddit's vdr://load): the fields of the object
//                         at that path of field names from it (memory read only; addresses and text shown)
//   dig [n]               the web addresses inside that loader's objects, with the path that led to each
//   netwatch | netseen    note the video addresses the app requests from now on; list them
//   item                  each video on screen: the address its player was given, the app's loader, its access log
//   grab [n]              download the n-th video on screen into the work folder only (not Photos): "Fetched: …"
//   buttons               how many download buttons are drawn, and how many of them where none belongs
//                         (the keyboard's window, GIF Stash's panel); which windows hold players
//   recognizers [where]   every recognizer (iOS's own too) and interaction on the views under that point
//   finger <where> <s>    a real touch (through UIKit, see VGFinger.m) held for s seconds, then what VidGrab
//                         did: save, menu, share, nothing. where: button (the first video's button), video
//                         (its middle), picture<n> (the n-th picture's button), or x,y
//   hit [x y]             what a touch at the point (default: the first button) lands on in the app
//   menu                  the entries of the open menu
//   choose <title>        run the entry whose title starts so
//   dismiss               close the menu or sheet
//   fetch|save|share|stash <url>   run a download of that address (fetch: only make the file)
//   result                how the last download ended
//   cancel                stop the running download
//   photos                how many videos Photos holds, and whether the VidGrab album exists
//   shot <name>           picture of the screen as the app draws it → vidgrab-<name>.jpg
//   set <key> <value>     tests only: change a setting
//   override <key> <v>    change a setting in this app's memory only, also on the phone (override clear: all back)
//   wait <seconds>, mark <text>
#import "VidGrabUI.h"
#import <Photos/Photos.h>

static NSMutableArray<NSString *> *gLines;
static BOOL gRunning;
static NSString *gLastToken;

static NSString *VGDebugFolder(void) {
    return VGTestFolder() ?: [VGRoot() stringByAppendingPathComponent:@"var/mobile/Library/VidGrab"];
}

static NSString *VGDebugOut(void) {
    return VGTestFolder() ?: NSTemporaryDirectory();
}

static NSString *VGShort(VGSource *source, BOOL full) {
    if (!source) return @"nothing VidGrab can save";
    if (source.isPicture) return full && source.url ? [NSString stringWithFormat:@"%@ from %@", source.shortName, source.url.absoluteString] : source.shortName;
    if (full) {
        NSString *what = source.url.absoluteString ?: (source.inAppOnly ? @"copied out of the app's own player" : NSStringFromClass(source.asset.class));
        return [NSString stringWithFormat:@"%@; headers: %@", what, source.headers.count ? [source.headers.allKeys componentsJoinedByString:@", "] : @"none"];
    }
    return [NSString stringWithFormat:@"%@ (%@%@)", source.shortName, source.url.path.lastPathComponent ?: NSStringFromClass(source.asset.class),
            source.headers.count ? @", with headers" : @""];
}

static UIWindow *VGFirstWindowWithVideo(AVPlayerLayer **layerOut) {
    for (UIWindow *window in VGAppWindows()) {
        for (AVPlayerLayer *layer in VGKnownPlayerLayers()) {
            if (CGRectIsNull(VGLayerFrameInWindow(layer, window)) || !VGSourceForPlayerLayer(layer)) continue;
            if (layerOut) *layerOut = layer;
            return window;
        }
    }
    return VGAppWindows().firstObject;
}

/// A point named the way the test commands name them: button (the first video's button), video (its
/// middle), picture<n> (the n-th picture's button), or x,y.
static BOOL VGResolvePoint(NSString *where, UIWindow **windowOut, CGPoint *pointOut) {
    if ([where isEqualToString:@"button"] || [where isEqualToString:@"video"]) {
        AVPlayerLayer *first = nil;
        UIWindow *window = VGFirstWindowWithVideo(&first);
        CGRect area = first ? ([where isEqualToString:@"button"] ? VGBadgeFrameInWindow(first, window) : VGLayerFrameInWindow(first, window)) : CGRectNull;
        if (CGRectIsNull(area)) return NO;
        *windowOut = window;
        *pointOut = CGPointMake(CGRectGetMidX(area), CGRectGetMidY(area));
        return YES;
    }
    if ([where hasPrefix:@"picture"]) {
        NSUInteger wanted = (NSUInteger)MAX(0, [where substringFromIndex:7].integerValue), seen = 0;
        VGLayoutPictures();
        for (UIWindow *candidate in VGAppWindows()) {
            for (CALayer *layer in VGKnownPictureLayers()) {
                if (VGHostView(layer).window != candidate) continue;
                CGRect badge = VGBadgeFrameInWindow(layer, candidate);
                if (CGRectIsNull(badge)) continue;
                if (seen++ != wanted) continue;
                *windowOut = candidate;
                *pointOut = CGPointMake(CGRectGetMidX(badge), CGRectGetMidY(badge));
                return YES;
            }
        }
        return NO;
    }
    if ([where containsString:@","]) {
        NSArray<NSString *> *xy = [where componentsSeparatedByString:@","];
        UIWindow *window = VGAppWindows().firstObject;
        if (!window || xy.count < 2) return NO;
        *windowOut = window;
        *pointOut = CGPointMake(xy[0].doubleValue, xy[1].doubleValue);
        return YES;
    }
    return NO;
}

static NSString *VGStateWord(UIGestureRecognizerState state) {
    NSArray<NSString *> *words = @[@"possible", @"began", @"changed", @"ended", @"cancelled", @"failed"];
    return (NSUInteger)state < words.count ? words[(NSUInteger)state] : @"?";
}

static void VGShot(NSString *name) {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray new];
    UIWindowScene *first = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        if (!first) first = (UIWindowScene *)scene;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) if (!window.isHidden) [windows addObject:window];
    }
    [windows sortUsingComparator:^NSComparisonResult(UIWindow *a, UIWindow *b) {
        return a.windowLevel < b.windowLevel ? NSOrderedAscending : (a.windowLevel > b.windowLevel ? NSOrderedDescending : NSOrderedSame);
    }];
    CGRect bounds = first ? first.coordinateSpace.bounds : UIScreen.mainScreen.bounds;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = 2;
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:bounds.size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [UIColor.blackColor setFill];
        UIRectFill(bounds);
        for (UIWindow *window in windows) [window drawViewHierarchyInRect:window.frame afterScreenUpdates:NO];
    }];
    NSString *path = [VGDebugOut() stringByAppendingPathComponent:[NSString stringWithFormat:@"vidgrab-%@.jpg", name]];
    BOOL ok = [UIImageJPEGRepresentation(image, 0.8) writeToFile:path atomically:YES];
    VGLog(@"shot %@: %@ (%lu windows)", name, ok ? path : @"could not be written", (unsigned long)windows.count);
}

static void VGRunNext(void);

static void VGRunLine(NSString *line) {
    NSArray<NSString *> *words = [line componentsSeparatedByString:@" "];
    NSString *command = words.firstObject;
    NSString *rest = words.count > 1 ? [[words subarrayWithRange:NSMakeRange(1, words.count - 1)] componentsJoinedByString:@" "] : @"";

    if ([command isEqualToString:@"mark"]) {
        VGLog(@"mark: %@", rest);
    } else if ([command isEqualToString:@"wait"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0.05, rest.doubleValue) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ VGRunNext(); });
        return;
    } else if ([command isEqualToString:@"state"]) {
        NSMutableArray<NSString *> *windows = [NSMutableArray new];
        for (UIWindow *window in VGAppWindows()) [windows addObject:[NSString stringWithFormat:@"%@%@", NSStringFromClass(window.class), window.isKeyWindow ? @" (key)" : @""]];
        UIWindow *overlay = [VGOverlay window];
        VGLog(@"state: VidGrab %@, %@, enabled %d, button %d pictures %d corner %ld, hold %ld fingers %.2f s, block app hold %d, action %ld, tap %ld, quality %ld, album %d; "
              @"windows: %@; overlay %@; pill %@; download %@; players known %lu",
              VG_VERSION, VGCaptureHookSummary(), [VGPrefs enabled], [VGPrefs badge], [VGPrefs pictures], (long)[VGPrefs badgeCorner], (long)[VGPrefs holdFingers],
              [VGPrefs holdTime], [VGPrefs blockAppHold], (long)[VGPrefs action], (long)[VGPrefs tapAction], (long)[VGPrefs maxHeight], [VGPrefs album],
              [windows componentsJoinedByString:@", "], overlay ? (overlay.isHidden ? @"hidden" : (overlay.isKeyWindow ? @"shown, key" : @"shown")) : @"none",
              [VGPill stateForLog], VGDownloadRunning() ? @"running" : @"idle", (unsigned long)VGKnownPlayerLayers().count);
    } else if ([command isEqualToString:@"layers"]) {
        BOOL full = [rest isEqualToString:@"full"];
        NSArray<AVPlayerLayer *> *layers = VGKnownPlayerLayers();
        NSArray<UIWindow *> *windows = VGAppWindows();
        VGLog(@"layers: %lu known", (unsigned long)layers.count);
        NSUInteger number = 0;
        for (AVPlayerLayer *layer in layers) {
            UIWindow *home = nil;
            CGRect frame = CGRectNull;
            for (UIWindow *window in windows) {
                frame = VGLayerFrameInWindow(layer, window);
                if (!CGRectIsNull(frame)) { home = window; break; }
            }
            CGRect badge = home ? VGBadgeFrameInWindow(layer, home) : CGRectNull;
            CGPoint centre = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
            VGLog(@"    %lu: %@ ready %d rate %.1f; %@; button %@%@", (unsigned long)number++,
                  home ? [NSString stringWithFormat:@"%@ in %@", NSStringFromCGRect(frame), NSStringFromClass(home.class)] : @"not on screen",
                  layer.isReadyForDisplay, layer.player.rate, VGShort(VGSourceForPlayerLayer(layer), full),
                  CGRectIsNull(badge) ? @"hidden" : NSStringFromCGRect(badge),
                  home ? (VGLayerCoveredAtPoint(layer, home, centre) ? @"; covered at its middle" : @"; open at its middle") : @"");
        }
    } else if ([command isEqualToString:@"press"] || [command isEqualToString:@"tap"] || [command isEqualToString:@"buttonhold"] || [command isEqualToString:@"hit"]) {
        AVPlayerLayer *first = nil;
        UIWindow *window = VGFirstWindowWithVideo(&first);
        CGPoint point = CGPointZero;
        BOOL given = words.count >= 3;
        if (given) {
            point = CGPointMake(words[1].doubleValue, words[2].doubleValue);
        } else if (first && window) {
            CGRect badge = VGBadgeFrameInWindow(first, window);
            CGRect frame = VGLayerFrameInWindow(first, window);
            BOOL useBadge = ![command isEqualToString:@"press"] && !CGRectIsNull(badge);
            point = useBadge ? CGPointMake(CGRectGetMidX(badge), CGRectGetMidY(badge)) : CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
        }
        if (!window) {
            VGLog(@"%@: no window", command);
        } else if ([command isEqualToString:@"hit"]) {
            VGLog(@"hit %@: %@; a tap here would be %@", NSStringFromCGPoint(point), VGDescribeTouchAt(window, point),
                  VGBadgeLayerAtPoint(window, point) ? @"VidGrab's" : @"the app's");
        } else if ([command isEqualToString:@"press"]) {
            AVPlayerLayer *layer = VGPlayerLayerAtPoint(window, point);
            VGLog(@"press %@: %@", NSStringFromCGPoint(point), layer ? VGShort(VGSourceForPlayerLayer(layer), NO) : @"no video there: VidGrab stays out of it");
            if (layer) VGTrigger(VGSourceForPlayerLayer(layer), window, CGRectMake(point.x, point.y, 1, 1));
        } else {
            CALayer *layer = VGBadgeLayerAtPoint(window, point);
            VGLog(@"tap %@: %@", NSStringFromCGPoint(point), layer ? VGShort(VGSourceForBadgeLayer(layer), NO) : @"no download button there");
            if (layer) VGTriggerAction(VGSourceForBadgeLayer(layer), window, VGBadgeFrameInWindow(layer, window), [command isEqualToString:@"buttonhold"] ? 0 : [VGPrefs tapAction]);
        }
    } else if ([command isEqualToString:@"pictures"] || [command isEqualToString:@"pictap"] || [command isEqualToString:@"pichold"]) {
        VGLayoutPictures();
        NSMutableArray<CALayer *> *withButton = [NSMutableArray new];
        NSMutableArray<UIWindow *> *homes = [NSMutableArray new];
        NSUInteger listed = 0;
        for (UIWindow *window in VGAppWindows()) {
            for (CALayer *layer in VGKnownPictureLayers()) {
                if (VGHostView(layer).window != window || CGRectIsNull(VGLayerFrameInWindow(layer, window))) continue;
                if (!CGRectIsNull(VGBadgeFrameInWindow(layer, window))) {
                    [withButton addObject:layer];
                    [homes addObject:window];
                }
                if ([command isEqualToString:@"pictures"] && listed < 30) VGLog(@"    picture %lu: %@", (unsigned long)listed++, VGDescribePictureLayer(layer, window));
            }
        }
        if ([command isEqualToString:@"pictures"]) {
            VGLog(@"pictures: %lu known, %lu on screen, %lu with a button", (unsigned long)VGKnownPictureLayers().count, (unsigned long)listed,
                  (unsigned long)withButton.count);
        } else {
            NSUInteger index = (NSUInteger)MAX(0, rest.integerValue);
            if (index >= withButton.count) {
                VGLog(@"pictap %lu: no such picture button (%lu on screen)", (unsigned long)index, (unsigned long)withButton.count);
            } else {
                CALayer *layer = withButton[index];
                UIWindow *window = homes[index];
                CGRect badge = VGBadgeFrameInWindow(layer, window);
                CGPoint point = CGPointMake(CGRectGetMidX(badge), CGRectGetMidY(badge));
                CALayer *hit = VGBadgeLayerAtPoint(window, point);
                VGLog(@"pictap %lu at %@: %@", (unsigned long)index, NSStringFromCGPoint(point),
                      hit ? VGShort(VGSourceForBadgeLayer(hit), YES) : @"the button takes no tap there");
                if (hit) VGTriggerAction(VGSourceForBadgeLayer(hit), window, badge, [command isEqualToString:@"pichold"] ? 0 : [VGPrefs tapAction]);
            }
        }
    } else if ([command isEqualToString:@"recognizers"]) {
        // everything that takes touches under a point: each view's recognizers (iOS's own too) and interactions
        NSString *where = words.count > 1 ? words[1] : @"button";
        UIWindow *window = nil;
        CGPoint point = CGPointZero;
        if (!VGResolvePoint(where, &window, &point)) {
            VGLog(@"recognizers %@: nothing there", where);
        } else {
            VGLog(@"recognizers at %@ (%@):", NSStringFromCGPoint(point), where);
            for (UIView *view = [window hitTest:point withEvent:nil]; view; view = view.superview) {
                NSMutableArray<NSString *> *parts = [NSMutableArray new];
                for (UIGestureRecognizer *r in view.gestureRecognizers) {
                    [parts addObject:[NSString stringWithFormat:@"%@%@%@", NSStringFromClass(r.class), r.isEnabled ? @"" : @" (off)",
                                      r.state == UIGestureRecognizerStatePossible ? @"" : [@" " stringByAppendingString:VGStateWord(r.state)]]];
                }
                for (id<UIInteraction> interaction in view.interactions) {
                    [parts addObject:[NSString stringWithFormat:@"[%@]", NSStringFromClass([(NSObject *)interaction class])]];
                }
                if (parts.count) VGLog(@"    %@: %@", NSStringFromClass(view.class), [parts componentsJoinedByString:@", "]);
            }
        }
    } else if ([command isEqualToString:@"finger"] && words.count >= 3) {
        NSString *where = words[1];
        NSTimeInterval seconds = MAX(0.03, words[2].doubleValue);
        UIWindow *window = nil;
        CGPoint point = CGPointZero;
        BOOL found = VGResolvePoint(where, &window, &point);
        if (!found) {
            VGLog(@"finger %@ %.2f s: nothing there to press", where, seconds);
        } else {
            VGTakeTriggers();
            NSString *start = [NSString stringWithFormat:@"finger %@ %.2f s at %@", where, seconds, NSStringFromCGPoint(point)];
            VGFingerPress(window, point, seconds, ^(NSString *problem) {
                // a moment for what the lift sets off (a tap is recognized as the finger comes up)
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    NSMutableArray<NSString *> *did = [NSMutableArray new];
                    for (NSNumber *action in VGTakeTriggers()) {
                        NSInteger a = action.integerValue;
                        [did addObject:a == 1 ? @"save" : a == 2 ? @"share" : a == 3 ? @"stash" : @"menu"];
                    }
                    VGLog(@"%@: %@ → %@; menu %@; download %@", start, problem ?: @"sent", did.count ? [did componentsJoinedByString:@" + "] : @"nothing",
                          [VGMenu current] && [VGOverlay presented] ? @"open" : @"closed", VGDownloadRunning() ? @"running" : @"idle");
                    VGRunNext();
                });
            });
            return;
        }
    } else if ([command isEqualToString:@"item"] || [command isEqualToString:@"grab"]) {
        // the players on screen, in the order "layers" lists them
        NSMutableArray<AVPlayerLayer *> *shown = [NSMutableArray new];
        NSMutableArray<UIWindow *> *homes = [NSMutableArray new];
        for (AVPlayerLayer *layer in VGKnownPlayerLayers()) {
            for (UIWindow *window in VGAppWindows()) {
                if (CGRectIsNull(VGLayerFrameInWindow(layer, window))) continue;
                [shown addObject:layer];
                [homes addObject:window];
                break;
            }
        }
        NSUInteger wanted = (NSUInteger)MAX(0, rest.integerValue);
        if (rest.length && [rest rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) {
            // a player named by (part of) the address it was given, e.g. "grab vdr://load"
            wanted = NSNotFound;
            for (NSUInteger i = 0; i < shown.count; i++) {
                AVAsset *asset = shown[i].player.currentItem.asset;
                NSString *address = [asset isKindOfClass:AVURLAsset.class] ? ((AVURLAsset *)asset).URL.absoluteString : @"";
                if ([address containsString:rest]) { wanted = i; break; }
            }
        }
        if ([command isEqualToString:@"grab"]) {
            // a real download of that video, kept in the work folder only (not Photos, not shared)
            VGSource *source = wanted < shown.count ? VGSourceForPlayerLayer(shown[wanted]) : nil;
            VGLog(@"grab %lu: %@", (unsigned long)wanted, source ? VGShort(source, YES) : @"no such video on screen");
            if (source) VGStartDownload(source, VGDeliverNothing, nil, homes[wanted]);
        } else {
            VGLog(@"item: %lu players on screen", (unsigned long)shown.count);
            for (NSUInteger i = 0; i < shown.count && i < 4; i++) {
                AVPlayerItem *item = shown[i].player.currentItem;
                AVAsset *asset = item.asset;
                NSString *address = [asset isKindOfClass:AVURLAsset.class] ? ((AVURLAsset *)asset).URL.absoluteString : NSStringFromClass(asset.class);
                id loader = [asset isKindOfClass:AVURLAsset.class] ? ((AVURLAsset *)asset).resourceLoader.delegate : nil;
                NSError *problem = nil;
                AVKeyValueStatus tracks = [asset statusOfValueForKey:@"tracks" error:&problem];
                NSString *trackText = tracks == AVKeyValueStatusLoaded
                    ? [NSString stringWithFormat:@"%lu video, %lu sound", (unsigned long)[asset tracksWithMediaType:AVMediaTypeVideo].count,
                       (unsigned long)[asset tracksWithMediaType:AVMediaTypeAudio].count]
                    : [NSString stringWithFormat:@"not loaded (%ld)", (long)tracks];
                VGLog(@"    %lu: %@; loader %@; tracks %@; picture %.0fx%.0f; %.1f s", (unsigned long)i, address,
                      loader ? NSStringFromClass([loader class]) : @"none", trackText, item.presentationSize.width, item.presentationSize.height,
                      CMTIME_IS_NUMERIC(item.duration) ? CMTimeGetSeconds(item.duration) : -1.0);
                NSArray<AVPlayerItemAccessLogEvent *> *events = item.accessLog.events;
                NSUInteger from = events.count > 3 ? events.count - 3 : 0;
                for (NSUInteger e = from; e < events.count; e++) {
                    AVPlayerItemAccessLogEvent *event = events[e];
                    VGLog(@"       access %lu/%lu: %@ (server %@, %.0f kbps, %ld requests, %@)", (unsigned long)e + 1, (unsigned long)events.count,
                          event.URI ?: @"-", event.serverAddress ?: @"-", event.indicatedBitrate / 1000, (long)event.numberOfMediaRequests,
                          event.playbackType ?: @"-");
                }
                AVPlayerItemErrorLogEvent *last = item.errorLog.events.lastObject;
                if (last) VGLog(@"       error: %ld %@ %@ (%@)", (long)last.errorStatusCode, last.errorDomain, last.errorComment ?: @"", last.URI ?: @"-");
                VGSource *takes = VGSourceForPlayerLayer(shown[i]);
                VGResolveInAppSource(takes);
                VGLog(@"       VidGrab takes: %@%@", VGShort(takes, YES), takes.offersQualities && VGRedditMasterURL(takes.url)
                      ? [@" → full list " stringByAppendingString:VGRedditMasterURL(takes.url).absoluteString] : @"");
            }
        }
    } else if ([command isEqualToString:@"dig"] || [command isEqualToString:@"fields"]) {
        // what the app's own loader of a video on screen keeps: its fields, and the web addresses inside
        AVPlayerLayer *chosen = nil;
        NSUInteger index = 0, wanted = words.count > 1 ? (NSUInteger)MAX(0, words[1].integerValue) : 0;
        NSString *fieldPath = words.count > 2 ? words[2] : @"";
        for (AVPlayerLayer *layer in VGKnownPlayerLayers()) {
            BOOL onScreen = NO;
            for (UIWindow *window in VGAppWindows()) if (!CGRectIsNull(VGLayerFrameInWindow(layer, window))) onScreen = YES;
            if (!onScreen) continue;
            if (index++ == wanted) { chosen = layer; break; }
        }
        AVAsset *asset = chosen.player.currentItem.asset;
        id loader = [asset isKindOfClass:AVURLAsset.class] ? ((AVURLAsset *)asset).resourceLoader.delegate : nil;
        if (!loader) {
            VGLog(@"%@ %lu: no video on screen with a loader of the app's own", command, (unsigned long)wanted);
        } else if ([command isEqualToString:@"fields"]) {
            NSArray<NSString *> *lines = VGDescribeFields(loader, fieldPath);
            VGLog(@"fields of %@ at %@ (%lu):", NSStringFromClass([loader class]), fieldPath.length ? fieldPath : @"its top", (unsigned long)lines.count);
            for (NSString *line in lines) VGLog(@"    %@", line);
        } else {
            CFTimeInterval started = CACurrentMediaTime();
            NSArray<VGDigFind *> *finds = VGDigURLs(loader, 1500, 0.8);
            VGLog(@"dig %lu in %@: %lu addresses in %.0f ms", (unsigned long)wanted, NSStringFromClass([loader class]), (unsigned long)finds.count,
                  (CACurrentMediaTime() - started) * 1000);
            for (VGDigFind *find in [finds subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)40, finds.count))]) {
                VGLog(@"    %@  ← %@", find.address, find.path);
            }
        }
    } else if ([command isEqualToString:@"netwatch"]) {
        VGWatchRequests();
    } else if ([command isEqualToString:@"netseen"]) {
        NSArray<NSString *> *seen = VGWatchedRequests();
        VGLog(@"netseen: %lu video requests noted", (unsigned long)seen.count);
        for (NSString *line in [seen subarrayWithRange:NSMakeRange(seen.count > 30 ? seen.count - 30 : 0, MIN((NSUInteger)30, seen.count))]) {
            VGLog(@"    %@", line);
        }
    } else if ([command isEqualToString:@"buttons"]) {
        // every download button drawn, in whatever window: none belongs in the keyboard's window or in GIF Stash's panel
        NSUInteger onVideos = 0, onPictures = 0, outside = 0, inPanel = 0, ready = 0;
        NSCountedSet<NSString *> *homes = [NSCountedSet new];
        for (AVPlayerLayer *layer in VGKnownPlayerLayers()) {
            UIView *host = VGHostView(layer);
            if (host.window) [homes addObject:NSStringFromClass(host.window.class)];
            if (layer.isReadyForDisplay && host.window) ready++;
            if (!VGBadgeShowing(layer)) continue;
            onVideos++;
            if (!VGWindowIsWatched(host.window)) outside++;
            if (VGInGifStashPanel(host)) inPanel++;
        }
        for (CALayer *layer in VGKnownPictureLayers()) {
            if (!VGBadgeShowing(layer)) continue;
            UIView *host = VGHostView(layer);
            onPictures++;
            if (!VGWindowIsWatched(host.window)) outside++;
            if (VGInGifStashPanel(host)) inPanel++;
        }
        NSMutableArray<NSString *> *where = [NSMutableArray new];
        for (NSString *name in [homes.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
            [where addObject:[NSString stringWithFormat:@"%@ %lu", name, (unsigned long)[homes countForObject:name]]];
        }
        VGLog(@"buttons: %lu on videos, %lu on pictures; %lu outside the app's own windows, %lu in GIF Stash's panel; players in windows: %@; %lu ready",
              (unsigned long)onVideos, (unsigned long)onPictures, (unsigned long)outside, (unsigned long)inPanel,
              where.count ? [where componentsJoinedByString:@", "] : @"none", (unsigned long)ready);
    } else if ([command isEqualToString:@"scan"]) {
        VGLogPictureScan(VGAppWindows().firstObject);
    } else if ([command isEqualToString:@"menu"]) {
        VGMenu *menu = [VGMenu current];
        VGLog(@"menu: %@", menu ? [menu.titles componentsJoinedByString:@" | "] : @"none open");
    } else if ([command isEqualToString:@"choose"]) {
        VGMenu *menu = [VGMenu current];
        VGLog(@"choose %@: %@", rest, menu ? ([menu choose:rest] ? @"done" : @"no such entry") : @"no menu open");
    } else if ([command isEqualToString:@"dismiss"]) {
        [VGOverlay dismissPresented:nil];
        VGLog(@"dismiss");
    } else if ([@[@"fetch", @"save", @"share", @"stash"] containsObject:command]) {
        VGSource *source = [VGSource new];
        source.url = [NSURL URLWithString:rest];
        VGDelivery delivery = [command isEqualToString:@"save"] ? VGDeliverPhotos : [command isEqualToString:@"share"] ? VGDeliverShare
            : [command isEqualToString:@"stash"] ? VGDeliverStash : VGDeliverNothing;
        VGLog(@"%@ %@", command, source.url ? source.shortName : @"(not an address)");
        if (source.url) VGStartDownload(source, delivery, nil, VGAppWindows().firstObject);
    } else if ([command isEqualToString:@"result"]) {
        VGLog(@"result: %@; download %@; queue %lu; pill %@", VGLastDownloadResult(), VGDownloadRunning() ? @"running" : @"idle",
              (unsigned long)VGQueueCount(), [VGPill stateForLog]);
    } else if ([command isEqualToString:@"cancel"]) {
        VGCancelDownload();
        VGLog(@"cancel");
    } else if ([command isEqualToString:@"photos"]) {
        PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
        if (status != PHAuthorizationStatusAuthorized) {
            VGLog(@"photos: full access not given (status %ld), cannot count", (long)status);
        } else {
            NSUInteger videos = [PHAsset fetchAssetsWithMediaType:PHAssetMediaTypeVideo options:nil].count;
            NSUInteger pictures = [PHAsset fetchAssetsWithMediaType:PHAssetMediaTypeImage options:nil].count;
            PHFetchResult<PHAssetCollection *> *albums = [PHAssetCollection fetchAssetCollectionsWithType:PHAssetCollectionTypeAlbum
                                                                                                  subtype:PHAssetCollectionSubtypeAlbumRegular options:nil];
            __block NSInteger inAlbum = -1;
            [albums enumerateObjectsUsingBlock:^(PHAssetCollection *album, NSUInteger index, BOOL *stop) {
                if ([album.localizedTitle isEqualToString:@"VidGrab"]) inAlbum = (NSInteger)[PHAsset fetchAssetsInAssetCollection:album options:nil].count;
            }];
            VGLog(@"photos: %lu videos, %lu pictures; VidGrab album %@", (unsigned long)videos, (unsigned long)pictures,
                  inAlbum < 0 ? @"does not exist" : [NSString stringWithFormat:@"holds %ld", (long)inAlbum]);
        }
    } else if ([command isEqualToString:@"shot"]) {
        VGShot(rest.length ? rest : @"shot");
    } else if ([command isEqualToString:@"override"] && words.count >= 2) {
        if ([words[1] isEqualToString:@"clear"]) {
            VGOverridePref(nil, nil);
            VGLog(@"override: cleared, the settings file counts again");
        } else if (words.count >= 3) {
            VGOverridePref(words[1], @(words[2].doubleValue));
            VGLog(@"override %@ = %@ (this app, until cleared or restarted)", words[1], words[2]);
        }
    } else if ([command isEqualToString:@"set"] && VGTestFolder() && words.count >= 3) {
        NSString *path = [VGTestFolder() stringByAppendingPathComponent:@"prefs.plist"];
        NSMutableDictionary *prefs = [NSMutableDictionary dictionaryWithContentsOfFile:path] ?: [NSMutableDictionary new];
        prefs[words[1]] = @(words[2].doubleValue);
        [prefs writeToFile:path atomically:YES];
        [VGPrefs reload];
        VGLog(@"set %@ = %@", words[1], words[2]);
    } else if (command.length) {
        VGLog(@"unknown command: %@", line);
    }
    dispatch_async(dispatch_get_main_queue(), ^{ VGRunNext(); });
}

static void VGRunNext(void) {
    if (gLines.count == 0) {
        gRunning = NO;
        return;
    }
    NSString *line = [gLines.firstObject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [gLines removeObjectAtIndex:0];
    @try {
        VGRunLine(line);
    } @catch (NSException *exception) {
        VGLog(@"command \"%@\" threw %@: %@", line, exception.name, exception.reason);
        dispatch_async(dispatch_get_main_queue(), ^{ VGRunNext(); });
    }
}

static void VGPoll(void) {
    if (gRunning) return;
    NSString *folder = VGDebugFolder();
    NSString *name = NSBundle.mainBundle.executablePath.lastPathComponent ?: @"app";
    NSString *text = nil;
    for (NSString *file in @[[NSString stringWithFormat:@"cmd-%@.txt", name], @"cmd.txt"]) {
        text = [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:file] encoding:NSUTF8StringEncoding error:NULL];
        if (text.length) break;
    }
    if (!text.length) return;
    NSMutableArray<NSString *> *lines = [[text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] mutableCopy];
    NSString *token = [lines.firstObject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!token.length || [token isEqualToString:gLastToken]) return;
    // a command file is run once, also across restarts of the app
    NSString *seen = [NSTemporaryDirectory() stringByAppendingPathComponent:@"vidgrab-cmd.last"];
    if (!gLastToken) {
        NSString *before = [NSString stringWithContentsOfFile:seen encoding:NSUTF8StringEncoding error:NULL];
        if ([before isEqualToString:token]) {
            gLastToken = token;
            return;
        }
    }
    gLastToken = token;
    [token writeToFile:seen atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [lines removeObjectAtIndex:0];
    gLines = lines;
    gRunning = YES;
    VGLog(@"commands %@: %lu lines", token, (unsigned long)lines.count);
    VGRunNext();
}

void VGDebugStart(void) {
    NSString *marker = [VGDebugFolder() stringByAppendingPathComponent:@"diag"];
    if (![NSFileManager.defaultManager fileExistsAtPath:marker]) return;
    static dispatch_source_t timer;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), 500 * NSEC_PER_MSEC, 100 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        // the marker being taken away ends the watching, without a restart of the app
        if (![NSFileManager.defaultManager fileExistsAtPath:marker]) {
            dispatch_source_cancel(timer);
            VGLog(@"test commands off (marker removed)");
            return;
        }
        VGPoll();
    });
    dispatch_resume(timer);
    VGLog(@"test commands on (%@)", marker);
}
