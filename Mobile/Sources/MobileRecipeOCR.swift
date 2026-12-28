import Foundation
import ImageIO
import Vision
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import RecipeCore

enum MobileRecipeOCR {
    static let maxImageBytes = 25 * 1024 * 1024

    /// ImageIO applies EXIF orientation while downsampling to cap decoded memory.
    /// Only the user-selected image is read, and Vision never needs a network request.
    static func recognize(_ data: Data) throws -> String {
        guard data.count <= maxImageBytes else { throw LibraryError.invalid("Choose an image smaller than 25 MB.") }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else {
            throw LibraryError.invalid("The selected file is not a readable image.")
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false // Preserve signed numerical settings and unusual film names.
        request.recognitionLanguages = ["en-US"]
        request.customWords = ["Fujifilm", "Velvia", "Provia", "Astia", "Acros", "Eterna", "Reala Ace", "Classic Chrome", "Classic Neg.", "DR100", "DR200", "DR400"]
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        try handler.perform([request])
        return textInVisualRows((request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return (candidate.string, observation.boundingBox)
        })
    }

    /// Vision may return every label in a left column before every value in
    /// the right column. Use geometry, not observation order, to pair a row.
    static func textInVisualRows(_ observations: [(text: String, bounds: CGRect)]) -> String {
        struct Row {
            let anchor: CGRect
            var items: [(text: String, bounds: CGRect)]
        }
        let sorted = observations.filter { !$0.text.isEmpty && $0.bounds.height > 0 }
            .sorted {
                if $0.bounds.midY == $1.bounds.midY { return $0.bounds.minX < $1.bounds.minX }
                return $0.bounds.midY > $1.bounds.midY
            }
        var rows: [Row] = []
        for item in sorted {
            if let last = rows.last {
                let a = last.anchor
                let b = item.bounds
                let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
                let smallerHeight = min(a.height, b.height)
                if smallerHeight > 0, overlap >= smallerHeight * 0.45,
                   abs(a.midY - b.midY) <= max(a.height, b.height) * 0.45 {
                    rows[rows.count - 1].items.append(item)
                    continue
                }
            }
            rows.append(Row(anchor: item.bounds, items: [item]))
        }
        return rows.flatMap { row -> [String] in
            var groups: [String] = []
            var current: [String] = []
            for item in row.items.sorted(by: { $0.bounds.minX < $1.bounds.minX }) {
                if !current.isEmpty, RecipeTextRecognition.startsIndependentNumericField(item.text) {
                    groups.append(current.joined(separator: " "))
                    current = []
                }
                current.append(item.text)
            }
            if !current.isEmpty { groups.append(current.joined(separator: " ")) }
            return groups
        }.joined(separator: "\n")
    }

    static func readFile(_ url: URL) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let size, size <= maxImageBytes else { throw LibraryError.invalid("Choose an image smaller than 25 MB.") }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxImageBytes + 1) ?? Data()
        guard data.count <= maxImageBytes else { throw LibraryError.invalid("Choose an image smaller than 25 MB.") }
        return data
    }
}

struct MobileRecipeOCRView: View {
    @Environment(\.dismiss) private var dismiss
    let onReview: (Recipe) -> Void
    @State private var photo: PhotosPickerItem?
    @FocusState private var textFocused: Bool
    @State private var choosingFile = false
    @State private var text = ""
    @State private var result: RecipeTextRecognition?
    @State private var busy = false
    @State private var error: String?
    @State private var scanTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section("Written recipe") {
                    Text("Choose a screenshot or photo of written settings, or paste recipe text. Recognition runs on this device; the image isn't saved by the app.")
                        .font(.subheadline)
                    PhotosPicker(selection: $photo, matching: .images, photoLibrary: .shared()) {
                        Label("Choose from Photos", systemImage: "photo")
                    }
                    Button("Choose image from Files", systemImage: "folder") { choosingFile = true }
                    if busy {
                        ProgressView("Recognizing text…")
                        Button("Cancel recognition", role: .cancel) { cancelScan() }
                    }
                }.mobileCard()
                Section("Recognized text — check and edit") {
                    TextEditor(text: $text)
                        .frame(minHeight: 180)
                        .accessibilityIdentifier("recipe-ocr-text")
                        .autocorrectionDisabled()
                        .focused($textFocused)
                        .disabled(busy)
                    Button("Review text", systemImage: "text.magnifyingglass") {
                        textFocused = false
                        result = RecipeTextRecognition.parse(text)
                    }.mobileRoseAction().disabled(busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("recipe-ocr-review")
                }.mobileCard()
                if let result {
                    Section("Recognized settings (\(result.values.count))") {
                        ForEach(RecipeParameter.all) { spec in
                            if let value = result.values[spec.id] {
                                LabeledContent(spec.label, value: value.displayText)
                            }
                        }
                        if result.values.isEmpty { Text("No settings recognized.").foregroundStyle(.secondary) }
                    }.mobileCard()
                    if !result.warnings.isEmpty {
                        Section("Needs your review") {
                            ForEach(Array(result.warnings.enumerated()), id: \.offset) { _, warning in
                                Text(warning).foregroundStyle(.orange)
                            }
                        }.mobileCard()
                    }
                    Section {
                        Text("Check every value against the original. Unrecognized settings remain blank. Choose a name and attribution in the editor; nothing is saved automatically.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Open editable recipe", systemImage: "square.and.pencil") {
                            onReview(result.draft)
                        }.disabled(result.values.isEmpty || busy)
                            .accessibilityIdentifier("recipe-ocr-edit")
                    }.mobileCard()
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .mobilePage()
            .navigationTitle("Import from screenshot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of: text) { _, _ in result = nil }
            .onChange(of: photo) { _, newItem in
                guard let item = newItem else { return }
                photo = nil
                startScan {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw LibraryError.invalid("Could not load the selected photo.")
                    }
                    return data
                }
            }
            .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.image]) { selection in
                do {
                    let url = try selection.get()
                    startScan {
                        try await Task.detached(priority: .userInitiated) { try MobileRecipeOCR.readFile(url) }.value
                    }
                } catch { self.error = error.localizedDescription }
            }
            .onDisappear { cancelScan() }
        }
    }

    private func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        busy = false
    }

    private func startScan(_ load: @escaping () async throws -> Data) {
        cancelScan()
        error = nil
        result = nil
        textFocused = false
        busy = true
        scanTask = Task {
            do {
                let data = try await load()
                try Task.checkCancellation()
                let recognized = try await Task.detached(priority: .userInitiated) {
                    try MobileRecipeOCR.recognize(data)
                }.value
                try Task.checkCancellation()
                text = recognized
                result = nil
                if recognized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    error = "No readable text found. Try a clearer screenshot or paste text."
                }
                busy = false
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                busy = false
            }
        }
    }
}
