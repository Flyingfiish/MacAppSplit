// Deterministic sleep at the poll boundary. Only this test replaces the clock and poll.
#ifndef __APPLE__
#define _GNU_SOURCE
#endif
#include <assert.h>
#include <errno.h>
#include <poll.h>
#include <stdio.h>
#include <time.h>

static int awake_ms, waits, silent;

static int test_clock(clockid_t clock, struct timespec *t) {
#ifdef __APPLE__
    assert(clock == CLOCK_UPTIME_RAW);
#else
    assert(clock == CLOCK_MONOTONIC);
#endif
    t->tv_sec = awake_ms / 1000;
    t->tv_nsec = (awake_ms % 1000) * 1000000L;
    return 0;
}

static int test_poll(struct pollfd *set, nfds_t count, int timeout) {
    assert(count == 1 && set->events == POLLIN);
    switch (++waits) {
        case 1:
            assert(timeout == 20000);
            awake_ms += 3000;
            return 0; // A long sleep ended this kernel wait early.
        case 2:
            assert(timeout == 17000);
            awake_ms += 500;
            errno = EINTR;
            return -1;
        case 3:
            assert(timeout == 16500);
            if (silent) {
                awake_ms += timeout;
                return 0;
            }
            set->revents = POLLIN;
            return 1;
        default:
            assert(0);
            return -1;
    }
}

#define clock_gettime test_clock
#define poll test_poll
#include "../Sources/LocalChannel/Channel.c"

int main(void) {
    int pair[2];
    assert(socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0);
    assert(write(pair[0], "x", 1) == 1);
    char byte;
    assert(mas_read(pair[1], &byte, 1, 20000) == 0 && byte == 'x');
    assert(waits == 3 && awake_ms == 3500);
    waits = 0;
    silent = 1;
    assert(mas_read(pair[1], &byte, 1, 20000) == -1 && errno == ETIMEDOUT);
    assert(waits == 3 && awake_ms == 23500);
    close(pair[0]);
    close(pair[1]);
    puts("Sleep resumes IPC and 20 awake seconds still expire an idle grant");
    return 0;
}
