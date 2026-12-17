import SwiftUI
import AppKit
import RecipeCore
import RecipeCameraTransport

@MainActor
final class UploadController: ObservableObject {
    let recipe: Recipe
    @Published var target: UInt16 = 0
    @Published var backupReady = false
    @Published var stillSlot = false
    @Published private(set) var busy = false
    @Published private(set) var prepared: PreparedCameraUpload?
    @Published private(set) var status = "Choose a destination and review the camera settings before uploading."
    @Published private(set) var error: String?
    @Published private(set) var snapshotURL: URL?
    private let camera: CameraUpload
    private let busyChanged: (Bool) -> Void
    private let canBegin: () -> Bool
    private let backups: RecipeBackupStore
    init(recipe: Recipe, backups: RecipeBackupStore, connection: CameraConnection, canBegin: @escaping () -> Bool, busyChanged: @escaping (Bool) -> Void) {
        self.recipe = recipe; self.backups = backups; self.canBegin = canBegin; self.busyChanged = busyChanged
        camera = CameraUpload(connection: connection)
    }
    var ready: Bool { backupReady && stillSlot && (1...4).contains(target) && !busy && canBegin() }
    func invalidatePreview() { prepared = nil; error = nil }
    private func setBusy(_ value: Bool) { busy = value; busyChanged(value) }
    func preview() {
        guard ready else { return }
        prepared = nil; error = nil; status = "Reading C1–C4 for the destination preview…"
        setBusy(true)
        camera.preview(recipe:recipe,target:target) { [self] result in
            setBusy(false)
            switch result {
            case .success(let preview):
                prepared = preview
                status = preview.preview.changes.isEmpty ? "The destination already matches these settings. No upload is needed." : "Review the changes below. Unspecified and unrelated settings will be checked for changes."
            case .failure(let failure): error = failure.localizedDescription; status = "Preview stopped. No recipe settings were written."
            }
        }
    }
    func upload() {
        guard ready, let prepared, !prepared.preview.changes.isEmpty else { return }
        let snapshot = backups.newURL(kind: .beforeUpload)
        error = nil; status = "Checking the preview, saving a snapshot and uploading to C\(target)…"
        setBusy(true)
        camera.upload(prepared,snapshotURL:snapshot) { [self] result in
            setBusy(false); self.prepared = nil
            if FileManager.default.fileExists(atPath:snapshot.path) { snapshotURL = snapshot }
            switch result {
            case .success:
                status = "C\(target) values verified. Other catalogued bank properties matched, the original edit selector was restored and the session closed. Check the camera menus and verify persistence after a power cycle."
            case .failure(let failure):
                error = failure.localizedDescription
                status = "Upload was not confirmed. The destination may be partially changed. Inspect the camera before retrying."
            }
        }
    }
}

struct UploadRecipeView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library: LibraryModel
    @StateObject private var upload: UploadController
    @State private var confirmWrite = false
    init(recipe: Recipe, library: LibraryModel) {
        self.library = library
        _upload = StateObject(wrappedValue: UploadController(recipe:recipe, backups: library.backups, connection: library.cameraConnection,
            canBegin: { library.canEdit },
            busyChanged: { library.isUploading = $0 }))
    }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            RecipeHeading(title: "Upload to camera", subtitle: upload.recipe.name, symbol: "arrow.up.to.line")
            Text("Experimental · X-M5 firmware 1.30. Shared writer and session handoff tested; full app upload remains experimental.")
                .font(.caption).foregroundStyle(RecipeTheme.muted)
            Picker("Destination",selection:$upload.target) {
                Text("Choose slot…").tag(UInt16(0))
                ForEach(1...4,id:\.self) { slot in Text("C\(slot)").tag(UInt16(slot)) }
            }.disabled(upload.busy)
                .onChange(of:upload.target) { upload.stillSlot = false; upload.invalidatePreview() }
            Toggle("I have an untouched official settings backup for this camera and know how to restore it.",isOn:$upload.backupReady)
                .tint(RecipeTheme.teal)
                .disabled(upload.busy)
            Toggle("I checked that the destination is a JPEG still-photo slot and may be overwritten.",isOn:$upload.stillSlot)
                .tint(RecipeTheme.teal)
                .disabled(upload.busy)
            Text("The app temporarily selects edit banks. It saves a local property snapshot before writing, stops on errors, and does not automatically roll back a partial upload.")
                .font(.caption).foregroundStyle(RecipeTheme.muted)
            Text("Custom white-balance calibration is not transferred. A recipe snapshot is not a full camera backup.")
                .font(.caption).foregroundStyle(RecipeTheme.muted)
            Button("Read destination preview") { upload.preview() }.buttonStyle(RecipePrimaryButtonStyle()).disabled(!upload.ready)
            if let prepared = upload.prepared {
                Text("C\(prepared.preview.target): \(prepared.preview.existingName.isEmpty ? "Unnamed" : prepared.preview.existingName) → \(prepared.preview.incomingName)")
                    .font(.headline)
                ScrollView {
                    Grid(alignment:.leading,horizontalSpacing:22,verticalSpacing:8) {
                        GridRow { Text("Setting").bold(); Text("Current").bold(); Text("Incoming").bold() }
                        ForEach(prepared.preview.changes) { change in
                            GridRow { Text(change.label); Text(change.before); Text(change.after) }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(minHeight:100,maxHeight:240)
                if prepared.preview.changes.contains(where: { $0.property == .grain && $0.after.hasPrefix("Off") }) {
                    Text("To preserve grain size while turning grain Off, the camera briefly receives Weak/Small or Strong/Large, then Off.")
                        .font(.caption).foregroundStyle(RecipeTheme.muted)
                }
            }
            Text(upload.status).font(.callout).textSelection(.enabled)
            if let error = upload.error { Text(error).foregroundStyle(RecipeTheme.error).textSelection(.enabled) }
            if let snapshot = upload.snapshotURL {
                Button("Show saved snapshot") { NSWorkspace.shared.activateFileViewerSelecting([snapshot]) }
            }
            HStack {
                if upload.busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Done") { dismiss() }.disabled(upload.busy)
                Button(upload.target == 0 ? "Upload to camera" : "Upload to C\(upload.target)") { confirmWrite = true }
                    .buttonStyle(RecipePrimaryButtonStyle())
                    .disabled(!upload.ready || upload.prepared == nil || upload.prepared?.preview.changes.isEmpty == true)
                    .confirmationDialog("Overwrite C\(upload.target) with \(upload.recipe.name)?",isPresented:$confirmWrite,titleVisibility:.visible) {
                        Button("Overwrite C\(upload.target)",role:.destructive) { upload.upload() }
                    } message: {
                        Text("This changes the camera's stored recipe name and listed settings. Keep the camera powered on and connected until the result is shown.")
                    }
            }
        }.padding(24).frame(width:740).recipeSurface()
            .interactiveDismissDisabled(upload.busy)
    }
}
