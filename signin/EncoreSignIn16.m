// Lets a web sign-in end at an https address, which iOS can since 17.4. This runs in SafariViewService, Apple's process that shows the
// sign-in page. iOS 16's only watches for a scheme of the app's own; gaps/SignIn.m passes the address on as one (common/WebCallback.h).
// As on iOS 17.4, the app has to be associated with the address's host, so that no app can catch the sign-in of another.
#import <WebKit/WebKit.h>
#import <mach/message.h>
#import <objc/runtime.h>
#import "../common/WebCallback.h"

typedef CFTypeRef SecTaskRef;
extern SecTaskRef SecTaskCreateWithAuditToken(CFAllocatorRef allocator, audit_token_t token) CF_RETURNS_RETAINED;
extern CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef task, CFStringRef name, CFErrorRef *error) CF_RETURNS_RETAINED;

@protocol App                   // the app that shows the page
- (void)willOpenURLInHostApplication:(NSURL *)url;
@end
@protocol Page <NSObject>       // SFBrowserServiceViewController
- (NSString *)hostApplicationCallbackURLScheme;
- (id<App>)_remoteViewControllerProxy;
- (audit_token_t)_hostAuditToken;
@end

static BOOL associated(id<Page> page, NSString *host) {
    id task = CFBridgingRelease(SecTaskCreateWithAuditToken(NULL, [page _hostAuditToken]));
    id domains = task ? CFBridgingRelease(SecTaskCopyValueForEntitlement((__bridge CFTypeRef)task, CFSTR("com.apple.developer.associated-domains"), NULL)) : nil;
    if (![domains isKindOfClass:NSArray.class]) return NO;
    for (NSString *entry in domains) {
        if (![entry isKindOfClass:NSString.class] || ![entry hasPrefix:@"webcredentials:"]) continue;
        NSString *domain = [[entry substringFromIndex:15] componentsSeparatedByString:@"?"].firstObject.lowercaseString;     // "?mode=developer"
        if ([domain isEqualToString:host] || ([domain hasPrefix:@"*."] && [host hasSuffix:[domain substringFromIndex:1]])) return YES;
    }
    return NO;
}

typedef void (^Decision)(WKNavigationActionPolicy);
static void (*original)(id, SEL, id, WKNavigationAction *, id, Decision);

static void decide(id<Page> page, SEL command, id web, WKNavigationAction *action, id result, Decision decision) {
    NSURL *url = action.request.URL;
    NSString *address = encoreCallbackAddress(page.hostApplicationCallbackURLScheme), *host = url.host.lowercaseString;
    if (address && host && (!action.targetFrame || action.targetFrame.mainFrame) && [url.scheme.lowercaseString isEqualToString:@"https"]
        && [encoreAddress(host, url.path) isEqualToString:address] && associated(page, host)) {
        decision(WKNavigationActionPolicyCancel);
        [[page _remoteViewControllerProxy] willOpenURLInHostApplication:url];
        return;
    }
    original(page, command, web, action, result, decision);
}

__attribute__((constructor)) static void install(void) {
    Class page = objc_getClass("SFBrowserServiceViewController");
    SEL command = sel_registerName("_internalWebViewController:decidePolicyForNavigationAction:withResult:decisionHandler:");
    Method method = class_getInstanceMethod(page, command);
    for (NSString *name in @[@"hostApplicationCallbackURLScheme", @"_remoteViewControllerProxy", @"_hostAuditToken"])
        if (!class_getInstanceMethod(page, NSSelectorFromString(name))) return;
    if (!method) return;
    original = (void *)method_getImplementation(method);
    class_replaceMethod(page, command, (IMP)decide, method_getTypeEncoding(method));     // the class inherits it
}
