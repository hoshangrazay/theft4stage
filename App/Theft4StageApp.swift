import SwiftUI
import UniformTypeIdentifiers
import UIKit

@main
struct Theft4StageApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

// Separate document picker (ISO and TU8 each get their own) using
// UIDocumentPickerViewController with broad types so .iso/.zip files are
// selectable in Files instead of opening a preview.
struct DocumentPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = [.item, .data]
        if let iso = UTType(filenameExtension: "iso") { types.append(iso) }
        if let zip = UTType(filenameExtension: "zip") { types.append(zip) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { onPick(url) }
        }
    }
}

struct ContentView: View {
    @State private var iso: URL?
    @State private var tu: URL?
    @State private var showISOPicker = false
    @State private var showTUPicker = false
    @State private var status = "Pick your GTA IV Xbox 360 ISO, then the TU8 zip."
    @State private var running = false
    @State private var progressValue: Double = 0
    @State private var outputGame: URL?
    @State private var timer: Timer?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text("Theft4 Stage").font(.largeTitle).bold()
                Text("Extract ISO + TU8 on iPhone").foregroundStyle(.secondary)
                Button("Auto-find ISO + TU8 in Theft4Stage folder") { scanDocuments() }
                    .buttonStyle(.borderedProminent)
                Text("No picker needed: in Files, copy ISO + TU8 zip into On My iPhone → Theft4Stage, then tap Auto-find.")
                    .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)

                Button("1. Pick ISO file") { showISOPicker = true }
                    .buttonStyle(.borderedProminent)
                if let iso { fileLabel(iso, expected: "iso") }

                Button("2. Pick TU8 file") { showTUPicker = true }
                    .buttonStyle(.borderedProminent)
                if let tu { fileLabel(tu, expected: "zip") }
                Text("TU8 = Title Update 8, the small zip you downloaded (name contains 545407F2 and TU8, usually in Downloads). Pick that zip once — the app remembers it. It cannot be built into the app.")
                    .font(.footnote).multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)

                Button(running ? "Working…" : "3. Extract / Stage") { run() }
                    .buttonStyle(.borderedProminent)
                    .disabled(iso == nil || tu == nil || running)
                if running { ProgressView(value: progressValue) }
                Text(status).multilineTextAlignment(.center).font(.callout)

                if let outputGame {
                    Button("Share game folder") { share(outputGame) }
                        .buttonStyle(.bordered)
                    Text("Or in Files: On My iPhone → Theft4Stage → open the output folder → copy everything inside game into On My iPhone → Theft4 → game. Then open Theft4 → CHECK AGAIN.")
                        .font(.footnote).multilineTextAlignment(.center)
                }
                Text("Keep app open, charger on. USA Xbox 360 version + TU8 only.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
        }
        .sheet(isPresented: $showISOPicker) {
            DocumentPicker { url in
                iso = url
                status = "ISO picked: \(url.lastPathComponent). Now pick TU8 zip."
            }
        }
        .sheet(isPresented: $showTUPicker) {
            DocumentPicker { url in
                tu = url
                saveTUBookmark(url)
                status = "TU8 picked: \(url.lastPathComponent). Tap Extract / Stage."
            }
        }
        .onAppear { restoreTUBookmark(); scanDocuments() }
    }

    @ViewBuilder
    func fileLabel(_ url: URL, expected: String) -> some View {
        let size = fileSize(url)
        VStack(spacing: 2) {
            Text("✅ \(url.lastPathComponent)").font(.callout).bold()
                .multilineTextAlignment(.center)
            if let size {
                Text(size).font(.footnote).foregroundStyle(.secondary)
            }
            if url.pathExtension.lowercased() != expected {
                Text("⚠️ Expected a .\(expected) file — check this is the right one.")
                    .font(.footnote).foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
    }

    func fileSize(_ url: URL) -> String? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let bytes = attrs[.size] as? NSNumber else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes.int64Value, countStyle: .file)
    }

        func scanDocuments() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard let items = try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: [.fileSizeKey]) else { return }
        func size(_ u: URL) -> Int { (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        let isos = items.filter { ["iso","img"].contains($0.pathExtension.lowercased()) }.sorted { size($0) > size($1) }
        let zips = items.filter { $0.pathExtension.lowercased() == "zip" }.sorted { a, b in
            let score = { (u: URL) in (u.lastPathComponent.contains("545407F2") ? 2 : 0) + (u.lastPathComponent.lowercased().contains("tu8") ? 1 : 0) }
            return score(a) > score(b)
        }
        if let first = isos.first { iso = first }
        if let first = zips.first { tu = first }
        if iso != nil && tu != nil { status = "Auto-found ISO + TU8 ✅ Tap Extract / Stage." }
        else if iso != nil { status = "Auto-found ISO ✅ Copy TU8 zip into Theft4Stage folder, tap Auto-find again." }
        else if tu != nil { status = "Auto-found TU8 ✅ Copy ISO into Theft4Stage folder, tap Auto-find again." }
    }
func saveTUBookmark(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if let data = try? url.bookmarkData(options: [],
                                            includingResourceValuesForKeys: nil,
                                            relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: "tu8Bookmark")
        }
    }

    func restoreTUBookmark() {
        guard tu == nil,
              let data = UserDefaults.standard.data(forKey: "tu8Bookmark") else { return }
        var stale = false
        if let url = try? URL(resolvingBookmarkData: data, options: [],
                              relativeTo: nil, bookmarkDataIsStale: &stale),
           FileManager.default.fileExists(atPath: url.path) {
            tu = url
            status = "TU8 remembered: \(url.lastPathComponent). Pick ISO, then Extract."
        }
    }

    func share(_ url: URL) {
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.windows.first?.rootViewController?
            .present(vc, animated: true)
    }

    func run() {
        guard let iso, let tu else { return }
        running = true
        outputGame = nil
        progressValue = 0
        status = "Working… keep app open, charger on. This can take a while."
        UIApplication.shared.isIdleTimerDisabled = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            var copied: UInt64 = 0, total: UInt64 = 0
            theft4_stage_progress(&copied, &total)
            if total > 0 {
                progressValue = Double(copied) / Double(total)
                status = "Staging \(copied / 1_000_000) / \(total / 1_000_000) MB… keep app open"
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let isoAccess = iso.startAccessingSecurityScopedResource()
            let tuAccess = tu.startAccessingSecurityScopedResource()
            defer {
                if isoAccess { iso.stopAccessingSecurityScopedResource() }
                if tuAccess { tu.stopAccessingSecurityScopedResource() }
            }
            let docs = FileManager.default.urls(for: .documentDirectory,
                                                in: .userDomainMask)[0]
            let stamp = Int(Date().timeIntervalSince1970)
            let out = docs.appendingPathComponent("Theft4StageOut-\(stamp)")
            var err = [CChar](repeating: 0, count: 2048)
            let rc = theft4_stage_run(iso.path, tu.path, out.path, &err, Int32(err.count))
            let message = String(cString: err)
            DispatchQueue.main.async {
                timer?.invalidate(); timer = nil
                running = false
                UIApplication.shared.isIdleTimerDisabled = false
                if rc == 0 {
                    progressValue = 1
                    outputGame = out.appendingPathComponent("game")
                    status = "Staging VERIFIED ✅ Copy game folder contents into Theft4 → game."
                } else {
                    status = "FAILED: \(message.isEmpty ? "unknown error" : message) — check ISO is USA Xbox 360 and TU8 zip is correct."
                }
            }
        }
    }
}
