/*  DwarpalGate.h — may this call ring? The decisions, without anything from SpringBoard: tests/test_dwarpal.m.       */
#import "../kit/Kit.h"

NS_ASSUME_NONNULL_BEGIN

@interface DwarpalCall : NSObject
@property (nonatomic) BOOL cellular, known, emergency;
@property (nonatomic, copy, nullable) NSString *number;        // nil: withheld
@property (nonatomic) double when;
@end

@interface DwarpalGate : NSObject
@property (nonatomic) BOOL enabled, twice, hiddenRings;        // twice: a second call within three minutes rings
@property (nonatomic) double minutes;                          // how long a delivery or cab notification keeps it open
@property (nonatomic, readonly) double openUntil;
@property (nonatomic, readonly, copy) NSString *openFor;       // "Zomato"

- (void)openFor:(NSString *)what until:(double)until;          // never shortens it
- (void)close;
- (BOOL)notification:(NSString *)app text:(NSString *)text name:(NSString *)name when:(double)when;    // YES: it opened the gate (longer)
- (BOOL)mayRing:(DwarpalCall *)call why:(NSString *_Nonnull *_Nonnull)why;

// iOS knows the numbers in the contacts and the ones that were dialled on this phone. The callers the user talked to are
// remembered here: the last ten digits and when that was, 300 at most, for 90 days.
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *talked;
- (void)talkedTo:(nullable NSString *)number when:(double)when;
@end

// A number that is dialled for help: 112, the police, an ambulance… (India, and what iOS takes for one everywhere)
BOOL DwarpalIsHelp(NSString *_Nullable number);

// 0: nothing to do with a delivery or a cab, 1: opens it for a while, 2: today (a parcel is out for delivery)
int DwarpalKind(NSString *app, NSString *text);

NS_ASSUME_NONNULL_END
