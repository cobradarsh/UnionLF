// iOS 18's functions for JavaScript's whole numbers of any size (BigInt), which iOS 16's JavaScript has too.
#include <JavaScriptCore/JavaScriptCore.h>
#include <inttypes.h>
#include <math.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

JSValueRef JSBigIntCreateWithString(JSContextRef context, JSStringRef text, JSValueRef *error) {
    JSStringRef name = JSStringCreateWithUTF8CString("BigInt");
    JSValueRef make = JSObjectGetProperty(context, JSContextGetGlobalObject(context), name, error), value = JSValueMakeString(context, text);
    JSStringRelease(name);
    return make && JSValueIsObject(context, make) ? JSObjectCallAsFunction(context, (JSObjectRef)make, NULL, 1, &value, error) : NULL;
}

JSValueRef JSBigIntCreateWithInt64(JSContextRef context, int64_t value, JSValueRef *error) {
    char digits[24];
    snprintf(digits, sizeof digits, "%" PRId64, value);
    JSStringRef text = JSStringCreateWithUTF8CString(digits);
    JSValueRef made = JSBigIntCreateWithString(context, text, error);
    JSStringRelease(text);
    return made;
}

/// The digits of a BigInt, to be freed; NULL if `value` is something else. iOS 16's functions do not say what a BigInt is, but it is
/// none of the kinds that they know.
static char *digits(JSContextRef context, JSValueRef value) {
    if (JSValueIsNumber(context, value) || JSValueIsString(context, value) || JSValueIsBoolean(context, value) || JSValueIsNull(context, value) ||
        JSValueIsUndefined(context, value) || JSValueIsSymbol(context, value) || JSValueIsObject(context, value)) return NULL;
    JSStringRef text = JSValueToStringCopy(context, value, NULL);
    if (!text) return NULL;
    size_t size = JSStringGetMaximumUTF8CStringSize(text);
    char *copy = malloc(size);
    JSStringGetUTF8CString(text, copy, size);
    JSStringRelease(text);
    return copy;
}

int64_t JSValueToInt64(JSContextRef context, JSValueRef value, JSValueRef *error) {
    char *text = digits(context, value);
    if (text) {     // the lowest 64 bits
        uint64_t sum = 0;
        for (const char *next = text; *next; next++) if (*next != '-') sum = sum * 10 + (uint64_t)(*next - '0');
        if (*text == '-') sum = -sum;
        free(text);
        return (int64_t)sum;
    }
    double number = trunc(JSValueToNumber(context, value, error));
    if (!isfinite(number)) return 0;
    if (fabs(number) < 0x1p63) return (int64_t)number;
    double low = fmod(number, 0x1p64);
    return (int64_t)(low < 0 ? -(uint64_t)-low : (uint64_t)low);
}

/// 0: they cannot be compared, 1: equal, 2: `left` is greater, 3: `left` is less (JSRelationCondition)
uint32_t JSValueCompareInt64(JSContextRef context, JSValueRef left, int64_t right, JSValueRef *error) {
    char *text = digits(context, left);
    if (text) {
        bool negative = *text == '-';
        __int128 sum = 0;
        for (const char *next = text + negative; *next && sum < (__int128)1 << 64; next++) sum = sum * 10 + (*next - '0');
        if (negative) sum = -sum;
        free(text);
        return sum == right ? 1 : sum > right ? 2 : 3;
    }
    double number = JSValueToNumber(context, left, error);
    if (isnan(number)) return 0;
    if (number >= 0x1p63) return 2;
    if (number < -0x1p63) return 3;
    int64_t whole = (int64_t)number;
    if (whole != right) return whole > right ? 2 : 3;
    return number == trunc(number) ? 1 : number > 0 ? 2 : 3;
}
