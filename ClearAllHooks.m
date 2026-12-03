/*  ClearAllHooks.m — the tap on the Clear All icon.

    A tap on a Home Screen icon goes (iOS 16.5):
      SBIconView tap -> -[SBHIconManager iconTapped:] (jiggle mode, folders, widgets are dealt with there)
                     -> -[SBHIconManager launchFromIconView:withActions:]       <- hooked
                     -> -[SBIconController _launchFromIconView:withActions:]    <- hooked too (the delegate)
                     -> the app is launched
    For the Clear All icon the first of the two that sees it clears the notifications instead and
    the app is never started. Every other icon goes on as before. The same holds in a folder, in the
    dock and in the App Library (its icons have the same icon manager). The names were checked in
    the phone's 16.5 shared cache (iOS 17 adds a modifierFlags: argument).                       */

#import "ClearAll.h"

static void (*orig_mgr_launch)(id, SEL, id, id);
static void (*orig_ctl_launch)(id, SEL, id, id);

BOOL ClearAllIsOurIconView(id iconView) {
    if (!iconView) return NO;
    id icon = ClearAllMsg(iconView, @"icon");
    NSString *bid = ClearAllStr(icon, @"applicationBundleID");
    if (!bid.length) bid = ClearAllStr(icon, @"leafIdentifier");
    return [bid isEqualToString:CLEARALL_APP_ID];
}

void ClearAllIconTapped(id iconView, NSString *where) {
    ClearAllPulse([iconView isKindOfClass:UIView.class] ? iconView : nil);
    [[ClearAllEngine shared] clearFrom:where done:nil];
}

static void hook_mgr_launch(id self, SEL _cmd, id iconView, id actions) {
    @try {
        if (ClearAllIsOurIconView(iconView)) { ClearAllIconTapped(iconView, @"icon"); return; }
    } @catch (NSException *e) {
        ClearAllLog(@"icon tap threw %@", e.reason);
    }
    orig_mgr_launch(self, _cmd, iconView, actions);
}

static void hook_ctl_launch(id self, SEL _cmd, id iconView, id actions) {
    @try {
        if (ClearAllIsOurIconView(iconView)) { ClearAllIconTapped(iconView, @"icon (controller)"); return; }
    } @catch (NSException *e) {
        ClearAllLog(@"icon tap threw %@", e.reason);
    }
    orig_ctl_launch(self, _cmd, iconView, actions);
}

// void, two object arguments: the shape both hooks are written for
static BOOL ClearAllTwoObjects(NSString *className, NSString *selName) {
    Class c = NSClassFromString(className);
    NSMethodSignature *sig = [c instanceMethodSignatureForSelector:NSSelectorFromString(selName)];
    if (!sig) return NO;
    return sig.numberOfArguments == 4 && sig.methodReturnType[0] == 'v' && [sig getArgumentTypeAtIndex:2][0] == '@' &&
           [sig getArgumentTypeAtIndex:3][0] == '@';
}

BOOL ClearAllInstallHooks(void) {
    static BOOL mgr, ctl;
    if (!mgr && ClearAllTwoObjects(@"SBHIconManager", @"launchFromIconView:withActions:"))
        mgr = ClearAllHook(@"SBHIconManager", @"launchFromIconView:withActions:", (IMP)hook_mgr_launch, (IMP *)&orig_mgr_launch);
    if (!ctl && ClearAllTwoObjects(@"SBIconController", @"_launchFromIconView:withActions:"))
        ctl = ClearAllHook(@"SBIconController", @"_launchFromIconView:withActions:", (IMP)hook_ctl_launch, (IMP *)&orig_ctl_launch);
    ClearAllLog(@"hooks: icon manager %d, icon controller %d", mgr, ctl);
    return mgr || ctl;
}

id ClearAllIconManager(void) {
    return ClearAllMsg(ClearAllShared(@"SBIconController"), @"iconManager");
}

static void ClearAllFindIn(UIView *view, Class iconViewClass, NSMutableArray *out) {
    if (iconViewClass && [view isKindOfClass:iconViewClass]) {
        if (ClearAllIsOurIconView(view)) [out addObject:view];
        return;
    }
    for (UIView *sub in view.subviews) ClearAllFindIn(sub, iconViewClass, out);
}

id ClearAllOurIcon(void) {
    id model = ClearAllMsg(ClearAllIconManager(), @"iconModel");
    for (NSString *sel in @[ @"expectedIconForDisplayIdentifier:", @"applicationIconForBundleIdentifier:", @"leafIconForIdentifier:" ]) {
        id icon = ClearAllMsgObj(model, sel, CLEARALL_APP_ID);
        if (icon) return icon;
    }
    return nil;
}

UIView *ClearAllFindIconView(void) {
    Class cls = NSClassFromString(@"SBIconView");
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in [(UIWindowScene *)scene windows]) ClearAllFindIn(w, cls, found);
    }
    // the one that is on screen, if there is one
    for (UIView *v in found) {
        BOOL shown = v.window != nil && !v.window.hidden;
        for (UIView *p = v; p && shown; p = p.superview) if (p.hidden || p.alpha < 0.01) shown = NO;
        if (shown) return v;
    }
    if (found.firstObject) return found.firstObject;
    // not in a window: ask the icon manager for one
    id view = ClearAllMsgObj(ClearAllIconManager(), @"firstIconViewForIcon:", ClearAllOurIcon());
    return [view isKindOfClass:UIView.class] ? view : nil;
}
