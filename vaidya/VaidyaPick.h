/*  VaidyaPick.h — which tweak changed last, turning it off and on again.                                            */
#import "../kit/Kit.h"

NS_ASSUME_NONNULL_BEGIN

@interface VaidyaTweak : NSObject
@property (nonatomic, copy) NSString *name;                    // "Chakra" (the package's name, or the file's)
@property (nonatomic, copy) NSString *package;                 // "com.adarsh.chakra", "" for a loose file
@property (nonatomic) double changed;                          // when it was installed or put there
@property (nonatomic, copy) NSArray<NSString *> *libraries;    // the names of its libraries, without .dylib
@end

@interface VaidyaPick : NSObject
- (instancetype)initWithRoot:(NSString *)root;                 // the jailbreak's folder
- (NSArray<VaidyaTweak *> *)tweaks;                            // those that load into SpringBoard, the newest change first
- (BOOL)turnOff:(VaidyaTweak *)tweak;                          // its files get another ending; NO if nothing changed
- (void)tidy;                                                  // deletes what was put aside of a tweak that was removed or installed again since
- (BOOL)turnOn:(NSArray<NSString *> *)libraries;
- (NSArray<NSString *> *)turnedOff;                            // libraries that wait with the other ending
@end

NS_ASSUME_NONNULL_END
