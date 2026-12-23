// A session lives exactly as long as its owner and lease. No polling or daemon.
#include <sys/event.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <sys/types.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int observe(int q, uintptr_t ident, int16_t filter, uint32_t flags) {
    struct kevent e;
    EV_SET(&e, ident, filter, EV_ADD | EV_ONESHOT, flags, 0, NULL);
    return kevent(q, &e, 1, NULL, 0, NULL);
}

int main(int argc, char **argv) {
    // argv: parent pid, lease, core, config (working dir contains local rules).
    if (argc != 5 && !(argc == 6 && !strcmp(argv[5], "--short-test"))) return 2;
    pid_t owner = (pid_t)strtol(argv[1], NULL, 10);
    int file = open(argv[2], O_EVTONLY | O_NOFOLLOW | O_CLOEXEC);
    int queue = kqueue();
    struct stat st;
    if (owner <= 1 || queue < 0 || file < 0 ||
        observe(queue, owner, EVFILT_PROC, NOTE_EXIT) ||
        observe(queue, file, EVFILT_VNODE, NOTE_DELETE | NOTE_RENAME | NOTE_REVOKE) ||
        fstat(file, &st) || !S_ISREG(st.st_mode) || !st.st_nlink) return 3;
    if (argc == 6) {
        // Never let an interactive diagnostic turn into a persistent tunnel.
        struct kevent timer;
        EV_SET(&timer, 1, EVFILT_TIMER, EV_ADD | EV_ONESHOT, NOTE_SECONDS, 12, NULL);
        if (kevent(queue, &timer, 1, NULL, 0, NULL)) return 4;
    }
    const int sigs[] = {SIGTERM, SIGINT, SIGHUP};
    for (int i=0; i<3; i++) {
        signal(sigs[i], SIG_IGN);
        if (observe(queue, sigs[i], EVFILT_SIGNAL, 0)) return 4;
    }
    pid_t child = fork();
    if (child < 0) return 5;
    if (!child) {
        for (int i=0; i<3; i++) signal(sigs[i], SIG_DFL);
        close(queue);
        close(file);
        char *env[] = {"PATH=/usr/bin:/bin:/usr/sbin:/sbin", "HOME=/var/empty", NULL};
        char *args[] = {argv[3], "run", "-c", argv[4], NULL};
        execve(argv[3], args, env);
        _exit(127);
    }
    struct kevent event;
    int n = -1, status = 0;
    if (!observe(queue, child, EVFILT_PROC, NOTE_EXIT)) {
        do { n = kevent(queue, NULL, 0, &event, 1, NULL); } while (n < 0 && errno == EINTR);
    }
    int ended = n < 1 || (event.filter == EVFILT_PROC && event.ident == (uintptr_t)child);
    if (waitpid(child, &status, WNOHANG) == 0) {
        kill(child, SIGTERM);
        // Bound shutdown even if other events race with the child's exit.
        struct timespec limit = {4,0};
        while ((n = kevent(queue, NULL, 0, &event, 1, &limit)) > 0)
            if (event.filter == EVFILT_PROC && event.ident == (uintptr_t)child) break;
        if (n <= 0) kill(child, SIGKILL);
        while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
    }
    return ended ? 6 : 0;
}
