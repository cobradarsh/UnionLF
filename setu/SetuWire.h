/*  SetuWire.h — how the phone and the PC talk. The same in setu/pc/SetuWire.cs and tests/setu_peer.py.

    Both have the same 32-byte key K (made on the phone, copied to the PC over the cable). The PC connects.

      PC -> phone    "SETU1\n", 16 random bytes P
      phone -> PC    "SETU1\n", 16 random bytes H, HMAC(K, "phone" P H)
      PC -> phone    HMAC(K, "pc" P H)

    Then each side sends messages, numbered from 0, with keys of its own: HMAC(K, "<pc|phone>-<enc|mac>" P H).

      length n (4 bytes), n bytes AES-256-CTR (counter block: number as 8 bytes, 8 zero bytes),
      HMAC(mac key, number (8 bytes), length (4 bytes), the encrypted bytes)

    All numbers are big-endian, HMAC is HMAC-SHA256. A message is one byte for its kind and its content.

    The PC says hello first, the phone answers with its own hello; what is copied is sent after that. The PC pings now
    and then (every 45 seconds over the cable, every five minutes on Wi-Fi, where each one can wake the phone), so both
    notice when the other one is gone. Both ping after everything that was copied: only the answer says that it got there.

    On Wi-Fi the PC finds the phone with a broadcast to the same port over UDP: "SETUQ", 16 random bytes N,
    HMAC(K, "find" N). Only the phone that has K answers: "SETUA", HMAC(K, "here" N).                              */
#import "../kit/Kit.h"

#define SETU_PORT 47815
#define SETU_MOST (40u << 20)                                  // the longest message

typedef NS_ENUM(uint8_t, SetuKind) {
    SetuHello = 1,                                             // JSON: name (of the PC); copied: so many seconds ago something was copied there
    SetuText = 2,                                              // clipboard, UTF-8
    SetuImage = 3,                                             // clipboard, PNG or JPEG
    SetuShot = 4,                                              // a screenshot: length of its name (2 bytes), name, the file
    SetuCode = 5,                                              // JSON: code, from
    SetuPing = 6, SetuPong = 7,                                // a pong has the content of the ping it answers
};

NS_ASSUME_NONNULL_BEGIN

NSData *SetuHmac(NSData *key, NSArray<NSData *> *parts);
BOOL SetuSame(NSData *a, NSData *b);                           // takes the same time whatever differs
NSData *SetuRandom(size_t n);

@interface SetuLine : NSObject                                 // one connection; the socket belongs to it
@property (nonatomic, readonly) int socket;
@property (nonatomic, readonly) BOOL cable;                    // it came through the cable, not over Wi-Fi
@property (nonatomic, readonly) dispatch_queue_t sender;       // what is sent through it stays in order
@property (nonatomic, copy) NSString *name;                    // of the PC
@property (nonatomic) BOOL greeted, ready;                     // it has the key; it said hello
- (instancetype)initWithSocket:(int)socket cable:(BOOL)cable;
- (BOOL)greetWithKey:(NSData *)key;                            // the phone's side of the greeting; NO: wrong key, or not a Setu
- (BOOL)send:(SetuKind)kind parts:(NSArray<NSData *> *)parts;  // from any thread
- (nullable NSMutableData *)receive:(SetuKind *)kind;          // blocks; nil: the line is dead
- (void)hangUp;
@end

NSData *_Nullable SetuAnswer(NSData *key, NSData *question);   // to a broadcast; nil: not for us

NS_ASSUME_NONNULL_END
