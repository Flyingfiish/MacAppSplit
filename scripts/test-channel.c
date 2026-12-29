#include "Channel.h"
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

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
    if (check_signal(SIGTERM) || check_signal(SIGINT) || check_signal(SIGHUP)) return 1;
    puts("Session termination signal tests passed");
    return 0;
}
