import Foundation

/// In-memory, complete camera baseline. The connection token must be owned by
/// the USB session coordinator; it is never written to a backup or log.
public struct MobileUploadBaseline {
    public let identity: CameraIdentity
    public let banks: [CameraBankSnapshot]
    public let connection: UUID

    public init(identity: CameraIdentity, banks: [CameraBankSnapshot], connection: UUID) throws {
        guard identity.manufacturer.uppercased() == "FUJIFILM" else {
            throw CameraImportError.invalid("Unsupported manufacturer")
        }
        _ = try CameraProfile.requireTransferSupport(identity)
        let catalog = Set(FujifilmBankProperty.allCases.filter { $0 != .selector }.map(\.rawValue))
        guard banks.map(\.bank) == [1, 2, 3, 4] else {
            throw CameraImportError.invalid("Complete C1–C4 backup required")
        }
        for bank in banks {
            let present = Set(bank.values.keys.map(\.rawValue))
            let absent = Set(bank.unsupported)
            guard present.isDisjoint(with: absent), present.union(absent) == catalog,
                  absent.count == bank.unsupported.count,
                  bank.values[.name] != nil, bank.values[.filmSimulation] != nil else {
                throw CameraImportError.invalid("Incomplete or inconsistent camera property snapshot")
            }
            for (property, bytes) in bank.values {
                _ = try FujifilmPropertyValue.decode(bytes, for: property)
            }
        }
        self.identity = identity; self.banks = banks; self.connection = connection
    }

    public func prepare(recipe: Recipe, target: UInt16) throws -> MobileUploadDraft {
        let preview = try CameraUploadPlanner.prepare(recipe: recipe, target: target, baseline: banks)
        return MobileUploadDraft(baseline: self, preview: preview)
    }
}

/// A single immutable preview, not transferable across connections or slots.
public struct MobileUploadDraft: Identifiable {
    public let id = UUID()
    public let baseline: MobileUploadBaseline
    public let preview: CameraUploadPreview
    fileprivate init(baseline: MobileUploadBaseline, preview: CameraUploadPreview) {
        self.baseline = baseline; self.preview = preview
    }
}

/// This stage is transport-injected and exercised against synthetic cameras only.
/// There is deliberately no mobile native write adapter or live UI write action.
@MainActor
public final class MobileUploadExecution {
    public let draft: MobileUploadDraft
    public private(set) var attempted = false
    public private(set) var snapshotURL: URL?
    public init(draft: MobileUploadDraft) { self.draft = draft }

    /// The caller must own an exclusive open session, validate the device
    /// connection and close it before presenting success. No automatic rollback.
    public func execute(confirmedID: UUID, target: UInt16, officialBackup: Bool, jpegStillSlot: Bool,
                        connection: UUID, identity: CameraIdentity, backups: RecipeBackupStore,
                        isCancelled: () -> Bool = { false },
                        exchange: (CameraTransferCommand) async throws -> Data) async throws {
        guard !attempted, confirmedID == draft.id, target == draft.preview.target,
              officialBackup, jpegStillSlot, connection == draft.baseline.connection,
              identity == draft.baseline.identity, !draft.preview.changes.isEmpty, !isCancelled() else {
            throw CameraImportError.invalid("Upload confirmation, camera connection or destination is no longer valid; nothing sent.")
        }
        attempted = true
        try await CameraBankWriter.upload(draft.preview, identity: identity, saveBaseline: { banks in
            guard !isCancelled() else { throw CameraImportError.invalid("Upload cancelled before the recovery snapshot") }
            let document = try CameraRecipeDocument.make(identity: identity, banks: banks)
            snapshotURL = try backups.save(document, kind: .beforeUpload)
        }) { command in
            // Allow selector restoration after cooperative cancellation. Never
            // submit another recipe write once cancellation is observed.
            if case .write = command, isCancelled() {
                throw CameraImportError.invalid("Upload cancelled; no further recipe settings will be written")
            }
            return try await exchange(command)
        }
    }
}
