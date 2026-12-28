import Foundation
@preconcurrency import ImageCaptureCore
import RecipeCore

@MainActor
protocol MobileIdentityTransport: AnyObject {
    var hasOpenSession: Bool { get }
    func open(_ completion: @escaping (Error?) -> Void)
    func getDeviceInfo(_ completion: @escaping (Data, Data, Error?) -> Void)
    func close(_ completion: @escaping (Error?) -> Void)
}

@MainActor
final class FixedUSBIdentityTransport: MobileIdentityTransport {
    private let camera: ICCameraDevice
    init(_ camera: ICCameraDevice) { self.camera = camera }
    var hasOpenSession: Bool { camera.hasOpenSession }
    func open(_ completion: @escaping (Error?) -> Void) { camera.requestOpenSession(options: nil, completion: completion) }
    func getDeviceInfo(_ completion: @escaping (Data, Data, Error?) -> Void) {
        camera.requestSendPTPCommand(IdentityRequest.command, outData: nil, completion: completion)
    }
    func close(_ completion: @escaping (Error?) -> Void) { camera.requestCloseSession(options: nil, completion: completion) }
}

/// Only the existing fixed GetDeviceInfo request is available here. No
/// selector or property commands, captures, transfer, or raw data-out.
@MainActor
final class MobileCameraIdentity {
    private enum Phase { case idle, opening, reading, closing, finished }
    private var phase: Phase = .idle
    private var timer: Task<Void, Never>?
    private let transport: MobileIdentityTransport
    private var cancelled = false
    private var completion: ((Result<CameraIdentity, Error>) -> Void)?

    init(camera: ICCameraDevice, completion: @escaping (Result<CameraIdentity, Error>) -> Void) {
        self.transport = FixedUSBIdentityTransport(camera); self.completion = completion
    }

    init(transport: MobileIdentityTransport, completion: @escaping (Result<CameraIdentity, Error>) -> Void) {
        self.transport = transport; self.completion = completion
    }

    func start() {
        guard phase == .idle else { return }
        guard !transport.hasOpenSession else { finish(.failure(LibraryError.invalid("Camera session already open. Close other camera apps."))); return }
        phase = .opening
        deadline(15) { [self] in
            // The callback still owns this operation. If an open succeeds late,
            // its handler may only close it; it must never issue GetDeviceInfo.
            cancelled = true
            finish(.failure(LibraryError.invalid("Opening camera timed out. Session closure unconfirmed; disconnect and reconnect before retrying.")))
        }
        transport.open { [self] error in
            DispatchQueue.main.async { [self] in
                if phase == .finished {
                    if error == nil { transport.close { _ in } }
                    return
                }
                guard phase == .opening else { return }
                timer?.cancel()
                if let error { finish(.failure(error)); return }
                if cancelled { close(.failure(LibraryError.invalid("Identity test cancelled."))); return }
                read()
            }
        }
    }

    private func read() {
        phase = .reading
        deadline(15) { [self] in close(.failure(LibraryError.invalid("GetDeviceInfo timed out; no further camera commands will be sent."))) }
        transport.getDeviceInfo { [self] data, response, error in
            DispatchQueue.main.async { [self] in
                guard phase == .reading else { return }
                if let error { close(.failure(error)); return }
                do {
                    let wire = try PTPCallbackResponse.wireTransaction(in: response)
                    let identity = try IdentityRequest.decode(data: data, response: response, expectedTransaction: wire)
                    close(.success(identity))
                } catch { close(.failure(error)) }
            }
        }
    }

    func cancel() {
        cancelled = true
        switch phase {
        case .idle: finish(.failure(LibraryError.invalid("Identity test cancelled.")))
        case .opening: break // An eventual open completion must close the owned session.
        case .reading: close(.failure(LibraryError.invalid("Identity test cancelled.")))
        case .closing, .finished: break
        }
    }

    private func close(_ result: Result<CameraIdentity, Error>) {
        guard phase == .reading || phase == .opening else { return }
        phase = .closing
        deadline(15) { [self] in finish(.failure(LibraryError.invalid("Session closure unconfirmed. Disconnect and reconnect the camera before retrying."))) }
        transport.close { [self] error in
            DispatchQueue.main.async { [self] in
                guard phase == .closing else { return }
                if let error { finish(.failure(LibraryError.invalid("Session closure unconfirmed: \(error.localizedDescription)"))); return }
                if cancelled { finish(.failure(LibraryError.invalid("Identity test cancelled; session closed."))); return }
                finish(result)
            }
        }
    }

    private func deadline(_ seconds: Int, _ action: @escaping @MainActor () -> Void) {
        timer?.cancel()
        timer = Task { try? await Task.sleep(for: .seconds(seconds)); if !Task.isCancelled { action() } }
    }

    private func finish(_ result: Result<CameraIdentity, Error>) {
        guard phase != .finished else { return }
        phase = .finished; timer?.cancel(); timer = nil
        let callback = completion; completion = nil; callback?(result)
    }
}
