/*  tools/iocost.c — what the kernel charges a process for the ways a small log can be written.

    iOS counts "logical writes" per process (file pages dirtied) and reports SpringBoard at 1 GB
    in 24 hours. Shani's allowance (ShaniCore.m) assumes that count goes by whole memory pages
    and that a file written anew is charged in full every time. This program measures it on the
    machine it runs on (a macOS runner: the same kernel family, 16 KB pages on Apple silicon as
    on an iPhone, 4 KB on Intel) by reading its own count around each way of writing.

    build: clang -O1 -o iocost tools/iocost.c        use: iocost [folder for the test files]
    Takes about six minutes: some rows wait between writes to see when a page counts again.     */

#include <fcntl.h>
#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <unistd.h>

static char gDir[900];
static char gLine[300];
static char *gBig;
static const size_t kBig = 150 * 1024;

static void counts(unsigned long long *logical, unsigned long long *disk) {
    struct rusage_info_v4 ri;
    memset(&ri, 0, sizeof(ri));
    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&ri);
    *logical = ri.ri_logical_writes;
    *disk = ri.ri_diskio_byteswritten;
}

static void path_for(char *out, size_t size, const char *name) {
    snprintf(out, size, "%s/%s", gDir, name);
}

static void write_all(int fd, const char *bytes, size_t length) {
    while (length > 0) {
        ssize_t n = write(fd, bytes, length);
        if (n <= 0) { perror("write"); exit(1); }
        bytes += n;
        length -= (size_t)n;
    }
}

// A file of 150 KB that is safely on disk, so that what follows is charged to what follows.
static void make_big(const char *path) {
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) { perror(path); exit(1); }
    write_all(fd, gBig, kBig);
    fsync(fd);
    close(fd);
}

static void append(const char *path, const char *bytes, size_t length, int sync) {
    int fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0644);
    if (fd < 0) { perror(path); exit(1); }
    write_all(fd, bytes, length);
    if (sync) fsync(fd);
    close(fd);
}

static void anew(const char *path, int sync) {             // what -[NSArray writeToFile:atomically:YES] does
    char tmp[1000];
    snprintf(tmp, sizeof(tmp), "%s.tmp", path);
    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) { perror(tmp); exit(1); }
    write_all(fd, gBig, kBig);
    if (sync) fsync(fd);
    close(fd);
    rename(tmp, path);
}

static unsigned long long gL0, gD0;

static void begin(void) {
    sleep(2);                                              // let the last row's pages settle
    counts(&gL0, &gD0);
}

static void end(const char *what, int times, unsigned long long payload) {
    unsigned long long l, d;
    sleep(1);
    counts(&l, &d);
    printf("%-58s %4d x %7llu B = %9llu B   charged %9llu B (%7.0f B each)   to disk %9llu B\n", what, times, payload,
           payload * (unsigned long long)times, l - gL0, (double)(l - gL0) / times, d - gD0);
    fflush(stdout);
}

int main(int argc, char **argv) {
    snprintf(gDir, sizeof(gDir), "%s/iocost.%d", argc > 1 ? argv[1] : "/tmp", (int)getpid());
    if (mkdir(gDir, 0755) != 0) { perror(gDir); return 1; }
    memset(gLine, 'x', sizeof(gLine));
    gLine[sizeof(gLine) - 1] = '\n';
    gBig = malloc(kBig);
    memset(gBig, 'y', kBig);
    char p[1000];
    printf("memory page: %d bytes; test files in %s\n", getpagesize(), gDir);

    path_for(p, sizeof(p), "a"); make_big(p);
    begin(); append(p, gLine, sizeof(gLine), 0);
    end("one line added to a 150 KB file", 1, sizeof(gLine));

    path_for(p, sizeof(p), "b"); make_big(p);
    begin(); for (int i = 0; i < 100; i++) append(p, gLine, sizeof(gLine), 0);
    end("100 lines added one by one, back to back", 100, sizeof(gLine));

    path_for(p, sizeof(p), "c"); make_big(p);
    char *many = malloc(100 * sizeof(gLine));
    for (int i = 0; i < 100; i++) memcpy(many + i * sizeof(gLine), gLine, sizeof(gLine));
    begin(); append(p, many, 100 * sizeof(gLine), 0);
    end("100 lines added in one write", 1, 100 * sizeof(gLine));

    path_for(p, sizeof(p), "d"); make_big(p);
    begin(); for (int i = 0; i < 10; i++) { append(p, gLine, sizeof(gLine), 0); sleep(1); }
    end("10 lines, one a second", 10, sizeof(gLine));

    path_for(p, sizeof(p), "e"); make_big(p);
    begin(); for (int i = 0; i < 6; i++) { append(p, gLine, sizeof(gLine), 0); sleep(6); }
    end("6 lines, one every 6 seconds", 6, sizeof(gLine));

    path_for(p, sizeof(p), "f"); make_big(p);
    begin(); for (int i = 0; i < 3; i++) { append(p, gLine, sizeof(gLine), 0); sleep(35); }
    end("3 lines, one every 35 seconds", 3, sizeof(gLine));

    path_for(p, sizeof(p), "g"); make_big(p);
    begin(); for (int i = 0; i < 10; i++) append(p, gLine, sizeof(gLine), 1);
    end("10 lines, each followed by fsync", 10, sizeof(gLine));

    // the same lines on a descriptor that stays open, as a logger that keeps its file open writes them
    path_for(p, sizeof(p), "l"); make_big(p);
    int keep = open(p, O_WRONLY | O_APPEND);
    if (keep < 0) { perror(p); return 1; }
    begin(); for (int i = 0; i < 100; i++) write_all(keep, gLine, sizeof(gLine));
    end("100 lines one by one, descriptor kept open", 100, sizeof(gLine));
    begin(); for (int i = 0; i < 10; i++) { write_all(keep, gLine, sizeof(gLine)); sleep(1); }
    end("10 lines, one a second, descriptor kept open", 10, sizeof(gLine));
    begin(); for (int i = 0; i < 6; i++) { write_all(keep, gLine, sizeof(gLine)); sleep(6); }
    end("6 lines, one every 6 seconds, descriptor kept open", 6, sizeof(gLine));
    begin(); for (int i = 0; i < 3; i++) { write_all(keep, gLine, sizeof(gLine)); sleep(35); }
    end("3 lines, one every 35 seconds, descriptor kept open", 3, sizeof(gLine));
    close(keep);

    path_for(p, sizeof(p), "h"); make_big(p);
    begin(); for (int i = 0; i < 10; i++) anew(p, 1);
    end("150 KB file written anew 10 times (temp, fsync, rename)", 10, kBig);

    path_for(p, sizeof(p), "i"); make_big(p);
    begin(); for (int i = 0; i < 10; i++) anew(p, 0);
    end("150 KB file written anew 10 times (temp, rename, no fsync)", 10, kBig);

    path_for(p, sizeof(p), "j"); make_big(p);
    begin();
    for (int i = 0; i < 10; i++) {
        int fd = open(p, O_WRONLY);
        if (fd < 0) { perror(p); return 1; }
        pwrite(fd, "0123456789abcdef", 16, 0);
        close(fd);
        sleep(1);
    }
    end("16 bytes changed in place 10 times, one a second", 10, 16);

    path_for(p, sizeof(p), "k");
    begin();
    for (int i = 0; i < 10; i++) {
        int fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd < 0) { perror(p); return 1; }
        write_all(fd, "3\n", 2);
        close(fd);
    }
    end("a 2-byte file written anew in place 10 times", 10, 2);

    char cmd[1100];
    snprintf(cmd, sizeof(cmd), "rm -rf '%s'", gDir);
    return system(cmd) == 0 ? 0 : 1;
}
