/*  Mudra.h — finding a one-time code in a notification, giving it to iOS, and the history (Smriti).                */
#import "../kit/Kit.h"

NS_ASSUME_NONNULL_BEGIN

@interface MudraCode : NSObject
@property (nonatomic, copy) NSString *code;                    // as it is typed: digits (and capitals) only
@property (nonatomic, copy) NSString *shown;                   // as it was written: "482 913"
@property (nonatomic) NSRange range;                           // where it stands in the text that was searched
@property (nonatomic, copy, nullable) NSString *domain;        // "@example.com #123456" names the site it is for
@end

MudraCode *_Nullable MudraFindCode(NSString *text);            // MudraFind.m
NSString *MudraHide(NSString *text, MudraCode *_Nullable code);  // the text with this code as dots
NSString *MudraMask(NSString *text);                           // ... with its own code as dots

void MudraGiveToIOS(MudraCode *code, NSString *from);          // MudraIOS.m: the bar above the keyboard; returns at once

#pragma mark - Smriti: MudraStore.m

@interface SmritiEntry : NSObject
@property (nonatomic) long long row;
@property (nonatomic) double when, sent;                        // when it came, and its own date
@property (nonatomic, copy) NSString *app, *title, *subtitle, *body;
@property (nonatomic, copy, nullable) NSString *ident;         // iOS's name for it: one that is saved already is not saved again
@end

@interface SmritiStore : NSObject
// <data>/history.db. nil: it cannot be opened just now. A damaged file is put aside (history.db.broken) and a new one begun.
- (nullable instancetype)initForWriting:(BOOL)write;
@property (nonatomic, copy, nullable) NSSet<NSString *> *hidden;     // apps that search: and apps leave out
- (BOOL)add:(NSArray<SmritiEntry *> *)entries most:(NSInteger)most days:(NSInteger)days;     // one transaction, then the limits
- (NSArray<SmritiEntry *> *)search:(nullable NSString *)words app:(nullable NSString *)app before:(long long)row limit:(NSInteger)limit;
- (NSArray<NSArray *> *)apps;                                  // [bundle id, how many], the most first
- (NSInteger)count;
- (BOOL)removeRows:(NSArray<NSNumber *> *)rows;
- (BOOL)removeApp:(NSString *)app;
- (BOOL)removeAll;
- (void)close;
@end

NS_ASSUME_NONNULL_END
