// How the app's side of a web sign-in (gaps/SignIn.m) tells Safari's side (signin/EncoreSignIn16.m) which https address ends it. All that
// iOS 16 passes on is a scheme, which has letters, digits, "-" and "." only, so the address is written in hexadecimal.
#pragma once
#import <Foundation/Foundation.h>

static NSString *const EncoreCallbackPrefix = @"encore-https.";

static inline NSString *encoreAddress(NSString *host, NSString *path) {
    if (![path hasPrefix:@"/"]) path = [@"/" stringByAppendingString:path ?: @""];
    if (path.length > 1 && [path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];       // -[NSURL path] leaves it out too
    return [host.lowercaseString stringByAppendingString:path];
}

static inline NSString *encoreCallbackScheme(NSString *host, NSString *path) {
    NSData *address = [encoreAddress(host, path) dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableString *scheme = [EncoreCallbackPrefix mutableCopy];
    for (NSUInteger i = 0; i < address.length; i++) [scheme appendFormat:@"%02x", ((const uint8_t *)address.bytes)[i]];
    return scheme;
}

/// The address in such a scheme, or nil if it is any other scheme.
static inline NSString *encoreCallbackAddress(NSString *scheme) {
    if (![scheme hasPrefix:EncoreCallbackPrefix]) return nil;
    const char *digits = [scheme substringFromIndex:EncoreCallbackPrefix.length].UTF8String;
    NSMutableData *address = [NSMutableData data];
    for (unsigned byte; sscanf(digits, "%2x", &byte) == 1; digits += 2) {
        [address appendBytes:&(uint8_t){ (uint8_t)byte } length:1];
        if (!digits[1]) return nil;
    }
    return *digits ? nil : [[NSString alloc] initWithData:address encoding:NSUTF8StringEncoding];
}
