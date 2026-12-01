/*  tools/iometer.c — what the kernel has counted as written by one process (macOS; used on the
    simulator's SpringBoard, which is an ordinary process of the Mac it runs on).

    Prints two numbers: the bytes of file pages the process has dirtied since it started
    ("logical writes", the count iOS holds against its 1 GB a day limit for SpringBoard), and
    the bytes that went to the disk in its name.

    build: clang -O1 -o iometer tools/iometer.c        use: iometer <pid>                      */

#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: iometer <pid>\n"); return 2; }
    struct rusage_info_v4 ri;
    memset(&ri, 0, sizeof(ri));
    if (proc_pid_rusage(atoi(argv[1]), RUSAGE_INFO_V4, (rusage_info_t *)&ri) != 0) {
        perror("proc_pid_rusage");
        return 1;
    }
    printf("%llu %llu\n", (unsigned long long)ri.ri_logical_writes, (unsigned long long)ri.ri_diskio_byteswritten);
    return 0;
}
