import SwiftUI
import UniformTypeIdentifiers
import UIKit

@main
struct Theft4StageApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

struct ContentView: View {
    @State private var iso: URL?
    @State private var tu: URL?
    @State private var picking = 0
    @State private var status = "Pick your GTA IV Xbox 360 ISO, then TU8 package."
    @State private var running = false
    @State private var progressValue: Double = 0
    @State private var outputGame: URL?
    @State private var timer: Timer?

    var body: some View {
        VStack(spacing: 18) {
            Text("Theft4 Stage").font(.largeTitle).bold()
            Text("Extract ISO + TU8 on iPhone").foregroundStyle(.secondary)
            Button(iso?.lastPathComponent ?? "1. Pick ISO file") { picking = 1 }
                .buttonStyle(.borderedProminent)
            Button(tu?.lastPathComponent ?? "2. Pick TU8 file") { picking = 2 }
                .buttonStyle(.borderedProminent)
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
            Spacer()
            Text("Keep app open, charger on. USA Xbox 360 version + TU8 only.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .fileImporter(isPresented: Binding(get: { picking > 0 },
                                           set: { if !$0 { picking = 0 } }),
                      allowedContentTypes: [.data]) { result in
            if case .success(let url) = result {
                if picking == 1 { iso = url } else { tu = url }
            }
            picking = 0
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
                    status = "FAILED: \(message.isEmpty ? "unknown error" : message)"
                }
            }
        }
    }
}
