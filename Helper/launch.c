#include "launch.h"
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <sys/time.h>
#include <signal.h>

// launchd owns the socket while the service is idle. One instance, one tunnel.
int accept_owner(unsigned int uid) {
    int *listeners = NULL;
    size_t count = 0;
    if (launch_activate_socket("Control", &listeners, &count) || count != 1) return -1;
    int listener = listeners[0];
    free(listeners);
    int peer = accept(listener, NULL, NULL);
    close(listener);
    if (peer == -1) return -1;
    uid_t actual; gid_t group;
    struct timeval timeout = {8,0};
    if (getpeereid(peer,&actual,&group) || actual != uid ||
        fcntl(peer,F_SETFD,FD_CLOEXEC) || fcntl(peer,F_SETFL,0) ||
        setsockopt(peer,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout))) {
        close(peer); return -1;
    }
    return peer;
}

// An EOF, an unexpected second message, a core exit or job shutdown ends the lease.
int watch_tunnel(int peer, int child, int short_test) {
    int queue = kqueue();
    if (queue == -1) return -1;
    struct kevent events[4], event;
    EV_SET(&events[0],peer,EVFILT_READ,EV_ADD | EV_ONESHOT,0,0,NULL);
    EV_SET(&events[1],child,EVFILT_PROC,EV_ADD | EV_ONESHOT,NOTE_EXIT,0,NULL);
    EV_SET(&events[2],SIGTERM,EVFILT_SIGNAL,EV_ADD | EV_ONESHOT,0,0,NULL);
    EV_SET(&events[3],1,EVFILT_TIMER,EV_ADD | EV_ONESHOT,NOTE_SECONDS,12,NULL);
    int n = kevent(queue, events, short_test ? 4 : 3, &event, 1, NULL);
    while (n < 0 && errno == EINTR) n = kevent(queue,NULL,0,&event,1,NULL);
    close(queue);
    return n;
}
