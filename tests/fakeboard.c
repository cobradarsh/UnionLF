/*  A made-up SpringBoard: crashes two seconds after its start as long as Bad.dylib is in the tweak folder.
    fakeboard <tweak folder> <how>      how: abort, kill, live                                                       */
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char *argv[]) {
    char bad[1024];
    snprintf(bad, sizeof bad, "%s/Bad.dylib", argc > 1 ? argv[1] : ".");
    const char *how = argc > 2 ? argv[2] : "live";
    int loaded = access(bad, F_OK) == 0;                   // like the loader: looked at once, at the start
    sleep(2);
    if (loaded && !strcmp(how, "abort")) { signal(SIGABRT, SIG_DFL); abort(); }
    if (loaded && !strcmp(how, "kill")) kill(getpid(), SIGKILL);
    for (;;) pause();
}
