import Foundation
@preconcurrency import ImageCaptureCore
import RecipeCore

private struct WireReply { let data: Data; let response: Data }

/// Discovers one camera and completes a single C1–C4 read session.
@MainActor
public final class CameraDownload: NSObject, ICDeviceBrowserDelegate, ICDeviceDelegate {
    private let browser = ICDeviceBrowser()
    private let completion: @MainActor (Result<RecipeDocument, Error>) -> Void
    private var cameras: [ICCameraDevice] = []
    private var camera: ICCameraDevice?
    private var pending: ((Result<WireReply, Error>) -> Void)?
    private var deadline: DispatchWorkItem?
    private var generation = UUID()
    private var transaction: UInt32 = 0
    private var usable = true
    private var started = false
    private var closing = false
    public init(completion: @escaping @MainActor (Result<RecipeDocument, Error>) -> Void) {
        self.completion = completion
        super.init()
    }

    public func start() {
        browser.delegate = self
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
        browser.start()
        // ImageCaptureCore can take more than 15 seconds to publish a connected
        // USB camera on a cold start. Keep discovery alive before deciding that
        // no camera (or more than one) is available; no session is open yet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [self] in
            guard !started else { return }
            guard cameras.count == 1 else { finish("Expected one Fujifilm USB camera; found \(cameras.count). No session opened."); return }
            started = true; camera = cameras[0]; camera?.delegate = self
            Task { await run() }
        }
    }
    private func perform(_ call: (@escaping (Result<WireReply, Error>) -> Void) -> Void) async throws -> WireReply {
        guard pending == nil else { throw CameraImportError.invalid("A camera request is already pending") }
        let id = UUID(); generation = id
        return try await withCheckedThrowingContinuation { continuation in
            pending = { continuation.resume(with: $0) }
            let timer = DispatchWorkItem { [self] in
                guard generation == id, let callback = pending else { return }
                usable = false; pending = nil
                callback(.failure(CameraImportError.invalid("Camera request timed out; no further property commands will be sent")))
            }
            deadline = timer
            DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: timer)
            call { result in
                DispatchQueue.main.async { [self] in
                    guard generation == id, let callback = pending else { return }
                    deadline?.cancel(); deadline = nil; pending = nil
                    callback(result)
                }
            }
        }
    }
    private func send(_ command: BankImportCommand) async throws -> WireReply {
        guard usable, let camera else { throw CameraImportError.invalid("Camera transport is no longer usable") }
        transaction += 1
        let encoded = try command.encoded(transaction: transaction)
        return try await perform { callback in
            camera.requestSendPTPCommand(encoded.command, outData: encoded.outData) { data, response, error in
                if let error { callback(.failure(error)) }
                else { callback(.success(WireReply(data: data, response: response))) }
            }
        }
    }
    private func exchange(_ command: BankImportCommand) async throws -> Data {
        let reply: WireReply
        do { reply = try await send(command) }
        catch { usable = false; throw error }
        do { return try command.payload(data: reply.data, response: reply.response, transaction: try PTPCallbackResponse.wireTransaction(in: reply.response)) }
        catch CameraImportError.response(let code) {
            if [UInt16(0x2003), 0x2004, 0x201E].contains(code) { usable = false }
            throw CameraImportError.response(code)
        }
        catch { usable = false; throw error }
    }
    private func run() async {
        guard let camera else { return }
        guard !camera.hasOpenSession else { finish("Camera session already open. Close other camera apps."); return }
        guard camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanAcceptPTPCommands.rawValue) else {
            finish("PTP pass-through is not available in this mode."); return
        }
        var failure: Error?
        var document: RecipeDocument?
        do {
            _ = try await perform { callback in
                camera.requestOpenSession(options: nil) { error in
                    if let error { callback(.failure(error)) }
                    else { callback(.success(WireReply(data: Data(), response: Data()))) }
                }
            }
            let identityReply = try await send(.identity)
            let wireTransaction = try PTPCallbackResponse.wireTransaction(in: identityReply.response)
            let identity = try IdentityRequest.decode(data: identityReply.data, response: identityReply.response, expectedTransaction: wireTransaction)
            let banks = try await CameraBankReader.read(identity: identity) { [self] command in
                return try await exchange(command)
            }
            document = try CameraRecipeDocument.make(identity: identity, banks: banks)
        } catch { failure = error }
        closing = true
        do {
            _ = try await perform { callback in
                camera.requestCloseSession(options: nil) { error in
                    if let error { callback(.failure(error)) }
                    else { callback(.success(WireReply(data: Data(), response: Data()))) }
                }
            }
        } catch { finish("Session closure UNCONFIRMED. \(failure?.localizedDescription ?? "") \(error.localizedDescription)"); return }
        if let failure { finish(failure.localizedDescription); return }
        guard let document else { finish("No complete import document"); return }
        browser.stop()
        completion(.success(document))
    }

    private func finish(_ message: String) {
        browser.stop()
        completion(.failure(CameraImportError.invalid(message)))
    }
    public nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        DispatchQueue.main.async { [self] in
            guard !started, let camera = device as? ICCameraDevice, camera.usbVendorID == 0x04CB else { return }
            if !cameras.contains(where: { $0 === camera }) { cameras.append(camera) }
        }
    }
    public nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        DispatchQueue.main.async { [self] in
            cameras.removeAll { $0 === device }
            if camera === device { handleRemoval(device) }
        }
    }
    public nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {}
    public nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        DispatchQueue.main.async { [self] in
            if !closing { handleRemoval(device) }
        }
    }
    public nonisolated func didRemove(_ device: ICDevice) {
        DispatchQueue.main.async { [self] in handleRemoval(device) }
    }
    private func handleRemoval(_ device: ICDevice) {
        guard camera === device else { return }
        usable = false; deadline?.cancel(); deadline = nil
        if let callback = pending { pending = nil; callback(.failure(CameraImportError.invalid("Camera disconnected; selector restoration may be unconfirmed"))) }
    }
}
