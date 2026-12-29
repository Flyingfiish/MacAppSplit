#include "Channel.h"
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

static int check_peer_process(void) {
    char directory[] = "/tmp/macappsplit.ipc.XXXXXX";
    if (!mkdtemp(directory)) return 1;
    char path[96];
    snprintf(path, sizeof(path), "%s/control", directory);
    int listener = mas_listen(path);
    if (listener < 0) { rmdir(directory); return 2; }
    pid_t parent = getpid();
    pid_t child = fork();
    if (child == 0) {
        mas_close(listener);
        int fd = mas_connect(path, getuid(), parent);
        if (fd < 0) _exit(3);
        if (mas_write(fd, "ok", 2, 2000)) _exit(4);
        mas_close(fd);
        _exit(0);
    }
    int peer = child > 0 ? mas_accept(listener, getuid(), 3000) : -1;
    mas_close(listener);
    unlink(path);
    rmdir(directory);
    char bytes[2] = {0};
    int success = peer >= 0 && !mas_read(peer, bytes, 2, 3000) && bytes[0] == 'o' && bytes[1] == 'k';
    if (peer >= 0) mas_close(peer);
    int status;
    return child < 0 || waitpid(child, &status, 0) != child ||
        !WIFEXITED(status) || WEXITSTATUS(status) != 0 || !success;
}

// No root or system network resources. Exercise the exact termination hook in a child.
static int check_signal(int signum) {
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair) != 0) return 1;
    pid_t pid = fork();
    if (pid < 0) return 2;
    if (pid == 0) {
        close(pair[0]);
        if (mas_watch_termination(pair[1]) != 0) _exit(3);
        char value = 'a';
        if (mas_write(pair[1], &value, 1, 2000) != 0) _exit(4);
        int rc = mas_read(pair[1], &value, 1, 5000);
        mas_close(pair[1]);
        _exit(rc == -1 ? 0 : 5);
    }
    close(pair[1]);
    char value = 0;
    if (mas_read(pair[0], &value, 1, 2000) != 0 || value != 'a') return 6;
    if (kill(pid, signum) != 0) return 7;
    // The child's five-second timer must not be the reason it returns.
    if (mas_read(pair[0], &value, 1, 2000) != -1 || errno == ETIMEDOUT) return 8;
    mas_close(pair[0]);
    int status;
    if (waitpid(pid, &status, 0) != pid || !WIFEXITED(status) || WEXITSTATUS(status)) return 9;
    return 0;
}

int main(void) {
    if (check_peer_process()) { fputs("Cross-process handshake failed\n", stderr); return 1; }
    puts("Cross-process handshake passed");
    if (check_signal(SIGTERM) || check_signal(SIGINT) || check_signal(SIGHUP)) return 1;
    puts("Session termination signal tests passed");
    return 0;
}
