// How C++ and Objective-C throw and catch: newer compilers leave parts of it to the system that iOS 16 does not have.
#import <Foundation/Foundation.h>
#include <exception>
#include <stdexcept>
#include <string>

/// The number of the first thing that goes wrong, or 0.
extern "C" int exceptionsWork(void) {
    std::exception_ptr made = std::make_exception_ptr(std::runtime_error("made"));
    for (int i = 0; i < 2; i++) {
        try { std::rethrow_exception(made); } catch (const std::runtime_error &error) { if (error.what() != std::string("made")) return 1; } catch (...) { return 2; }
    }
    made = nullptr;
    int caught = 0;
    @try { [NSException raise:@"Example" format:@"%d", 7]; } @catch (NSException *error) { caught = [error.reason isEqualToString:@"7"]; }
    if (!caught) return 3;
    try { @try { throw 5; } @catch (NSException *error) { return 4; } } catch (int number) { return number == 5 ? 0 : 5; }
    return 6;
}
