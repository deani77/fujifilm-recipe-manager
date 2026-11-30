import Foundation
@preconcurrency import ImageCaptureCore
import RecipeCore

private struct WireReply { let data: Data; let response: Data }

@MainActor
private enum CameraSessionAccess { static var occupied = false }

/// Keep discovery alive across a preview/confirmation pair. Stopping and immediately
/// restarting separate ImageCaptureCore browsers can omit the already-connected camera.
@MainActor
final class CameraDiscovery: NSObject, ICDeviceBrowserDelegate {
    private let browser = ICDeviceBrowser()
    private var cameras: [ICCameraDevice] = []
    private var pending: ((Result<ICCameraDevice, Error>) -> Void)?
    private var deadline: DispatchWorkItem?
    deinit { browser.stop(); browser.delegate = nil }

    func find(_ completion: @escaping (Result<ICCameraDevice, Error>) -> Void) {
        guard pending == nil else { completion(.failure(CameraImportError.invalid("Camera discovery is already pending"))); return }
        pending = completion
        if browser.isBrowsing { resolve(); return }
        browser.delegate = self
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
        browser.start()
        let timer = DispatchWorkItem { [self] in resolve() }
        deadline = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: timer)
    }
    private func resolve() {
        guard let callback = pending else { return }
        pending = nil; deadline?.cancel(); deadline = nil
        guard cameras.count == 1 else {
            callback(.failure(CameraImportError.invalid("Expected one Fujifilm USB camera; found \(cameras.count). No session opened. Refresh the preview after reconnecting.")))
            return
        }
        callback(.success(cameras[0]))
    }
    func stop() {
        deadline?.cancel(); deadline = nil; pending = nil
        browser.stop(); browser.delegate = nil; cameras = []
    }
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        DispatchQueue.main.async { [self] in
            guard self.browser === browser, let camera = device as? ICCameraDevice, camera.usbVendorID == 0x04CB else { return }
            if !cameras.contains(where: { $0 === camera }) { cameras.append(camera) }
        }
    }
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        DispatchQueue.main.async { [self] in
            guard self.browser === browser else { return }
            cameras.removeAll { $0 === device }
        }
    }
}

@MainActor
final class CameraSession<Output>: NSObject, ICDeviceDelegate {
    private let discovery: CameraDiscovery
    private let ownsDiscovery: Bool
    private let completion: @MainActor (Result<Output, Error>) -> Void
    private let operation: @MainActor (CameraIdentity, String, @escaping (CameraTransferCommand) async throws -> Data) async throws -> Output
    private var camera: ICCameraDevice?
    private var pending: ((Result<WireReply, Error>) -> Void)?
    private var deadline: DispatchWorkItem?
    private var generation = UUID()
    private var transaction: UInt32 = 0
    private var usable = true
    private var closing = false
    private var finished = false
    private var ownsAccess = false
    init(discovery: CameraDiscovery? = nil, operation: @escaping @MainActor (CameraIdentity, String, @escaping (CameraTransferCommand) async throws -> Data) async throws -> Output, completion: @escaping @MainActor (Result<Output, Error>) -> Void) {
        self.discovery = discovery ?? CameraDiscovery()
        self.ownsDiscovery = discovery == nil
        self.operation = operation
        self.completion = completion
        super.init()
    }

    public func start() {
        guard !ownsAccess, !finished else { return }
        guard !CameraSessionAccess.occupied else { finish("Another camera transfer is in progress."); return }
        CameraSessionAccess.occupied = true; ownsAccess = true
        discovery.find { [self] result in
            guard !finished else { return }
            switch result {
            case .success(let device):
                camera = device; device.delegate = self
                Task { await run() }
            case .failure(let error): finish(error.localizedDescription)
            }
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
    private func send(_ command: CameraTransferCommand) async throws -> WireReply {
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
    private func exchange(_ command: CameraTransferCommand) async throws -> Data {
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
        var result: Output?
        do {
            _ = try await perform { callback in
                camera.requestOpenSession(options: nil) { error in
                    if let error { callback(.failure(error)) }
                    else { callback(.success(WireReply(data: Data(), response: Data()))) }
                }
            }
            let identityReply = try await send(.bank(.identity))
            let wireTransaction = try PTPCallbackResponse.wireTransaction(in: identityReply.response)
            let identity = try IdentityRequest.decode(data: identityReply.data, response: identityReply.response, expectedTransaction: wireTransaction)
            result = try await operation(identity, camera.uuidString ?? "", { [self] in try await exchange($0) })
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
        guard let result else { finish("Camera operation did not complete"); return }
        complete(.success(result))
    }

    private func finish(_ message: String) {
        complete(.failure(CameraImportError.invalid(message)))
    }
    private func complete(_ result: Result<Output, Error>) {
        guard !finished else { return }
        finished = true; usable = false; generation = UUID()
        deadline?.cancel(); deadline = nil
        if ownsDiscovery { discovery.stop() }
        camera?.delegate = nil; camera = nil
        if ownsAccess { CameraSessionAccess.occupied = false; ownsAccess = false }
        completion(result)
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

/// Existing download API: only selector writes are submitted by this operation.
@MainActor
public final class CameraDownload {
    private let session: CameraSession<RecipeDocument>
    public init(completion: @escaping @MainActor (Result<RecipeDocument, Error>) -> Void) {
        session = CameraSession(operation: { identity, _, exchange in
            let banks = try await CameraBankReader.read(identity: identity) { try await exchange(.bank($0)) }
            return try CameraRecipeDocument.make(identity: identity, banks: banks)
        }, completion: completion)
    }
    public func start() { session.start() }
}

public struct PreparedCameraUpload {
    public let preview: CameraUploadPreview
    fileprivate let cameraID: String
}

/// Each preview and confirmed upload owns and closes its own exclusive session.
@MainActor
public final class CameraUpload {
    private let discovery = CameraDiscovery()
    private var previewSession: CameraSession<PreparedCameraUpload>?
    private var uploadSession: CameraSession<Bool>?
    public init() {}

    public func preview(recipe: Recipe, target: UInt16,
                        completion: @escaping @MainActor (Result<PreparedCameraUpload, Error>) -> Void) {
        guard previewSession == nil, uploadSession == nil else { return }
        // Validate without discovering a camera or changing the selector.
        do {
            try CameraUploadPlanner.validateRecipe(recipe)
            guard XM5ProtocolReference.customBanks.contains(target) else { throw CameraImportError.invalid("Choose C1–C4") }
        } catch { completion(.failure(error)); return }
        let session = CameraSession<PreparedCameraUpload>(discovery: discovery, operation: { identity, cameraID, exchange in
            guard !cameraID.isEmpty else { throw CameraImportError.invalid("Camera identity is unavailable") }
            let banks = try await CameraBankReader.read(identity: identity) { try await exchange(.bank($0)) }
            return PreparedCameraUpload(preview: try CameraUploadPlanner.prepare(recipe: recipe, target: target, baseline: banks), cameraID: cameraID)
        }, completion: { [weak self] result in
            self?.previewSession = nil
            completion(result)
        })
        previewSession = session
        session.start()
    }

    public func upload(_ prepared: PreparedCameraUpload, snapshotURL: URL,
                       completion: @escaping @MainActor (Result<Bool, Error>) -> Void) {
        guard previewSession == nil, uploadSession == nil else { return }
        let session = CameraSession<Bool>(discovery: discovery, operation: { identity, cameraID, exchange in
            guard cameraID == prepared.cameraID else { throw CameraImportError.invalid("The connected camera changed. Prepare a new preview.") }
            try await CameraBankWriter.upload(prepared.preview, identity: identity, saveBaseline: { banks in
                let document = try CameraRecipeDocument.make(identity: identity, banks: banks)
                try FileManager.default.createDirectory(at: snapshotURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                // A settings snapshot assists inspection; it is not a restorable official backup.
                try document.encoded().write(to: snapshotURL, options: .withoutOverwriting)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: snapshotURL.path)
            }, exchange: exchange)
            return true
        }, completion: { [weak self] result in
            self?.uploadSession = nil
            completion(result)
        })
        uploadSession = session
        session.start()
    }
}
