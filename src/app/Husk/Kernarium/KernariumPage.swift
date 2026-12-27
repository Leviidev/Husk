// SPDX-License-Identifier: GPL-2.0-or-later
import Metal
import SwiftUI

/// Whether the Android 17 system is on this device, and getting it there.
@MainActor
final class KernariumGuest: NSObject, ObservableObject {
    static let shared = KernariumGuest()

    enum State: Equatable {
        case missing
        case downloading(received: Int64)
        case unpacking
        case ready
        case failed(String)
    }

    @Published private(set) var state: State = KernariumRelease.installed ? .ready : .missing

    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    /// What a dropped download needs to carry on from where it stopped.
    private var resumeData: Data?

    /// Why Android 17 cannot run here, or nil when it can.
    static let unavailable: String? = {
        guard HuskKernariumBundled() else { return "This build of Husk was made without the Android 17 runtime." }
        guard #available(iOS 26.0, *) else { return "Android 17 needs iOS 26 or later." }
        guard MTLCreateSystemDefaultDevice()?.supportsFamily(.apple7) == true else {
            return "Android 17 needs an A14 or M1 chip, or later."
        }
        return nil
    }()

    /// The system may have been put in place, or deleted in Files, since.
    func refresh() {
        switch state {
        case .missing, .ready: state = KernariumRelease.installed ? .ready : .missing
        default: break
        }
    }

    func download() {
        guard task == nil, state != .unpacking else { return }
        let free = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let free, free < KernariumRelease.bytesNeeded {
            let format = { (n: Int64) in ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
            state = .failed("Android 17 needs \(format(KernariumRelease.bytesNeeded)) free, and this device has \(format(free)).")
            return
        }
        HuskLog.log("kernarium", resumeData == nil ? "downloading \(KernariumRelease.name)" : "carrying on with the download")
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        let task = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: KernariumRelease.archive)
        resumeData = nil
        self.session = session
        self.task = task
        state = .downloading(received: 0)
        task.resume()
    }

    func cancel() {
        session?.invalidateAndCancel()
        ended()
        state = .missing
    }

    /// Android's system, and everything installed or saved in it.
    func delete() {
        do {
            try FileManager.default.removeItem(at: KernariumRelease.root)
            HuskLog.log("kernarium", "deleted Android 17 and its data")
        } catch {
            HuskLog.log("kernarium", "could not delete Android 17: \(error)")
        }
        state = KernariumRelease.installed ? .ready : .missing
    }

    private func ended() {
        session?.finishTasksAndInvalidate()
        session = nil
        task = nil
    }

    private func unpack(_ archive: URL) {
        ended()
        state = .unpacking
        Task.detached(priority: .userInitiated) {
            var failure: String?
            do {
                try KernariumRelease.unpack(archive, to: KernariumRelease.directory)
                var root = KernariumRelease.root
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? root.setResourceValues(values)
            } catch {
                failure = error.localizedDescription
            }
            try? FileManager.default.removeItem(at: archive)
            HuskLog.log("kernarium", failure.map { "unpacking failed: \($0)" } ?? "Android 17 is in place")
            await self.unpacked(failure)
        }
    }

    private func unpacked(_ failure: String?) {
        state = failure.map { .failed($0) } ?? .ready
    }

    private func failed(_ message: String, resumeData: Data?) {
        ended()
        self.resumeData = resumeData
        HuskLog.log("kernarium", "download failed: \(message)")
        state = .failed(message)
    }
}

extension KernariumGuest: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        Task { @MainActor in
            if downloadTask === self.task { self.state = .downloading(received: totalBytesWritten) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        // iOS deletes `location` when this returns.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("kernarium-release.tar.gz")
        var failure = (200...299).contains(status) ? nil : "The download server answered \(status)."
        if failure == nil {
            do {
                try? FileManager.default.removeItem(at: kept)
                try FileManager.default.moveItem(at: location, to: kept)
            } catch {
                failure = error.localizedDescription
            }
        }
        let message = failure
        Task { @MainActor in
            guard downloadTask === self.task else { return }
            if let message { self.failed(message, resumeData: nil) } else { self.unpack(kept) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        Task { @MainActor in
            if task === self.task { self.failed(error.localizedDescription, resumeData: resume) }
        }
    }
}

/// Settings > Android 17: download it, start it, or remove it.
struct KernariumPage: View {
    @ObservedObject private var guest = KernariumGuest.shared
    @ObservedObject private var router = Router.shared
    @State private var running = false
    @State private var confirmDelete = false
    @State private var confirmQuit = false

    var body: some View {
        HuskForm {
            Section {
                if let why = KernariumGuest.unavailable {
                    Text(why).foregroundStyle(.secondary)
                } else {
                    controls
                }
            } footer: {
                Text("Android 17 on a real Linux kernel, separate from the translation layer and the Android emulator. It does not "
                   + "need JIT, and the two do not fit together: with JIT on, Husk has to be closed and opened again to start Android 17, "
                   + "and again to play a game that needs JIT. "
                   + "The first start takes about a minute. To leave, power Android off, or close Husk. "
                   + "Apps that ask Google to check the device will refuse to run.")
            }

            if guest.state == .ready {
                Section {
                    Button("Delete Android 17", role: .destructive) { confirmDelete = true }
                        .disabled(KernariumRun.started)
                } footer: {
                    Text("Removes Android 17 and every app and file in it.")
                }
            }

            Section {
                NavigationLink { AndroidSystemPage() } label: { Label("Android Emulator (Experimental)", systemImage: "cpu") }
            } footer: {
                Text("The older, fully emulated Android. It is slower, needs JIT and has its own apps and files.")
            }

            Section {
                Link(destination: URL(string: "https://github.com/imxieyi/Kernarium")!) {
                    Label("Kernarium by imxieyi", systemImage: "safari")
                }
            } footer: {
                Text("The runtime and the Android system are Kernarium and Andarium, free software under GPL-2.0-or-later.")
            }
        }
        .huskForm()
        .navigationTitle("Android 17")
        .onAppear { guest.refresh() }
        .confirmationDialog("Delete Android 17?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { guest.delete() }
        } message: {
            Text("Every app and file in it is deleted too.")
        }
        .confirmationDialog("Close Husk?", isPresented: $confirmQuit, titleVisibility: .visible) {
            Button("Close Husk") {
                KernariumRun.startNextLaunch()
                CrashReport.gameEnded()
                HuskLog.flushNow()
                exit(0)
            }
        } message: {
            Text("JIT or a game is using the memory Android 17 needs. Husk closes; open it again and Android 17 starts by itself.")
        }
        .fullScreenCover(isPresented: $running) { KernariumScreen { running = false } }
    }

    @ViewBuilder
    private var controls: some View {
        switch guest.state {
        case .missing:
            Button { guest.download() } label: { Label("Download Android 17 (1.1 GB)", systemImage: "arrow.down.circle") }
        case .downloading(let received):
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: min(Double(received) / Double(KernariumRelease.archiveBytes), 1))
                Text("\(bytes(received)) of \(bytes(KernariumRelease.archiveBytes)). Keep Husk open.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Cancel Download", role: .destructive) { guest.cancel() }
        case .unpacking:
            HStack(spacing: 10) { ProgressView(); Text("Checking and unpacking…").foregroundStyle(.secondary) }
        case .failed(let message):
            Text(message).foregroundStyle(.secondary)
            Button { guest.download() } label: { Label("Try Again", systemImage: "arrow.clockwise") }
        case .ready:
            if KernariumRun.needsRelaunch {
                Text("Close Husk and open it again to start Android 17.").foregroundStyle(.secondary)
            } else if router.androidStarted {
                Text("The Android emulator is running, and there is not enough memory for both. Close Husk and open it again to "
                   + "start Android 17.").foregroundStyle(.secondary)
            } else {
                Button { if HuskKernariumHasRoom() { running = true } else { confirmQuit = true } } label: {
                    Label("Start Android 17", systemImage: "power")
                }
            }
        }
    }

    private func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
}
