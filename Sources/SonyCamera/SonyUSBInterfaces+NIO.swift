// SPDX-License-Identifier: Apache-2.0

#if !canImport(Network) && canImport(NIOCore)
import Hourglass
import NIOCore
import ReactiveConcurrency

public extension SonyUSBInterface {
    /// The USB network interfaces present (`usb*`, and `enx*` as systemd names USB Ethernet), read from
    /// the system's device list now and every `interval` on `clock`, each time they change.
    static func wired(every interval: Duration, clock: AnyClock<Duration>) -> Publisher<[SonyUSBInterface], Never> {
        Publisher<Void, Never>.just(())
            .append(Publisher<AnyClock<Duration>.Instant, Never>.timer(every: interval, clock: clock).map { _ in () })
            .map { _ in present() }
            .removeDuplicates()
    }

    /// The USB interfaces in the system's device list, with their IPv4 addresses.
    internal static func present() -> [SonyUSBInterface] {
        let devices = (try? System.enumerateDevices()) ?? []
        let usb = devices.filter { $0.name.hasPrefix("usb") || $0.name.hasPrefix("enx") }
        let names = Set(usb.map(\.name)).sorted()
        return names.map { name in
            SonyUSBInterface(
                name: name,
                ipv4: usb.first { $0.name == name && $0.address?.protocol == .inet }?.address?.ipAddress
            )
        }
    }
}
#endif
