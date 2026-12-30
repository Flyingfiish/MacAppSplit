#include <arpa/inet.h>
#include <netinet/in.h>
#include <net/if.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

// The ordinary build can only talk to loopback. The optional Darwin CI build can only
// reach the benchmark peer on the verification tunnel, explicitly bound by IP and interface.
int main(int argc, char **argv) {
#ifdef MAS_ISOLATED_TUN
    if (argc != 5 || strncmp(argv[3], "utun", 4) != 0) return 1;
    int rebuilt = strcmp(argv[4], "rebuilt") == 0;
    if (!rebuilt && strcmp(argv[4], "initial") != 0) return 1;
#else
    if (argc != 3) return 1;
#endif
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
#ifdef MAS_ISOLATED_TUN
    unsigned int index = if_nametoindex(argv[3]);
    if (!index || setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, sizeof(index)) < 0) return 7;
    struct sockaddr_in source = local;
    source.sin_port = 0;
    if (inet_pton(AF_INET, rebuilt ? "198.18.221.5" : "198.18.221.1", &source.sin_addr) != 1 ||
        bind(fd, (struct sockaddr *)&source, sizeof(source)) < 0) return 8;
    if (inet_pton(AF_INET, rebuilt ? "198.18.221.6" : "198.18.221.2", &local.sin_addr) != 1) return 9;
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
