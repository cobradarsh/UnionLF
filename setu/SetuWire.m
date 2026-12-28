/*  SetuWire.m — see SetuWire.h.                                                                                     */
#import "SetuWire.h"
#import <CommonCrypto/CommonCrypto.h>
#import <Security/Security.h>
#import <errno.h>
#import <libkern/OSByteOrder.h>
#import <sys/socket.h>
#import <sys/time.h>
#import <unistd.h>

static NSData *Word(const char *s) { return [NSData dataWithBytes:s length:strlen(s)]; }

NSData *SetuHmac(NSData *key, NSArray<NSData *> *parts) {
    CCHmacContext c;
    CCHmacInit(&c, kCCHmacAlgSHA256, key.bytes, key.length);
    for (NSData *d in parts) CCHmacUpdate(&c, d.bytes, d.length);
    NSMutableData *out = [NSMutableData dataWithLength:CC_SHA256_DIGEST_LENGTH];
    CCHmacFinal(&c, out.mutableBytes);
    return out;
}

BOOL SetuSame(NSData *a, NSData *b) {
    if (a.length != b.length) return NO;
    const uint8_t *x = a.bytes, *y = b.bytes;
    uint8_t d = 0;
    for (NSUInteger i = 0; i < a.length; i++) d |= x[i] ^ y[i];
    return d == 0;
}

NSData *SetuRandom(size_t n) {
    NSMutableData *d = [NSMutableData dataWithLength:n];
    if (SecRandomCopyBytes(kSecRandomDefault, n, d.mutableBytes) != errSecSuccess) arc4random_buf(d.mutableBytes, n);
    return d;
}

// CTR: the same both ways. In place, because a picture can be 30 MB and iOS counts every copy.
static BOOL SetuCrypt(NSData *key, uint64_t number, void *bytes, size_t n) {
    uint8_t iv[16] = { 0 };
    OSWriteBigInt64(iv, 0, number);
    CCCryptorRef c = NULL;
    if (CCCryptorCreateWithMode(kCCEncrypt, kCCModeCTR, kCCAlgorithmAES, ccNoPadding, iv, key.bytes, key.length, NULL, 0, 0, kCCModeOptionCTR_BE, &c) != kCCSuccess) return NO;
    size_t done = 0;
    CCCryptorStatus rc = CCCryptorUpdate(c, bytes, n, bytes, n, &done);
    CCCryptorRelease(c);
    return rc == kCCSuccess && done == n;
}

NSData *SetuAnswer(NSData *key, NSData *q) {
    if (q.length != 5 + 16 + 32 || memcmp(q.bytes, "SETUQ", 5) != 0) return nil;
    NSData *n = [q subdataWithRange:NSMakeRange(5, 16)];
    if (!SetuSame([q subdataWithRange:NSMakeRange(21, 32)], SetuHmac(key, @[ Word("find"), n ]))) return nil;
    NSMutableData *a = [Word("SETUA") mutableCopy];
    [a appendData:SetuHmac(key, @[ Word("here"), n ])];
    return a;
}

@implementation SetuLine {
    NSData *_encIn, *_macIn, *_encOut, *_macOut;
    uint64_t _in, _out;
    NSLock *_sending;
    BOOL _dead;
}

- (instancetype)initWithSocket:(int)s cable:(BOOL)cable {
    if (!(self = [super init])) return nil;
    _socket = s;
    _cable = cable;
    _name = @"PC";
    _sender = dispatch_queue_create("com.adarsh.setu.line", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    _sending = [NSLock new];
    int on = 1;
    setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
    return self;
}

- (void)dealloc { close(_socket); }

- (void)hangUp {
    _dead = YES;
    shutdown(_socket, SHUT_RDWR);                              // wakes a receive that waits; closed when nobody uses it any more
}

- (void)patience:(int)seconds {
    struct timeval in = { seconds, 0 }, out = { MIN(seconds, 60), 0 };
    setsockopt(_socket, SOL_SOCKET, SO_RCVTIMEO, &in, sizeof in);
    setsockopt(_socket, SOL_SOCKET, SO_SNDTIMEO, &out, sizeof out);
}

- (NSMutableData *)take:(size_t)n {
    NSMutableData *d = [NSMutableData dataWithLength:n];
    uint8_t *p = d.mutableBytes;
    for (size_t got = 0; got < n;) {
        ssize_t r = recv(_socket, p + got, n - got, 0);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) return nil;
        got += (size_t)r;
    }
    return d;
}

- (BOOL)give:(NSData *)d {
    const uint8_t *p = d.bytes;
    for (size_t left = d.length; left > 0;) {
        ssize_t r = send(_socket, p, left, 0);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) { _dead = YES; return NO; }
        p += r;
        left -= (size_t)r;
    }
    return YES;
}

- (BOOL)greetWithKey:(NSData *)key {
    [self patience:6];
    NSData *first = [self take:6 + 16];
    if (!first || memcmp(first.bytes, "SETU1\n", 6) != 0) return NO;
    NSData *p = [first subdataWithRange:NSMakeRange(6, 16)], *h = SetuRandom(16);
    NSMutableData *mine = [Word("SETU1\n") mutableCopy];
    [mine appendData:h];
    [mine appendData:SetuHmac(key, @[ Word("phone"), p, h ])];
    if (![self give:mine]) return NO;
    NSData *proof = [self take:32];
    if (!proof || !SetuSame(proof, SetuHmac(key, @[ Word("pc"), p, h ]))) return NO;
    _encIn = SetuHmac(key, @[ Word("pc-enc"), p, h ]);
    _macIn = SetuHmac(key, @[ Word("pc-mac"), p, h ]);
    _encOut = SetuHmac(key, @[ Word("phone-enc"), p, h ]);
    _macOut = SetuHmac(key, @[ Word("phone-mac"), p, h ]);
    [self patience:_cable ? 150 : 750];                        // the PC pings every 45 seconds, on Wi-Fi every five minutes
    return YES;
}

static NSData *SetuHead(uint64_t number, uint32_t n) {
    uint8_t b[12];
    OSWriteBigInt64(b, 0, number);
    OSWriteBigInt32(b, 8, n);
    return [NSData dataWithBytes:b length:12];
}

- (BOOL)send:(SetuKind)kind parts:(NSArray<NSData *> *)parts {
    size_t n = 1;
    for (NSData *d in parts) n += d.length;
    if (!_encOut || _dead || n > SETU_MOST) return NO;
    NSMutableData *all = [NSMutableData dataWithCapacity:4 + n + 32];          // the length, the message, its signature
    [all increaseLengthBy:4];
    [all appendBytes:&kind length:1];
    for (NSData *d in parts) [all appendData:d];
    [_sending lock];
    BOOL ok = NO;
    if (SetuCrypt(_encOut, _out, (uint8_t *)all.mutableBytes + 4, n)) {
        NSData *head = SetuHead(_out++, (uint32_t)n);
        [all replaceBytesInRange:NSMakeRange(0, 4) withBytes:(const uint8_t *)head.bytes + 8];
        [all appendData:SetuHmac(_macOut, @[ head, [NSData dataWithBytesNoCopy:(uint8_t *)all.mutableBytes + 4 length:n freeWhenDone:NO] ])];
        ok = [self give:all];
    }
    [_sending unlock];
    if (!ok) [self hangUp];
    return ok;
}

- (NSMutableData *)receive:(SetuKind *)kind {
    if (!_encIn || _dead) return nil;
    NSData *len = [self take:4];
    if (!len) return nil;
    uint32_t n = OSReadBigInt32(len.bytes, 0);
    if (n < 1 || n > SETU_MOST) return nil;
    NSMutableData *body = [self take:n];
    NSData *tag = body ? [self take:32] : nil;
    if (!tag || !SetuSame(tag, SetuHmac(_macIn, @[ SetuHead(_in, n), body ]))) { if (tag) KitLog(@"a message was not from the PC: hanging up"); return nil; }
    if (!SetuCrypt(_encIn, _in++, body.mutableBytes, n)) return nil;
    *kind = *(const uint8_t *)body.bytes;
    [body replaceBytesInRange:NSMakeRange(0, 1) withBytes:NULL length:0];
    return body;
}
@end
