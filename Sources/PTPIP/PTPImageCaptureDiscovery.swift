// SPDX-License-Identifier: Apache-2.0

#if canImport(ImageCaptureCore)
import Foundation
import ImageCaptureCore
import ReactiveConcurrency
import TCP

/// A camera ImageCaptureCore found, usually over USB. Open it with ``PTPLink/imageCapture(opening:)``.
///
/// Equal and hashed by ``id``, which stays the same when the camera is unplugged and plugged back in.
public struct PTPImageCaptureCamera: Sendable, Hashable, CustomStringConvertible {
    /// ImageCaptureCore's identifier for the device.
    public let id: String
    public let name: String
    let device: CameraDevice

    init(_ camera: ICCameraDevice) {
        id = Self.id(uuid: camera.uuidString, name: camera.name)
        name = camera.name ?? "Camera"
        device = CameraDevice(camera)
    }

    /// The device's UUID, or its name when ImageCaptureCore gives none.
    static func id(uuid: String?, name: String?) -> String {
        uuid ?? name ?? "Camera"
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    public var description: String {
        "\(name) (\(id))"
    }
}

/// What ImageCaptureCore discovery reports.
public enum PTPImageCaptureEvent: Sendable, Hashable {
    case found(PTPImageCaptureCamera)
    /// A camera went away, by ``PTPImageCaptureCamera/id``.
    case lost(id: String)
}

/// Finds cameras through ImageCaptureCore.
public enum PTPImageCaptureDiscovery {
    /// The cameras ImageCaptureCore reaches, as they come and go. Subscribing starts an
    /// `ICDeviceBrowser` (on iOS, once the user grants control of cameras; if they don't, nothing is
    /// found); cancelling stops it. Never finishes by itself.
    ///
    /// An iOS app must declare `NSCameraUsageDescription` in its Info.plist. Without it iOS denies control of cameras
    /// without asking anyone, and this never emits.
    public static func cameras() -> Publisher<PTPImageCaptureEvent, Never> {
        Publisher { continuation in
            let browser = await MainActor.run { CameraBrowser(report: { continuation.yield($0) }) }
            await continuation.suspendUntilCancelled()
            await MainActor.run { browser.stop() }
        }
    }
}

public extension PTPLink {
    /// Opens a camera's session, then emits its link and finishes.
    ///
    /// The link's events fail with `TCPError.connectionLost` when the camera closes the session or
    /// is unplugged, which ends a driver session running over it; closing the link (the driver does
    /// when it ends or is cancelled) closes the camera's session.
    ///
    /// ```swift
    /// PTPLink.imageCapture(opening: camera)
    ///     .mapError { PTPIPError.connection(.command, $0) }
    ///     .flatMap { link in driver.session(over: link, commands: commands) }
    /// ```
    static func imageCapture(opening camera: PTPImageCaptureCamera) -> Publisher<PTPLink, TCPError> {
        .future { () async -> Result<PTPLink, TCPError> in
            let session = await MainActor.run { CameraSession(camera.device) }
            return await withCheckedContinuation { finished in
                DispatchQueue.main.async {
                    camera.device.camera.requestOpenSession(options: nil) { error in
                        finished.resume(
                            returning: error.map { .failure(.connectionFailed($0.localizedDescription)) }
                                ?? .success(.imageCapture(camera.device, ending: session.ending, close: session.close))
                        )
                    }
                }
            }
        }
    }
}

/// The browser behind ``PTPImageCaptureDiscovery/cameras()``.
///
/// `@unchecked Sendable`: it's made, started and stopped on the main actor, and ImageCaptureCore calls
/// its delegate methods on the main thread; only the reference crosses to the publisher's task.
final class CameraBrowser: NSObject, ICDeviceBrowserDelegate, @unchecked Sendable {
    let browser = ICDeviceBrowser()
    let report: @Sendable (PTPImageCaptureEvent) -> Void

    init(report: @escaping @Sendable (PTPImageCaptureEvent) -> Void) {
        self.report = report
        super.init()
        browser.delegate = self
        #if targetEnvironment(simulator)
        // No cameras to find, and ImageCaptureCore there doesn't implement asking for control: the
        // call below would raise "unrecognized selector".
        #elseif os(iOS)
        // Weakly, through `self` (`Sendable`; `ICDeviceBrowser` isn't): the answer can come after the
        // subscription is cancelled, and a stopped browser must not start again.
        browser.requestControlAuthorization { [weak self] status in
            DispatchQueue.main.async {
                if status == .authorized { self?.browser.start() }
            }
        }
        #else
        browser.start()
        #endif
    }

    func stop() {
        browser.stop()
        browser.delegate = nil
    }

    func deviceBrowser(_: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let camera = device as? ICCameraDevice else { return }
        report(.found(PTPImageCaptureCamera(camera)))
    }

    func deviceBrowser(_: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        guard device is ICCameraDevice else { return }
        report(.lost(id: PTPImageCaptureCamera.id(uuid: device.uuidString, name: device.name)))
    }
}

/// A camera's open session, behind ``PTPLink/imageCapture(opening:)``: its delegate, to learn when
/// the session ends, and how to close it.
///
/// `@unchecked Sendable`: made on the main actor, and ImageCaptureCore calls its delegate methods on
/// the main thread; what it shares across tasks is ``ending``, which guards its own state.
///
/// ImageCaptureCore keeps its delegate `assign`ed, neither weak nor retained, so the session takes
/// itself out as delegate when it goes away: when opening fails, or is cancelled, no link holds it.
final class CameraSession: NSObject, ICCameraDeviceDelegate, @unchecked Sendable {
    let device: CameraDevice
    let ending = SessionEnding()

    init(_ device: CameraDevice) {
        self.device = device
        super.init()
        device.camera.delegate = self
    }

    deinit {
        if device.camera.delegate === self { device.camera.delegate = nil }
    }

    func close() -> Publisher<Void, Never> {
        .future { [device] () async -> Result<Void, Never> in
            await MainActor.run {
                device.camera.requestCloseSession(options: nil) { _ in }
                device.camera.delegate = nil
            }
            return .success(())
        }
    }

    func device(_: ICDevice, didCloseSessionWithError error: (any Error)?) {
        ending.end(.connectionLost(error?.localizedDescription ?? "The camera closed the session"))
    }

    func didRemove(_: ICDevice) {
        ending.end(.connectionLost("The camera was disconnected"))
    }

    func device(_: ICDevice, didOpenSessionWithError error: (any Error)?) {}
    func cameraDevice(_: ICCameraDevice, didAdd items: [ICCameraItem]) {}
    func cameraDevice(_: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    func cameraDevice(
        _: ICCameraDevice,
        didReceiveThumbnail thumbnail: CGImage?,
        for item: ICCameraItem,
        error: (any Error)?
    ) {}
    func cameraDevice(
        _: ICCameraDevice,
        // swiftlint:disable:next discouraged_optional_collection
        didReceiveMetadata metadata: [AnyHashable: Any]?,
        for item: ICCameraItem,
        error: (any Error)?
    ) {}
    func cameraDevice(_: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    func cameraDeviceDidChangeCapability(_: ICCameraDevice) {}
    func cameraDevice(_: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {}
    func cameraDeviceDidRemoveAccessRestriction(_: ICDevice) {}
    func cameraDeviceDidEnableAccessRestriction(_: ICDevice) {}
}

/// When a session ends, told to whoever listens, whether they started listening before or after.
///
/// `@unchecked Sendable`: its state is only read and written under `lock`.
final class SessionEnding: @unchecked Sendable {
    private let lock = NSLock()
    private var ended: TCPError?
    private var listener: (@Sendable (TCPError) -> Void)?

    /// Listens for the end; told at once if it has already happened.
    func onEnd(_ listener: @escaping @Sendable (TCPError) -> Void) {
        lock.withLock {
            self.listener = listener
            return ended
        }
        .map(listener)
    }

    /// The session ended; only the first reason counts.
    func end(_ error: TCPError) {
        lock.withLock { () -> (@Sendable (TCPError) -> Void)? in
            guard ended == nil else { return nil }
            ended = error
            return listener
        }
        .map { $0(error) }
    }

    func stopListening() {
        lock.withLock { listener = nil }
    }
}
#endif
