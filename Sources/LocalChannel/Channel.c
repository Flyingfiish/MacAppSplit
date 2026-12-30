#ifndef __APPLE__
#define _GNU_SOURCE
#endif
#include "Channel.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stddef.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

static int discard(int fd) {
    int error = errno;
    close(fd);
    errno = error;
    return -1;
}

static int configure(int fd) {
    if (fd < 0) return -1;
    if (fcntl(fd, F_SETFD, FD_CLOEXEC) < 0) return discard(fd);
#ifdef __APPLE__
    int yes = 1;
    if (setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes)) < 0) return discard(fd);
#endif
    return fd;
}

static int endpoint(const char *path, int server) {
    struct sockaddr_un addr = {.sun_family = AF_UNIX};
    size_t n = strlen(path);
    if (!n || n >= sizeof(addr.sun_path)) { errno = ENAMETOOLONG; return -1; }
    memcpy(addr.sun_path, path, n + 1);
#ifdef __APPLE__
    addr.sun_len = sizeof(addr);
#endif
    int fd = configure(socket(AF_UNIX, SOCK_STREAM, 0));
    if (fd < 0) return -1;
    if (server) {
        if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) return discard(fd);
        if (listen(fd, 1) < 0) return discard(fd);
    } else {
        if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) return discard(fd);
    }
    return fd;
}

static int identify(int fd, uid_t uid, pid_t pid) {
    if (fd < 0) return -1;
#ifdef __APPLE__
    uid_t owner;
    gid_t group;
    pid_t peer = 0;
    socklen_t len = sizeof(peer);
    if (getpeereid(fd, &owner, &group) < 0) return discard(fd);
    if (pid > 0 && getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &peer, &len) < 0) return discard(fd);
#else
    struct ucred info;
    socklen_t len = sizeof(info);
    if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &info, &len) < 0) return discard(fd);
    uid_t owner = info.uid;
    pid_t peer = info.pid;
#endif
    if (uid != owner || (pid > 0 && pid != peer)) { errno = EPERM; return discard(fd); }
    return fd;
}

int mas_listen(const char *path) { return endpoint(path, 1); }
static const unsigned char greeting[] = {'M', 'A', 'S', 1};

int mas_connect(const char *path, uid_t uid, pid_t pid) {
    int fd = identify(endpoint(path, 0), uid, 0);
    if (fd < 0) return -1;
    // Darwin's LOCAL_PEERPID is the last process to operate on the peer socket. Before the
    // listener accepts and writes it need not identify the GUI. Wait for its fixed preamble,
    // then verify both UID and PID before accepting any commands or engine data.
    unsigned char received[sizeof(greeting)];
    if (mas_read(fd, received, sizeof(received), 15000)) return discard(fd);
    if (memcmp(received, greeting, sizeof(greeting))) { errno = EPROTO; return discard(fd); }
    return identify(fd, uid, pid);
}

static int64_t millis(void) {
    struct timespec t;
#ifdef __APPLE__
    // Both peers are suspended during sleep. Darwin's CLOCK_MONOTONIC includes
    // that time, CLOCK_UPTIME_RAW counts only time the machine is awake.
    clock_gettime(CLOCK_UPTIME_RAW, &t);
#else
    clock_gettime(CLOCK_MONOTONIC, &t);
#endif
    return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static int ready(int fd, short events, int64_t end) {
    struct pollfd s = {.fd = fd, .events = events};
    for (;;) {
        int64_t left = end - millis();
        if (left <= 0) { errno = ETIMEDOUT; return -1; }
        int n = poll(&s, 1, (int)left);
        // The kernel wait can end before the awake-time deadline on resume.
        // Recheck the same deadline, including after a partial frame or EINTR.
        if (n == 0 || (n < 0 && errno == EINTR)) continue;
        if (n < 0) return -1;
        if (!(s.revents & events)) { errno = ECONNRESET; return -1; }
        return 0;
    }
}

int mas_accept(int fd, uid_t uid, int ms) {
    if (ready(fd, POLLIN, millis() + ms) < 0) return -1;
    int peer = identify(configure(accept(fd, NULL, NULL)), uid, 0);
    if (peer < 0) return -1;
    if (mas_write(peer, greeting, sizeof(greeting), 2000)) return discard(peer);
    return peer;
}

int mas_read(int fd, void *target, size_t count, int ms) {
    unsigned char *p = target;
    int64_t end = millis() + ms;
    while (count) {
        if (ready(fd, POLLIN, end) < 0) return -1;
        ssize_t n = recv(fd, p, count, MSG_DONTWAIT);
        if (n < 0 && (errno == EINTR || errno == EAGAIN)) continue;
        if (n <= 0) return -1;
        p += n;
        count -= (size_t)n;
    }
    return 0;
}

int mas_write(int fd, const void *source, size_t count, int ms) {
    const unsigned char *p = source;
    int64_t end = millis() + ms;
    int flags = MSG_DONTWAIT;
#ifndef __APPLE__
    flags |= MSG_NOSIGNAL;
#endif
    while (count) {
        if (ready(fd, POLLOUT, end) < 0) return -1;
        ssize_t n = send(fd, p, count, flags);
        if (n < 0 && (errno == EINTR || errno == EAGAIN)) continue;
        if (n <= 0) return -1;
        p += n;
        count -= (size_t)n;
    }
    return 0;
}

void mas_close(int fd) { close(fd); }

// Only the one-session helper installs these handlers. Closing the channel for I/O wakes poll()
// and lets Swift unwind and stop the child normally. Caught signals reset on exec of the engine.
static volatile sig_atomic_t active_channel = -1;

static void interrupt_session(int signal_number) {
    (void)signal_number;
    int saved = errno;
    int fd = active_channel;
    if (fd >= 0) shutdown(fd, SHUT_RDWR);
    errno = saved;
}

int mas_watch_termination(int fd) {
    struct sigaction action = {0};
    action.sa_handler = interrupt_session;
    sigemptyset(&action.sa_mask);
    active_channel = fd;
    if (sigaction(SIGTERM, &action, NULL) < 0 ||
        sigaction(SIGINT, &action, NULL) < 0 ||
        sigaction(SIGHUP, &action, NULL) < 0) return -1;
    return 0;
}

#include <sys/file.h>
#include <sys/stat.h>

#ifdef __APPLE__
static const char *lock_path = "/private/var/run/io.github.flyingfiish.MacAppSplit.lock";
#endif

// Never put a privileged lock in a user-writable directory. Only an empty file survives a crash.
int mas_session_lock(void) {
#ifdef __APPLE__
    int fd = open(lock_path, O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_RDWR, 0600);
    if (fd < 0) return -1;
    if (flock(fd, LOCK_EX | LOCK_NB)) return discard(fd);
    struct stat s;
    if (fstat(fd, &s) || !S_ISREG(s.st_mode) || s.st_uid != 0 || s.st_nlink != 1)
        return discard(fd);
    return fd;
#else
    return -1;
#endif
}

void mas_release_session_lock(int fd) {
#ifdef __APPLE__
    struct stat held, path;
    if (fstat(fd, &held) == 0 && lstat(lock_path, &path) == 0 &&
        held.st_dev == path.st_dev && held.st_ino == path.st_ino)
        unlink(lock_path);
#endif
    mas_close(fd);
}
