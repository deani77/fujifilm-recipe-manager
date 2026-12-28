import Foundation
import SwiftUI
@preconcurrency import ImageCaptureCore
import RecipeCore

/// First USB feasibility step: discovery only. No camera sessions, PTP
/// operations, file enumeration, Bluetooth, network, or recipe writes.
struct MobileUSBDeviceSummary: Equatable, Identifiable {
    let id: String
    let name: String
    let vendor: Int
    let product: Int
    let ptpCapable: Bool

    static func accepts(isCamera: Bool, vendor: Int, transport: String?) -> Bool {
        isCamera && vendor == 0x04CB && transport == ICDeviceTransport.transportTypeUSB.rawValue
    }
}

/// A single browser is retained while the connection sheet is open. The driver
/// also makes the real coordinator lifecycle testable without attached hardware.
@MainActor
protocol MobileUSBBrowserDriver: AnyObject {
    var native: ICDeviceBrowser? { get }
    var devices: [ICDevice] { get }
    var isBrowsing: Bool { get }
    func authorize(_ completion: @escaping (Bool) -> Void)
    func start()
    func stop()
}

@MainActor
private final class ImageCaptureBrowserDriver: MobileUSBBrowserDriver {
    private let browser = ICDeviceBrowser()
    var native: ICDeviceBrowser? { browser }
    var devices: [ICDevice] { browser.devices ?? [] }
    var isBrowsing: Bool { browser.isBrowsing }
    init(delegate: ICDeviceBrowserDelegate) {
        browser.delegate = delegate
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
    }
    func authorize(_ completion: @escaping (Bool) -> Void) {
        browser.requestControlAuthorization { authorization in
            Task { @MainActor in completion(authorization == .authorized) }
        }
    }
    func start() { browser.start() }
    func stop() { browser.delegate = nil; browser.stop() }
}

@MainActor
final class MobileUSBDiscovery: NSObject, ObservableObject, ICDeviceBrowserDelegate {
    @Published private(set) var devices: [MobileUSBDeviceSummary] = []
    @Published private(set) var status = "Connect your Fujifilm camera using a USB data cable. Then tap Scan USB."
    @Published private(set) var scanning = false
    @Published private(set) var identity: CameraIdentity?
    private var browser: (any MobileUSBBrowserDriver)?
    private let makeBrowser: (ICDeviceBrowserDelegate) -> any MobileUSBBrowserDriver
    private let discoveryDelay: Duration
    private let reuseDelay: Duration
    private var closeRequested = false
    init(makeBrowser: ((ICDeviceBrowserDelegate) -> any MobileUSBBrowserDriver)? = nil,
         discoveryDelay: Duration = .seconds(15), reuseDelay: Duration = .seconds(1)) {
        self.makeBrowser = makeBrowser ?? { ImageCaptureBrowserDriver(delegate: $0) }
        self.discoveryDelay = discoveryDelay
        self.reuseDelay = reuseDelay
        super.init()
    }
    private var cameraObjects: [ObjectIdentifier: ICCameraDevice] = [:]
    private var activeCameraID: ObjectIdentifier?
    private var identityOperation: MobileCameraIdentity?
    private var backupOperation: MobileCameraBackup?
    private enum Mode { case discovery, identity, backup }
    private var mode: Mode = .discovery
    @Published private(set) var backupDocument: RecipeDocument?
    @Published private(set) var uploadBaseline: MobileUploadBaseline?
    @Published private(set) var backupSaved = false
    @Published private(set) var backupSaving = false
    var hasUnsavedBackup: Bool { backupDocument != nil && !backupSaved }
    @Published private(set) var retryBlocked = false
    private var generation = UUID()
    private var timer: Task<Void, Never>?
    private var objects: [ObjectIdentifier: MobileUSBDeviceSummary] = [:]

    func start() { start(mode: .discovery) }
    func startIdentity() { start(mode: .identity) }
    func startBackup() { start(mode: .backup) }

    private func start(mode: Mode) {
        guard !scanning, !retryBlocked, !hasUnsavedBackup,
              identityOperation == nil, backupOperation == nil, !closeRequested else { return }
        identity = nil; backupDocument = nil; backupSaved = false; uploadBaseline = nil
        scanning = true; self.mode = mode
        let token = UUID(); generation = token
        // Reuse the already-running browser. Stopping ImageCaptureCore browsing
        // releases device instances and can prevent the attached iPad camera
        // from being enumerated on the next newly constructed browser.
        if let b = browser, b.isBrowsing {
            refreshDevices(from: b)
            status = "Checking the current Fujifilm USB connection…"
            scheduleDiscovery(using: b, token: token,
                              delay: cameraObjects.isEmpty ? discoveryDelay : reuseDelay)
            return
        }
        stopBrowser()
        status = "Requesting access to an external camera…"
        let b = makeBrowser(self); browser = b
        b.authorize { [weak self, weak b] authorized in
            guard let self, let b, self.browser === b, self.generation == token else { return }
            guard authorized else {
                self.finish("External camera access not allowed. Check iOS Settings for Fuji Recipes.", releaseBrowser: true); return
            }
            self.status = "Looking for a Fujifilm USB camera…"
            b.start()
            self.scheduleDiscovery(using: b, token: token, delay: self.discoveryDelay)
        }
    }

    private func scheduleDiscovery(using b: any MobileUSBBrowserDriver, token: UUID, delay: Duration) {
        timer?.cancel()
        timer = Task { [weak self, weak b] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, let b, self.browser === b, self.generation == token else { return }
            self.timer = nil
            guard b.isBrowsing else {
                self.finish("USB browsing stopped unexpectedly. Nothing sent. Reconnect and scan again.", releaseBrowser: true); return
            }
            // Authoritative snapshot from the still-live browser, not an old
            // scan result. Revalidate session and protocol at command time.
            self.refreshDevices(from: b)
            if self.mode != .discovery { self.readDetectedCamera() }
            else {
                self.finish(self.devices.isEmpty ? "No Fujifilm USB camera detected. Check the data cable, camera power and USB mode." : "Scan complete. Camera detected; connection kept open for identity or backup.")
            }
        }
    }

    func stop() {
        uploadBaseline = nil
        if let backup = backupOperation {
            closeRequested = true
            status = "Cancelling backup; restoring the original slot if the connection is available…"
            backup.cancel()
        } else if let operation = identityOperation {
            closeRequested = true
            status = "Cancelling identity test; waiting for session closure…"
            operation.cancel()
        } else if scanning || (backupDocument == nil && identity == nil && !retryBlocked) {
            finish("Scan stopped. No camera commands were sent.", releaseBrowser: true)
        } else {
            // Preserve backup/identity outcome but release the browser when the
            // sheet disappears, including when the app enters the background.
            stopBrowser()
        }
    }

    private func refreshDevices(from b: any MobileUSBBrowserDriver) {
        var fresh: [ObjectIdentifier: ICCameraDevice] = [:]
        var summaries: [ObjectIdentifier: MobileUSBDeviceSummary] = [:]
        for case let camera as ICCameraDevice in b.devices where
            MobileUSBDeviceSummary.accepts(isCamera: true, vendor: Int(camera.usbVendorID), transport: camera.transportType) {
            let key = ObjectIdentifier(camera)
            fresh[key] = camera
            summaries[key] = MobileUSBDeviceSummary(id: objects[key]?.id ?? UUID().uuidString,
                name: camera.name ?? "Fujifilm USB camera", vendor: Int(camera.usbVendorID),
                product: Int(camera.usbProductID),
                ptpCapable: camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanAcceptPTPCommands.rawValue))
        }
        cameraObjects = fresh; objects = summaries
        devices = summaries.values.sorted { $0.name < $1.name }
    }

    private func readDetectedCamera() {
        // Restrict this first identity test to the physical X-M5 USB mode that
        // Deen just verified. Multiple devices or missing PTP capability fail closed.
        guard cameraObjects.count == 1, let camera = cameraObjects.values.first,
              camera.usbProductID == 0x030C,
              camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanAcceptPTPCommands.rawValue),
              !camera.hasOpenSession else {
            let reason: String
            if cameraObjects.isEmpty { reason = "No live Fujifilm USB camera detected." }
            else if cameraObjects.count != 1 { reason = "Multiple Fujifilm USB cameras detected." }
            else if cameraObjects.values.first?.hasOpenSession == true { reason = "Camera already has an open session." }
            else { reason = "Camera is not the supported X-M5 USB 04CB:030C with PTP." }
            finish("\(reason) Nothing sent."); return
        }
        activeCameraID = ObjectIdentifier(camera)
        if mode == .backup { beginBackup(transport: FixedUSBBackupTransport(camera)) }
        else { beginIdentity(transport: FixedUSBIdentityTransport(camera)) }
    }

    // The app-scoped discovery coordinator owns the operation even when its
    // sheet is dismissed. The transport has only one fixed identity command.
    func beginIdentity(transport: MobileIdentityTransport) {
        guard identityOperation == nil, backupOperation == nil, !retryBlocked else { return }
        scanning = true; mode = .identity
        status = "Reading camera identity (GetDeviceInfo only)…"
        let token = generation
        let operation = MobileCameraIdentity(transport: transport) { [weak self] result in
            guard let self, self.generation == token else { return }
            self.identityOperation = nil
            switch result {
            case .success(let value):
                self.identity = value
                self.finish("Camera identity read successfully; session closed. No recipe settings changed.")
            case .failure(let error):
                let message = error.localizedDescription
                if message.lowercased().contains("closure unconfirmed") { self.retryBlocked = true }
                self.finish(message)
            }
        }
        identityOperation = operation
        operation.start()
    }

    func beginBackup(transport: MobileBackupTransport) {
        guard identityOperation == nil, backupOperation == nil, !retryBlocked else { return }
        scanning = true; mode = .backup; backupDocument = nil; backupSaved = false; uploadBaseline = nil
        status = "Reading C1–C4. Keep your phone awake and camera connected…"
        let token = generation
        let operation = MobileCameraBackup(transport: transport) { [weak self] result in
            guard let self, self.generation == token else { return }
            self.backupOperation = nil
            switch result {
            case .success(let result):
                self.backupDocument = result.document
                if !self.closeRequested {
                    self.uploadBaseline = try? MobileUploadBaseline(identity: result.identity, banks: result.banks, connection: UUID())
                }
                self.finish("Four slots read; original selector restored and session closed. Review the backup before saving.")
            case .failure(let error):
                let message = error.localizedDescription
                if message.uppercased().contains("UNCONFIRMED") { self.retryBlocked = true }
                self.backupDocument = nil
                self.finish(message)
            }
        }
        backupOperation = operation
        operation.start()
    }

    func saveBackup(to store: RecipeBackupStore) {
        guard let document = backupDocument, document.recipes.count == 4, !backupSaved, !backupSaving, !scanning else { return }
        backupSaving = true; defer { backupSaving = false }
        do {
            _ = try store.save(document, kind: .download)
            backupSaved = true
            status = "C1–C4 backup saved in Backups. Your existing library was not changed."
        } catch { status = "Could not save the camera backup: \(error.localizedDescription)" }
    }

    func discardPreview() {
        guard !scanning, hasUnsavedBackup else { return }
        backupDocument = nil; uploadBaseline = nil
        status = "Unsaved backup preview discarded. Camera and library unchanged."
    }

    private func finish(_ message: String, releaseBrowser: Bool = false) {
        generation = UUID(); timer?.cancel(); timer = nil
        scanning = false; activeCameraID = nil; mode = .discovery
        if releaseBrowser || closeRequested || retryBlocked { stopBrowser() }
        closeRequested = false
        status = message
    }

    private func stopBrowser() {
        let old = browser
        browser = nil // Reject queued callbacks before stopping the native browser.
        old?.stop()
        objects = [:]; cameraObjects = [:]; devices = []
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let b = self.browser, b.native === browser else { return }
            self.refreshDevices(from: b)
            if self.scanning, self.identityOperation == nil, self.backupOperation == nil, !self.devices.isEmpty {
                self.status = "Fujifilm USB camera detected. No camera commands sent yet."
            }
        }
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let b = self.browser, b.native === browser else { return }
            self.refreshDevices(from: b)
            self.uploadBaseline = nil
            if self.activeCameraID == ObjectIdentifier(device) {
                if let backup = self.backupOperation { backup.disconnected(); return }
                if let operation = self.identityOperation { operation.cancel(); return }
            }
            if self.backupOperation != nil || self.identityOperation != nil || self.retryBlocked { return }
            if self.scanning {
                self.status = self.devices.isEmpty ? "Camera disconnected; scanning for USB devices…" : "Fujifilm USB camera detected."
            } else if self.devices.isEmpty && self.backupDocument == nil {
                self.identity = nil
                self.status = "Camera disconnected. Reconnect and scan USB."
            }
        }
    }
}

struct MobileUSBDiscoveryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @ObservedObject var probe: MobileUSBDiscovery
    let library: MobileLibrary
    @State private var confirmBackup = false

    var body: some View {
        NavigationStack {
            Form {
                Section("USB connection test") {
                    Text("Use a USB data cable. Turn on your X-M5 and select USB RAW CONV./BACKUP RESTORE. Scan USB detects the camera. Read identity sends only GetDeviceInfo to show its model and firmware. The backup reads C1–C4 by temporarily selecting each slot. No recipe values are written.")
                        .font(.subheadline)
                    Button("Scan USB", systemImage: "cable.connector") { probe.start() }
                        .disabled(probe.scanning || probe.retryBlocked || probe.hasUnsavedBackup).accessibilityIdentifier("start-usb-discovery")
                    Button("Read camera identity", systemImage: "camera.aperture") { probe.startIdentity() }
                        .disabled(probe.scanning || probe.retryBlocked || probe.hasUnsavedBackup).accessibilityIdentifier("read-usb-identity")
                    if probe.backupDocument == nil {
                        Button("Backup C1–C4", systemImage: "square.and.arrow.down") { confirmBackup = true }
                            .mobileRoseAction().disabled(probe.scanning || probe.retryBlocked).accessibilityIdentifier("backup-usb-banks")
                    }
                    if probe.scanning {
                        ProgressView()
                        Button("Cancel test", role: .cancel) { probe.stop() }
                    }
                    Text(probe.status).accessibilityIdentifier("usb-discovery-status")
                }.mobileCard()
                if !probe.devices.isEmpty {
                    Section("Detected USB camera(s)") {
                        ForEach(probe.devices) { device in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(device.name).font(.headline)
                                Text(String(format: "USB %04X:%04X", device.vendor, device.product)).font(.caption)
                                Text(device.ptpCapable ? "PTP advertised" : "PTP not advertised").font(.caption)
                            }
                        }
                    }.mobileCard()
                }
                if let identity = probe.identity {
                    Section("Camera identity") {
                        LabeledContent("Manufacturer", value: identity.manufacturer)
                        LabeledContent("Model", value: identity.model)
                        LabeledContent("Firmware", value: identity.firmware)
                        LabeledContent("Advertised properties", value: String(identity.advertisedPropertyCount))
                    }.mobileCard()
                }
                if let document = probe.backupDocument {
                    Section("C1–C4 backup preview") {
                        ForEach(Array(document.recipes.enumerated()), id: \.offset) { index, recipe in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("C\(index + 1) · \(recipe.name)").font(.headline)
                                Text("\(recipe.parameters.count) mapped values; raw camera values retained").font(.caption)
                            }
                        }
                        Text("This is a recipe backup, not a complete camera backup. Compare the mapped settings against the camera menus.").font(.caption)
                        Button(probe.backupSaved ? "Backup saved" : "Save backup to phone", systemImage: "tray.and.arrow.down") { probe.saveBackup(to: library.backups) }
                            .mobileRoseAction().disabled(probe.backupSaved || probe.backupSaving).accessibilityIdentifier("save-camera-backup")
                        if probe.hasUnsavedBackup { Button("Discard preview", role: .destructive) { probe.discardPreview() } }
                    }.mobileCard()
                }
                if probe.backupSaved, let baseline = probe.uploadBaseline, !probe.scanning, !probe.retryBlocked {
                    MobileUploadPreviewSection(baseline: baseline, recipes: library.document.recipes)
                        .id(baseline.connection)
                }
                Section {
                    Text("Upload preview only. Recipe writes to the camera remain disabled until physical validation.")
                        .foregroundStyle(.secondary).font(.caption)
                }.mobileCard()
            }
            .mobilePage()
            .alert("Read C1–C4 from camera?", isPresented: $confirmBackup) {
                Button("Read and restore original slot") { probe.startBackup() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Keep the app open and cable connected. The camera temporarily selects each C1–C4 slot and restores the original. No recipe values are written. A disconnect may leave the selected slot changed.") }
            .navigationTitle("Camera connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { probe.stop(); dismiss() } } }
            .onDisappear { probe.stop() }
            .onChange(of: phase) { _, value in if value == .background { probe.stop() } }
        }
    }
}
