// SPDX-License-Identifier: Apache-2.0

// The few POSIX socket calls UDPPosix needs that Swift can't express directly: recvmsg with its
// CMSG_* macros (to read the kernel's receive timestamp) and the sockaddr juggling around it.
// Every function returns a non-negative result or -errno; none keeps any state.

#ifndef CUDPPOSIX_H
#define CUDPPOSIX_H

#include <stddef.h>
#include <stdint.h>

#if !defined(_WIN32)

/// Opens a non-blocking UDP socket bound to `host:port` (a numeric IPv4 or IPv6 address), with
/// address/port reuse and broadcast as asked, and kernel receive timestamps on. Returns the
/// descriptor or -errno (-EINVAL when `host` isn't a numeric address).
int cudpposix_open(const char *host, uint16_t port, int reuse, int broadcast);

/// Sets the outgoing multicast TTL (hop limit) and loopback for the socket's address family.
int cudpposix_set_multicast(int fd, uint8_t ttl, int loopback);

/// Joins a multicast group (numeric address of the socket's family). For an IPv4 group,
/// `interface` is the numeric IPv4 address of the local interface to join on, or NULL for the one
/// the system picks; IPv6 groups always join on the system's choice.
int cudpposix_join(int fd, const char *group, const char *interface);

/// Sends IPv4 multicast from the local interface with this numeric IPv4 address (IP_MULTICAST_IF).
int cudpposix_set_multicast_interface(int fd, const char *interface);

/// The port the socket is bound to, or -errno.
int cudpposix_local_port(int fd);

/// Reads one datagram without blocking. Writes the sender's numeric address into `host`
/// (`host_capacity` bytes, NUL-terminated) and `port`, and, when the kernel stamped it, its arrival
/// time since the Unix epoch into `seconds`/`nanoseconds` with `stamped` set to 1. Returns the
/// payload length or -errno (-EAGAIN when no datagram is waiting).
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
);

/// Sends one datagram to `host:port` (numeric address of the socket's family). Returns the number
/// of bytes sent or -errno.
long cudpposix_send(int fd, const uint8_t *bytes, size_t count, const char *host, uint16_t port);

/// Closes the descriptor. Returns 0 or -errno.
int cudpposix_close(int fd);

#endif

#endif
