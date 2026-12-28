import Foundation
import UIKit
@preconcurrency import ImageCaptureCore
import RecipeCore

/// Only the shared, deliberately restricted import-command type crosses this
/// boundary. The only possible out-data is the C1-C4 selector word.
@MainActor
protocol MobileBackupTransport: AnyObject {
    var hasOpenSession: Bool { get }
    func open(_ completion: @escaping (Error?) -> Void)
    func send(_ command: BankImportCommand, transaction: UInt32, completion: @escaping (Data, Data, Error?) -> Void) throws
    func close(_ completion: @escaping (Error?) -> Void)
}

@MainActor
final class FixedUSBBackupTransport: MobileBackupTransport {
    private let camera: ICCameraDevice
    init(_ camera: ICCameraDevice) { self.camera = camera }
    var hasOpenSession: Bool { camera.hasOpenSession }
    func open(_ completion: @escaping (Error?) -> Void) { camera.requestOpenSession(options: nil, completion: completion) }
    func send(_ command: BankImportCommand, transaction: UInt32, completion: @escaping (Data, Data, Error?) -> Void) throws {
        let encoded = try command.encoded(transaction: transaction)
        camera.requestSendPTPCommand(encoded.command, outData: encoded.outData, completion: completion)
    }
    func close(_ completion: @escaping (Error?) -> Void) { camera.requestCloseSession(options: nil, completion: completion) }
}

/// Reads the four recipe banks using the shared reader. Cancelling never
/// cancels its restoration sleep: it sets a flag to stop normal reads so the
/// original selector can be restored once, provided the transport is usable.
struct MobileCameraBackupResult {
    let document: RecipeDocument
    let identity: CameraIdentity
    let banks: [CameraBankSnapshot]
}

@MainActor
final class MobileCameraBackup {
    private enum Phase { case idle, opening, reading, closing, finished }
    private struct Reply { let data: Data; let response: Data }
    private var phase: Phase = .idle
    private let transport: MobileBackupTransport
    private var completion: ((Result<MobileCameraBackupResult, Error>) -> Void)?
    private var timer: Task<Void, Never>?
    private var transaction: UInt32 = 0
    private var generation = UUID()
    private var pending: ((Result<Reply, Error>) -> Void)?
    private var usable = true
    private var cancelled = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init(transport: MobileBackupTransport, completion: @escaping (Result<MobileCameraBackupResult, Error>) -> Void) {
        self.transport = transport; self.completion = completion
    }

    func start() {
        guard phase == .idle else { return }
        guard !transport.hasOpenSession else { finish(.failure(CameraImportError.invalid("Camera session already open. Close other camera apps."))); return }
        phase = .opening
        // A short system assertion gives cancellation a chance to restore the
        // selector and close if the user backgrounds the app. Normal reads
        // stop on background; expiration invalidates the transport.
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish camera backup safely") { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.invalidate("iOS background time expired")
                self.endBackgroundTask()
            }
        }
        deadline { [self] in
            cancelled = true
            finish(.failure(CameraImportError.invalid("Camera open timed out; session closure UNCONFIRMED. Disconnect and reconnect before retrying.")))
        }
        transport.open { [self] error in
            DispatchQueue.main.async { [self] in
                if phase == .finished {
                    // A successful late open is ours; only close, never read.
                    if error == nil { transport.close { _ in } }
                    return
                }
                guard phase == .opening else { return }
                timer?.cancel()
                if let error { finish(.failure(error)); return }
                phase = .reading
                if cancelled { close(.failure(CameraImportError.invalid("Backup cancelled before bank reads."))); return }
                Task { await readBanks() }
            }
        }
    }

    func cancel() { cancelled = true }
    func disconnected() { invalidate("Camera disconnected") }

    private func invalidate(_ message: String) {
        cancelled = true; usable = false
        if let callback = pending {
            pending = nil; generation = UUID(); timer?.cancel(); timer = nil
            callback(.failure(CameraImportError.invalid(message)))
        }
    }

    private func send(_ command: BankImportCommand) async throws -> Reply {
        guard phase == .reading, usable, pending == nil else { throw CameraImportError.invalid("Transport unavailable; no further camera commands sent") }
        transaction += 1
        let token = UUID(); generation = token
        return try await withCheckedThrowingContinuation { continuation in
            pending = { continuation.resume(with: $0) }
            deadline { [self] in
                guard generation == token, let callback = pending else { return }
                pending = nil; usable = false; generation = UUID()
                callback(.failure(CameraImportError.invalid("Camera command timed out; no further property commands sent")))
            }
            do {
                try transport.send(command, transaction: transaction) { [self] data, response, error in
                    DispatchQueue.main.async { [self] in
                        guard phase == .reading, generation == token, let callback = pending else { return }
                        pending = nil; timer?.cancel(); timer = nil
                        if let error { usable = false; callback(.failure(error)) }
                        else { callback(.success(Reply(data: data, response: response))) }
                    }
                }
            } catch {
                usable = false; timer?.cancel(); timer = nil
                let callback = pending; pending = nil; generation = UUID(); callback?(.failure(error))
            }
        }
    }

    private func exchange(_ command: BankImportCommand) async throws -> Data {
        let reply = try await send(command)
        do { return try command.payload(data: reply.data, response: reply.response, transaction: try PTPCallbackResponse.wireTransaction(in: reply.response)) }
        catch CameraImportError.response(let code) {
            if [UInt16(0x2003),0x2004,0x201E].contains(code) { usable = false }
            throw CameraImportError.response(code)
        } catch { usable = false; throw error }
    }

    private func readBanks() async {
        do {
            guard !cancelled else { throw CameraImportError.invalid("Backup cancelled before identity request") }
            let reply = try await send(.identity)
            let identity = try IdentityRequest.decode(data: reply.data, response: reply.response, expectedTransaction: try PTPCallbackResponse.wireTransaction(in: reply.response))
            guard identity.manufacturer.uppercased() == "FUJIFILM" else { throw CameraImportError.invalid("Camera manufacturer mismatch; no selector changed") }
            _ = try CameraProfile.requireTransferSupport(identity)
            let banks = try await CameraBankReader.read(identity: identity, shouldCancel: { await MainActor.run { self.cancelled } }) { try await self.exchange($0) }
            guard banks.map(\.bank) == [1,2,3,4], !cancelled else { throw CameraImportError.invalid("Backup stopped; original selector restored") }
            let document = try CameraRecipeDocument.make(identity: identity, banks: banks)
            close(.success(MobileCameraBackupResult(document: document, identity: identity, banks: banks)))
        } catch { close(.failure(error)) }
    }

    private func close(_ result: Result<MobileCameraBackupResult, Error>) {
        guard phase == .reading else { return }
        phase = .closing; usable = false; timer?.cancel(); timer = nil
        deadline { [self] in
            let earlier: String
            if case .failure(let error) = result { earlier = error.localizedDescription } else { earlier = "" }
            finish(.failure(CameraImportError.invalid("Session closure UNCONFIRMED. \(earlier) Disconnect and reconnect before retrying.")))
        }
        transport.close { [self] error in
            DispatchQueue.main.async { [self] in
                guard phase == .closing else { return }
                if let error {
                    let earlier: String
                    if case .failure(let original) = result { earlier = original.localizedDescription } else { earlier = "" }
                    finish(.failure(CameraImportError.invalid("Session closure UNCONFIRMED: \(error.localizedDescription). \(earlier)"))); return
                }
                if cancelled, case .success = result { finish(.failure(CameraImportError.invalid("Backup cancelled; original selector restored and session closed."))); return }
                finish(result)
            }
        }
    }

    private func deadline(_ action: @escaping @MainActor () -> Void) {
        timer?.cancel()
        timer = Task { try? await Task.sleep(for: .seconds(15)); if !Task.isCancelled { action() } }
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
    }

    private func finish(_ result: Result<MobileCameraBackupResult, Error>) {
        guard phase != .finished else { return }
        phase = .finished; timer?.cancel(); timer = nil; usable = false
        endBackgroundTask()
        let callback = completion; completion = nil; callback?(result)
    }
}
