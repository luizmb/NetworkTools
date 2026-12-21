### Added
- `MDNS`: cache-maintenance queries (RFC 6762 §5.2). A cached record is asked for again at 80, 85, 90 and 95% of its
  TTL when no fresh copy arrived, so a long-running browse no longer drops a service whose only answer was lost
  between two backed-off periodic queries. `MDNSCacheEntry.refreshes` counts the points passed;
  `MDNSQuerier.refreshPoints` lists them.
- `UDPMulticast.interface`: the IPv4 address of the local interface to join IPv4 groups on and send multicast from
  (SwiftNIO and POSIX transports). `nil`, the default, keeps the system's choice.
- `MDNSWorld.interface`, `MDNS.binding(interface:)` and `BonjourWorld.nio(_:interface:)` (Linux, Android): choose the
  network mDNS uses on a machine with several up, such as a Raspberry Pi on both Ethernet and Wi-Fi.
