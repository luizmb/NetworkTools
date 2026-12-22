// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import FPMacros
import PTPIP
import ReactiveConcurrency
import TCP

/// What a caller asks a Sony camera for.
@Prisms([.prisms])
public enum SonyCommand: Sendable, Hashable {
    case deviceInfo
    case storages
    /// The object handles on a storage.
    case objects(storage: UInt32)
    case objectInfo(handle: UInt32)
    case download(handle: UInt32)
    case thumbnail(handle: UInt32)
    /// A full shutter release.
    case capture
    /// A shutter release, then waits for the new RAW and downloads it. Cancel nothing on the way: a JPEG
    /// that arrives first is reported as ``SonyEvent/objectAdded(handle:info:)`` and the wait goes on.
    case captureAndDownload
    case startLiveView
    /// Fetches one live-view frame, if live view is on and the last frame has arrived. Merge a clock's
    /// ticks (``SonyCommand/liveViewTicks(every:clock:)``) to stream.
    case liveViewFrame
    case stopLiveView
    case setProperty(SonyDeviceProperty, value: [UInt8])
    /// Any other operation; its result comes back as ``SonyEvent/completed(_:_:)``.
    case run(PTPIPOperation)
}

/// What a Sony camera session reports.
@Prisms([.prisms])
public enum SonyEvent: Sendable, Hashable {
    /// The PTP session is open.
    case connected(PTPIPPeer)
    case deviceInfo(PTPIPDeviceInfo)
    case storages([UInt32])
    case objects(storage: UInt32, handles: [UInt32])
    case objectInfo(handle: UInt32, PTPIPObjectInfo)
    case downloaded(handle: UInt32, data: [UInt8])
    case thumbnail(handle: UInt32, jpeg: [UInt8])
    /// The shutter went through all four steps.
    case captured
    /// A new object the camera announced that this session wasn't waiting for, or a non-RAW one
    /// while waiting for a RAW.
    case objectAdded(handle: UInt32, info: PTPIPObjectInfo?)
    /// The RAW from ``SonyCommand/captureAndDownload-swift.enum.case``.
    case captureDownloaded(handle: UInt32, info: PTPIPObjectInfo, data: [UInt8])
    case liveViewStarted
    case liveViewFrame(jpeg: [UInt8])
    case liveViewStopped
    case propertySet(SonyDeviceProperty)
    case completed(PTPIPOperation, PTPIPOperationResult)
    /// Any other event from the camera.
    case deviceEvent(PTPIPEvent)
    /// A command didn't work; the session goes on.
    case failed(SonyCommand, SonyCameraError)
}

/// Why a command didn't work.
@Prisms([.prisms])
public enum SonyCameraError: Error, Sendable, Hashable {
    /// The camera answered with a response code other than OK.
    case response(PTPIPOperationCode, PTPIPResponseCode)
    /// The data the camera sent isn't what the operation returns.
    case decoding(PTPIPDecodingError)
    /// A live-view frame had no JPEG in it.
    case noLiveViewImage
    /// An operation couldn't be written.
    case rejected(PTPIPEncodingError)
}

/// Why the driver queued an operation, so its result can be read when it comes back. PTP runs one
/// operation at a time, so results arrive in the order operations were queued.
public enum SonyRequest: Sendable, Hashable {
    case openSession
    /// A step of the SDIO handshake; commands wait until the last one.
    case handshake(last: Bool)
    case closeSession
    case command(SonyCommand)
    case shutterStep(last: Bool, download: Bool)
    case capturedInfo(handle: UInt32)
    case capturedObject(handle: UInt32, info: PTPIPObjectInfo)
}

/// Everything the Sony driver remembers. A value, threaded by the session.
@Lenses(init: .public)
public struct SonyDriverState: Sendable, Hashable {
    /// Whether the PTP session is open; commands wait until it is.
    public var open = false
    /// Commands that arrived before the session opened.
    public var waiting: [SonyCommand] = []
    /// One entry per operation queued and not yet answered, oldest first.
    public var requests: [SonyRequest] = []
    public var liveView = false
    public var framePending = false
    /// RAWs still expected from ``SonyCommand/captureAndDownload-swift.enum.case``.
    public var awaitingCaptures = 0
    /// The caller has no more commands: close once nothing is expected.
    public var commandsFinished = false
    public var closing = false
}

public extension PTPIPDriver where State == SonyDriverState, Command == SonyCommand, Output == SonyEvent {
    /// Sony's PC-remote protocol over PTP/IP, as a pure driver.
    static let sony = PTPIPDriver(initial: SonyDriverState(), step: SonyDriverMachine.step)
}

public extension PTPIP<SonyEvent, PTPIPError> {
    /// Runs a session with a Sony camera: opens PTP/IP and a PTP session, then runs `commands` and reports
    /// what comes back. Ends with `CloseSession` once `commands` finishes and nothing is pending.
    /// - Parameters:
    ///   - endpoint: The camera, usually on port `ptpIPPort`.
    ///   - identity: Who this side is. Sony cameras ask the user to accept each new GUID once, so keep it.
    ///   - commands: What to ask for.
    static func session(
        to endpoint: TCPEndpoint,
        identity: PTPIPIdentity,
        commands: Publisher<SonyCommand, Never>
    ) -> PTPIP<SonyEvent, PTPIPError> {
        PTPIPDriver.sony.session(to: endpoint, identity: identity, commands: commands)
    }
}

public extension PTPLink {
    /// A Sony camera session over this link (USB through ImageCaptureCore, say), fed by `commands`:
    /// the same driver as ``PTPIP/session(to:identity:commands:)`` over PTP/IP.
    func sony(commands: Publisher<SonyCommand, Never>) -> Publisher<SonyEvent, PTPIPError> {
        PTPIPDriver.sony.session(over: self, commands: commands)
    }
}

public extension SonyCommand {
    /// A `liveViewFrame` command every `interval` on `clock`: merge into a session's commands to stream.
    static func liveViewTicks<C: Clock & Sendable>(every interval: C.Instant.Duration, clock: C) -> Publisher<SonyCommand, Never> {
        Publisher<C.Instant, Never>.timer(every: interval, clock: clock).map { _ in .liveViewFrame }
    }
}
