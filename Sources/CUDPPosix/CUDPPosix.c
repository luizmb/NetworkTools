// SPDX-License-Identifier: Apache-2.0

#if !defined(_WIN32)

#if defined(__linux__) || defined(__ANDROID__)
#define _GNU_SOURCE
#endif

#include "CUDPPosix.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

static int numeric_address(const char *host, uint16_t port, struct sockaddr_storage *out, socklen_t *length) {
    memset(out, 0, sizeof(*out));
    struct sockaddr_in *v4 = (struct sockaddr_in *)out;
    if (inet_pton(AF_INET, host, &v4->sin_addr) == 1) {
        v4->sin_family = AF_INET;
        v4->sin_port = htons(port);
        *length = sizeof(struct sockaddr_in);
        return 0;
    }
    struct sockaddr_in6 *v6 = (struct sockaddr_in6 *)out;
    if (inet_pton(AF_INET6, host, &v6->sin6_addr) == 1) {
        v6->sin6_family = AF_INET6;
        v6->sin6_port = htons(port);
        *length = sizeof(struct sockaddr_in6);
        return 0;
    }
    return -EINVAL;
}

static int socket_family(int fd) {
    struct sockaddr_storage local;
    socklen_t length = sizeof(local);
    if (getsockname(fd, (struct sockaddr *)&local, &length) != 0) {
        return -errno;
    }
    return local.ss_family;
}

static int set_int(int fd, int level, int name, int value) {
    return setsockopt(fd, level, name, &value, sizeof(value)) == 0 ? 0 : -errno;
}

static int enable_timestamps(int fd) {
#if defined(SO_TIMESTAMPNS)
    return set_int(fd, SOL_SOCKET, SO_TIMESTAMPNS, 1);
#else
    return set_int(fd, SOL_SOCKET, SO_TIMESTAMP, 1);
#endif
}

int cudpposix_open(const char *host, uint16_t port, int reuse, int broadcast) {
    struct sockaddr_storage address;
    socklen_t length;
    int status = numeric_address(host, port, &address, &length);
    if (status != 0) {
        return status;
    }
    int fd = socket(address.ss_family, SOCK_DGRAM, 0);
    if (fd < 0) {
        return -errno;
    }
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) != 0) {
        status = -errno;
    }
    if (status == 0 && reuse) {
        status = set_int(fd, SOL_SOCKET, SO_REUSEADDR, 1);
#if defined(SO_REUSEPORT)
        if (status == 0) {
            status = set_int(fd, SOL_SOCKET, SO_REUSEPORT, 1);
        }
#endif
    }
    if (status == 0 && broadcast) {
        status = set_int(fd, SOL_SOCKET, SO_BROADCAST, 1);
    }
    if (status == 0) {
        status = enable_timestamps(fd);
    }
    if (status == 0 && bind(fd, (struct sockaddr *)&address, length) != 0) {
        status = -errno;
    }
    if (status != 0) {
        close(fd);
        return status;
    }
    return fd;
}

int cudpposix_set_multicast(int fd, uint8_t ttl, int loopback) {
    int family = socket_family(fd);
    if (family < 0) {
        return family;
    }
    if (family == AF_INET6) {
        int status = set_int(fd, IPPROTO_IPV6, IPV6_MULTICAST_HOPS, ttl);
        return status != 0 ? status : set_int(fd, IPPROTO_IPV6, IPV6_MULTICAST_LOOP, loopback ? 1 : 0);
    }
    unsigned char hops = ttl;
    unsigned char loop = loopback ? 1 : 0;
    if (setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &hops, sizeof(hops)) != 0) {
        return -errno;
    }
    return setsockopt(fd, IPPROTO_IP, IP_MULTICAST_LOOP, &loop, sizeof(loop)) == 0 ? 0 : -errno;
}

static int ipv4_interface(const char *interface, struct in_addr *out) {
    if (interface == NULL) {
        out->s_addr = htonl(INADDR_ANY);
        return 0;
    }
    return inet_pton(AF_INET, interface, out) == 1 ? 0 : -EINVAL;
}

int cudpposix_set_multicast_interface(int fd, const char *interface) {
    struct in_addr address;
    int status = ipv4_interface(interface, &address);
    if (status != 0) {
        return status;
    }
    return setsockopt(fd, IPPROTO_IP, IP_MULTICAST_IF, &address, sizeof(address)) == 0 ? 0 : -errno;
}

int cudpposix_join(int fd, const char *group, const char *interface) {
    struct sockaddr_storage address;
    socklen_t length;
    int status = numeric_address(group, 0, &address, &length);
    if (status != 0) {
        return status;
    }
    if (address.ss_family == AF_INET6) {
        struct ipv6_mreq request;
        memset(&request, 0, sizeof(request));
        request.ipv6mr_multiaddr = ((struct sockaddr_in6 *)&address)->sin6_addr;
        return setsockopt(fd, IPPROTO_IPV6, IPV6_JOIN_GROUP, &request, sizeof(request)) == 0 ? 0 : -errno;
    }
    struct ip_mreq request;
    memset(&request, 0, sizeof(request));
    request.imr_multiaddr = ((struct sockaddr_in *)&address)->sin_addr;
    status = ipv4_interface(interface, &request.imr_interface);
    if (status != 0) {
        return status;
    }
    return setsockopt(fd, IPPROTO_IP, IP_ADD_MEMBERSHIP, &request, sizeof(request)) == 0 ? 0 : -errno;
}

int cudpposix_local_port(int fd) {
    struct sockaddr_storage local;
    socklen_t length = sizeof(local);
    if (getsockname(fd, (struct sockaddr *)&local, &length) != 0) {
        return -errno;
    }
    if (local.ss_family == AF_INET6) {
        return ntohs(((struct sockaddr_in6 *)&local)->sin6_port);
    }
    return ntohs(((struct sockaddr_in *)&local)->sin_port);
}

static void read_timestamp(struct msghdr *message, int64_t *seconds, int64_t *nanoseconds, int *stamped) {
    *stamped = 0;
    for (struct cmsghdr *header = CMSG_FIRSTHDR(message); header != NULL; header = CMSG_NXTHDR(message, header)) {
        if (header->cmsg_level != SOL_SOCKET) {
            continue;
        }
#if defined(SCM_TIMESTAMPNS)
        if (header->cmsg_type == SCM_TIMESTAMPNS) {
            struct timespec stamp;
            memcpy(&stamp, CMSG_DATA(header), sizeof(stamp));
            *seconds = stamp.tv_sec;
            *nanoseconds = stamp.tv_nsec;
            *stamped = 1;
            return;
        }
#endif
        if (header->cmsg_type == SCM_TIMESTAMP) {
            struct timeval stamp;
            memcpy(&stamp, CMSG_DATA(header), sizeof(stamp));
            *seconds = stamp.tv_sec;
            *nanoseconds = (int64_t)stamp.tv_usec * 1000;
            *stamped = 1;
            return;
        }
    }
}

long cudpposix_receive(
    int fd,
    uint8_t *buffer,
    size_t capacity,
    char *host,
    size_t host_capacity,
    uint16_t *port,
    int64_t *seconds,
    int64_t *nanoseconds,
    int *stamped
) {
    struct sockaddr_storage from;
    struct iovec vector = {.iov_base = buffer, .iov_len = capacity};
    union {
        struct cmsghdr align;
        char bytes[256];
    } control;
    struct msghdr message;
    memset(&message, 0, sizeof(message));
    message.msg_name = &from;
    message.msg_namelen = sizeof(from);
    message.msg_iov = &vector;
    message.msg_iovlen = 1;
    message.msg_control = control.bytes;
    message.msg_controllen = sizeof(control.bytes);
    ssize_t count = recvmsg(fd, &message, MSG_DONTWAIT);
    if (count < 0) {
        return -errno;
    }
    const void *address = from.ss_family == AF_INET6
        ? (const void *)&((struct sockaddr_in6 *)&from)->sin6_addr
        : (const void *)&((struct sockaddr_in *)&from)->sin_addr;
    if (inet_ntop(from.ss_family, address, host, (socklen_t)host_capacity) == NULL && host_capacity > 0) {
        host[0] = '\0';
    }
    *port = from.ss_family == AF_INET6
        ? ntohs(((struct sockaddr_in6 *)&from)->sin6_port)
        : ntohs(((struct sockaddr_in *)&from)->sin_port);
    read_timestamp(&message, seconds, nanoseconds, stamped);
    return (long)count;
}

long cudpposix_send(int fd, const uint8_t *bytes, size_t count, const char *host, uint16_t port) {
    struct sockaddr_storage address;
    socklen_t length;
    int status = numeric_address(host, port, &address, &length);
    if (status != 0) {
        return status;
    }
    ssize_t sent = sendto(fd, bytes, count, 0, (struct sockaddr *)&address, length);
    return sent < 0 ? -errno : (long)sent;
}

int cudpposix_close(int fd) {
    return close(fd) == 0 ? 0 : -errno;
}

#endif
