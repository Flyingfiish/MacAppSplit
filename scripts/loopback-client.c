#include <arpa/inet.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

// Unprivileged test client, copied to different mock bundles. It can only talk to loopback.
int main(int argc, char **argv) {
    if (argc != 3) return 1;
    int port = atoi(argv[2]);
    if (port < 1024 || port > 65535) return 2;
    int kind = strcmp(argv[1], "udp") == 0 ? SOCK_DGRAM : SOCK_STREAM;
    int fd = socket(AF_INET, kind, 0);
    if (fd < 0) return 3;
    struct sockaddr_in local = {0};
    local.sin_family = AF_INET;
    local.sin_port = htons((uint16_t)port);
    local.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
#ifdef __APPLE__
    local.sin_len = sizeof(local);
#endif
    alarm(4);
    if (connect(fd, (struct sockaddr *)&local, sizeof(local)) < 0) return 4;
    if (write(fd, "route", 5) != 5) return 5;
    char data[20] = {0};
    ssize_t count = read(fd, data, sizeof(data) - 1);
    close(fd);
    if (count < 1) return 6;
    puts(data);
    return 0;
}
