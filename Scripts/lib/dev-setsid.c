// dev-setsid.c — start a program as the leader of a new session/process group.
//
// The development launcher runs each long-lived job (Vite, the Swift watcher,
// Astrid) as its own process group so a single signal reaches the job and
// everything it forked — Vite's esbuild service, the app's helper processes —
// and shutdown never leaves orphans behind. bash's `&` does not reliably
// create a new process group in a non-interactive script, and macOS ships no
// setsid(1); this 60-line trampoline calls setsid(2) and execs the program,
// so the job's process-group id is the child's pid.
//
// Build: cc -O2 -o build/dev/setsid Scripts/lib/dev-setsid.c
// Usage: setsid --id <id-file> <program> [args...]
//
// The id file receives the pid (the new process group id) written by the
// parent after setsid(2) has succeeded, before the program is exec'd. The
// launcher uses the id to signal the group and to guarantee that stopping the
// launcher also stops the job if the launcher itself is killed hard.
//
// Exit status: the program's, or 126/127 when it cannot be executed.

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc < 4 || strcmp(argv[1], "--id") != 0) {
        fprintf(stderr, "usage: setsid --id <file> <program> [args...]\n");
        return 2;
    }

    const char *idPath = argv[2];
    char **program = &argv[3];

    if (setsid() < 0) {
        fprintf(stderr, "setsid: %s\n", strerror(errno));
        return 1;
    }

    // Record the new process group id (our pid) before exec'ing the program.
    int fd = open(idPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd >= 0) {
        char buffer[32];
        int length = snprintf(buffer, sizeof buffer, "%ld\n", (long)getpid());
        if (length > 0) {
            ssize_t written = write(fd, buffer, (size_t)length);
            (void)written;
        }
        close(fd);
    }

    execvp(program[0], program);
    fprintf(stderr, "setsid: %s: %s\n", program[0], strerror(errno));
    return errno == ENOENT ? 127 : 126;
}
