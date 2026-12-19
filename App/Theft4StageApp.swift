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
    var kind: String // "iso" or "tu"
    var onPick: (URL) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onCancel: onCancel) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // No .item: including it makes Files treat taps as browse/preview.
        var types: [UTType]
        if kind == "iso" {
            types = [.diskImage, .data]
            for ext in ["iso", "img"] {
                if let t = UTType(filenameExtension: ext) { types.append(t) }
            }
            if let t = UTType("public.iso-image") { types.append(t) }
        } else {
            types = [.zip, .archive, .data]
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: kind == "tu")
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var onPick: (URL) -> Void
        var onCancel: () -> Void
        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick; self.onCancel = onCancel
        }
        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { onPick(url) } else { onCancel() }
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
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
    @State private var folderReady = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text("Theft4 Stage v7").font(.largeTitle).bold()
                Text("Extract ISO + TU8 on iPhone").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 6) {
                    Text(folderReady ? "✅ Step 1 done: folder created" : "Step 1: creating folder…").bold()
                    Text("Step 2: Open Files → On My iPhone → Theft4Stage")
                    Text("Step 3: Move/copy your ISO + TU8 zip into that folder")
                    Text("Step 4: Come back here, tap Check folder")
                    Text("Step 5: Tap Extract / Stage")
                }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                 .padding().background(Color.secondary.opacity(0.12)).cornerRadius(12)
                Button("Check folder / Auto-find ISO + TU8") { ensureFolder(); scanDocuments() }
                    .buttonStyle(.borderedProminent)
                Text("No picker needed: in Files, copy ISO + TU8 zip into On My iPhone → Theft4Stage, then tap Auto-find.")
                    .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)

                Button("1. Pick ISO file") { showISOPicker = true }
                    .buttonStyle(.borderedProminent)
                if let iso { fileLabel(iso, expected: "iso") }

                Button("2. Pick TU8 file") { showTUPicker = true }
                    .buttonStyle(.borderedProminent)
                if let tu { fileLabel(tu, expected: "zip") }
                Text("TU8 cannot be inside this app — it is Rockstar/Microsoft game data, Theft4 itself ships without it. You already downloaded the TU8 zip once (name contains 545407F2 / TU8, in Downloads). Copy that one zip into On My iPhone → Theft4Stage once; Auto-find remembers it. After that you only give the ISO.")
                    .font(.footnote).multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)

                Button(running ? "Working…" : "3. Extract / Stage") { run() }
                    .buttonStyle(.borderedProminent)
                    .disabled(iso == nil || tu == nil || running)
                if running { ProgressView(value: progressValue) }
                Text(status).multilineTextAlignment(.leading).font(.callout).textSelection(.enabled)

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
            DocumentPicker(kind: "iso", onPick: { url in
                iso = url; showISOPicker = false
                status = tu == nil
                    ? "ISO picked ✅ \(url.lastPathComponent). Now TU8: copy your TU8 zip into On My iPhone → Theft4Stage and tap Auto-find, or tap Pick TU8."
                    : "ISO picked ✅ Tap Extract / Stage."
            }, onCancel: { showISOPicker = false })
        }
        .sheet(isPresented: $showTUPicker) {
            DocumentPicker(kind: "tu", onPick: { url in
                tu = url; showTUPicker = false
                saveTUBookmark(url)
                status = "TU8 picked ✅ \(url.lastPathComponent). Tap Extract / Stage."
            }, onCancel: { showTUPicker = false })
        }
        .onOpenURL { url in handleIncoming(url) }
        .onAppear { ensureFolder(); restoreTUBookmark(); scanDocuments() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { ensureFolder(); scanDocuments() }
        }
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
            Text(diagnostics(url)).font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).textSelection(.enabled)
            if url.pathExtension.lowercased() != expected {
                Text("⚠️ Expected a .\(expected) file — check this is the right one.")
                    .font(.footnote).foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
    }

    // v6 diagnostics: exact bytes + first-16-bytes magic, so a screenshot
    // shows what the app actually sees (name alone proved nothing in v5).
    func diagnostics(_ url: URL) -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let bytes = (attrs?[.size] as? NSNumber)?.int64Value
        var magic = "unreadable"
        if let fh = try? FileHandle(forReadingFrom: url) {
            let head = fh.readData(ofLength: 16)
            try? fh.close()
            if !head.isEmpty {
                magic = head.map { String(format: "%02x", $0) }.joined(separator: " ")
            }
        }
        return "ext=.\(url.pathExtension.lowercased()) bytes=\(bytes.map(String.init) ?? "?") magic=\(magic)"
    }

    func fileSize(_ url: URL) -> String? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let bytes = attrs[.size] as? NSNumber else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes.int64Value, countStyle: .file)
    }

    // iOS Files hides an EMPTY app Documents folder. Writing a real file
    // on first launch makes On My iPhone -> Theft4Stage appear.
    func ensureFolder() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? fm.createDirectory(at: docs, withIntermediateDirectories: true)
        let readme = docs.appendingPathComponent("README - put ISO and TU8 here.txt")
        if !fm.fileExists(atPath: readme.path) {
            let text = """
            Theft4Stage folder
            1. Move/copy your GTA IV Xbox 360 ISO into this folder.
            2. Move/copy your TU8 zip (name contains 545407F2 / TU8) into this folder.
            3. Open Theft4Stage app and tap Check folder.
            4. Tap Extract / Stage.
            """
            try? text.write(to: readme, atomically: true, encoding: .utf8)
        }
        let sub = docs.appendingPathComponent("Put ISO and TU8 here")
        try? fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let keep = sub.appendingPathComponent("README.txt")
        if !fm.fileExists(atPath: keep.path) {
            try? "Put ISO + TU8 zip in Theft4Stage folder, then open the app.".write(to: keep, atomically: true, encoding: .utf8)
        }
        folderReady = fm.fileExists(atPath: readme.path)
        if folderReady && iso == nil && tu == nil {
            status = "Folder created ✅ Files → On My iPhone → Theft4Stage. Move ISO + TU8 zip there, come back, tap Check folder."
        }
    }

        func scanDocuments() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var items: [URL] = []
        if let en = FileManager.default.enumerator(at: docs,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]) {
            for case let u as URL in en {
                if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    items.append(u)
                }
            }
        }
        func size(_ u: URL) -> Int { (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        let isos = items.filter { ["iso","img"].contains($0.pathExtension.lowercased()) }
            .sorted { size($0) > size($1) }
        func tuScore(_ u: URL) -> Int {
            let n = u.lastPathComponent.lowercased()
            var sc = 0
            if n.contains("545407f2") { sc += 4 }
            if n.contains("tu8") || n.hasPrefix("tu_") { sc += 3 }
            if u.pathExtension.lowercased() == "zip" { sc += 2 }
            if u.pathExtension.lowercased() == "xexp" { sc += 2 }
            return sc
        }
        let tus = items.filter { tuScore($0) >= 3 && !["iso","img"].contains($0.pathExtension.lowercased()) }
            .sorted { tuScore($0) > tuScore($1) }
        if let first = isos.first { iso = first }
        if let first = tus.first { tu = first }
        if iso != nil && tu != nil {
            status = "Auto-found ISO + TU8 ✅ Tap Extract / Stage."
        } else if iso != nil {
            status = "ISO found ✅ TU8 missing: copy your TU8 zip (545407F2) into Files → On My iPhone → Theft4Stage, then tap Auto-find."
        } else if tu != nil {
            status = "TU8 found ✅ ISO missing: copy ISO into Files → On My iPhone → Theft4Stage (not Theft4 → game), then tap Auto-find."
        } else {
            status = "Nothing found in Theft4Stage folder yet. In Files copy ISO + TU8 zip into On My iPhone → Theft4Stage (not Theft4 → game), then tap Auto-find. Or long-press the file in Files → Share → Theft4Stage."
        }
    }

    // Files → Share / Open in Theft4Stage lands here (Documents/Inbox).
    func handleIncoming(_ url: URL) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dest = docs.appendingPathComponent(url.lastPathComponent)
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if url.path != dest.path {
            try? FileManager.default.removeItem(at: dest)
            try? FileManager.default.copyItem(at: url, to: dest)
        }
        status = "Received \(url.lastPathComponent) ✅ Checking…"
        scanDocuments()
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
            var err = [CChar](repeating: 0, count: 8192)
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
                    status = "FAILED: \(message.isEmpty ? "unknown error" : message)\nISO \(iso.lastPathComponent) [\(diagnostics(iso))]\nTU8 \(tu.lastPathComponent) [\(diagnostics(tu))]"
                }
            }
        }
    }
}
