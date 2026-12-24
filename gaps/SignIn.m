// The app's side of a web sign-in that ends at an https address (iOS 17.4). EncoreApps16 has the class that describes the end, but
// refuses https; signin/EncoreSignIn16.m has the other half.
#import <AuthenticationServices/AuthenticationServices.h>
#import <objc/runtime.h>
#import "../common/WebCallback.h"

@interface NSObject (EncoreCallback)            // ASWebAuthenticationSessionCallback in EncoreApps16
- (NSString *)encoreScheme;
@end

__attribute__((visibility("hidden"))) NSString *encore_callback_scheme(id callback) NS_RETURNS_RETAINED {
    return [callback encoreScheme] ?: encoreCallbackScheme([callback valueForKey:@"host"], [callback valueForKey:@"path"]);
}

__attribute__((ns_returns_retained)) static id
sessionWithCallback(__attribute__((ns_consumed)) id session, SEL command, NSURL *url, id callback, void (^done)(NSURL *, NSError *)) {
    return [(ASWebAuthenticationSession *)session initWithURL:url callbackURLScheme:encore_callback_scheme(callback) completionHandler:done];
}

// EncoreApps16 adds its own afterwards, which does nothing if there is one.
__attribute__((constructor)) static void install(void) {
    class_addMethod(objc_getClass("ASWebAuthenticationSession"), sel_registerName("initWithURL:callback:completionHandler:"), (IMP)sessionWithCallback, "@@:@@@?");
}
