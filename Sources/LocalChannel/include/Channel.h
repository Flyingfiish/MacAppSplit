#ifndef MACAPPSPLIT_CHANNEL_H
#define MACAPPSPLIT_CHANNEL_H
#include <stdint.h>
#include <sys/types.h>

// AF_UNIX only. A peer is accepted once, and only with the expected OS identity.
int mas_listen(const char *path);
int mas_connect(const char *path, uid_t owner, pid_t pid);
int mas_accept(int fd, uid_t expected, int timeout_ms);
int mas_read(int fd, void *target, size_t count, int timeout_ms);
int mas_write(int fd, const void *source, size_t count, int timeout_ms);
int mas_session_lock(void);
void mas_release_session_lock(int fd);
int mas_watch_termination(int fd);
void mas_close(int fd);
#endif
