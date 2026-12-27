/*  LoopTest.m — a made-up broken tweak for the test of Vaidya on the phone. It is in no package.

    Loaded into SpringBoard it ends SpringBoard five seconds later, the way iOS ends one that uses too much memory, but
    only as often as the number in /var/mobile/Library/Logs/looptest_left says; the test puts a 4 there. At 0, or without
    that file, it does nothing at all.                                                                                 */

#import <Foundation/Foundation.h>
#import <fcntl.h>
#import <signal.h>
#import <unistd.h>

__attribute__((constructor)) static void LoopTestInit(void) {
    const char *file = "/var/mobile/Library/Logs/looptest_left";
    char digit = 0;
    int fd = open(file, O_RDONLY);
    if (fd < 0) return;
    ssize_t n = read(fd, &digit, 1);
    close(fd);
    if (n != 1 || digit < '1' || digit > '4') return;
    digit--;
    fd = open(file, O_WRONLY | O_TRUNC);                       // counted down first: if that is not possible, nothing happens
    if (fd < 0) return;
    n = write(fd, &digit, 1);
    close(fd);
    if (n != 1) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ kill(getpid(), SIGKILL); });
}
