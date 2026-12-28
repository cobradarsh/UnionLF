/*  A made-up SpringBoard: ends early as long as Bad.dylib is in the tweak folder. A second made-up tweak in it watches over
    its own starts the way Chakra and others do: it counts them in $SAPTA_DIR/Guarded.boot, stands by from 3 on, and clears
    the count when SpringBoard lasts. What it did goes to guarded.txt, and to loaded.txt whether it had loaded Bad. In safe
    mode it loads nothing.
    fakeboard <tweak folder> <how> [seconds]      how: abort, kill, report (killed, and iOS wrote a report), late (it wrote it
                                                  eight seconds after), live, or thrice (aborts three times, then lives
                                                  on with Bad or without); it lives so long (2)                    */
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void put(const char *file, const char *how, const char *text) {
    FILE *f = fopen(file, how);
    if (!f) return;
    fputs(text, f);
    fclose(f);
}

static int number(const char *file) {
    char text[16] = "0";
    FILE *f = fopen(file, "r");
    if (f) { if (!fgets(text, sizeof text, f)) strcpy(text, "0"); fclose(f); }
    return atoi(text);
}

int main(int argc, char *argv[]) {
    char bad[1024], safe[1024], count[1024], said[1024], runs[1024], with[1024], more[16];
    const char *dir = getenv("SAPTA_DIR") ?: ".";
    snprintf(bad, sizeof bad, "%s/Bad.dylib", argc > 1 ? argv[1] : ".");
    snprintf(count, sizeof count, "%s/Guarded.boot", dir);
    snprintf(said, sizeof said, "%s/guarded.txt", dir);
    snprintf(safe, sizeof safe, "%s/root/var/mobile/.eksafemode", dir);
    snprintf(runs, sizeof runs, "%s/runs.txt", dir);
    snprintf(with, sizeof with, "%s/loaded.txt", dir);
    const char *how = argc > 2 ? argv[2] : "live";
    int loaded = access(bad, F_OK) == 0 && access(safe, F_OK) != 0;     // like the loader: looked at once, at the start
    put(with, "a", loaded ? "with Bad\n" : "without Bad\n");
    int starts = number(count), run = number(runs) + 1;
    snprintf(more, sizeof more, "%d\n", run);
    put(runs, "w", more);
    if (starts < 3) {
        snprintf(more, sizeof more, "%d\n", starts + 1);
        put(count, "w", more);
    }
    put(said, "a", starts < 3 ? "runs\n" : "stands by\n");
    sleep(argc > 3 ? (unsigned)atoi(argv[3]) : 2);
    if (loaded && (!strcmp(how, "abort") || (!strcmp(how, "thrice") && run <= 3))) { signal(SIGABRT, SIG_DFL); abort(); }
    char report[1024], text[128], later[1400];
    int me = getpid(), late = !strcmp(how, "late");
    snprintf(report, sizeof report, "%s/root/reports/SpringBoard-%d.ips", dir, me);
    snprintf(text, sizeof text, "{\"app_name\":\"SpringBoard\"}\n{\n  \"pid\" : %d,\n  \"parentPid\" : 1\n}\n", me);
    if (loaded && !strcmp(how, "report")) put(report, "w", text);
    if (loaded && late && fork() == 0) {                       // under another name, or it would be taken for SpringBoard
        snprintf(later, sizeof later, "sleep 8; printf '%s' > '%s'", text, report);
        execl("/bin/sh", "sh", "-c", later, (char *)NULL);
        _exit(1);
    }
    if (loaded && (late || !strcmp(how, "kill") || !strcmp(how, "report"))) kill(me, SIGKILL);
    if (starts < 3) unlink(count);
    for (;;) pause();
}
