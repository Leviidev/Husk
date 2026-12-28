// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Network
import SwiftUI
import UIKit

/// How Husk gets a debugger attached. See docs/06-built-in-jit.md.
enum JITMethod: String, CaseIterable, Identifiable {
    /// StikDebug when it is installed, then TrollStore, otherwise Built-in StikJIT.
    case automatic
    case stikDebug
    case trollStore
    case jailbreak
    case builtIn

    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .stikDebug: return "StikDebug"
        case .trollStore: return "TrollStore"
        case .jailbreak: return "Jailbreak (Dopamine)"
        case .builtIn: return "Built-in StikJIT"
        }
    }

    var displayTitle: String {
        Bundle.main.localizedString(forKey: title, value: title, table: nil)
    }
}

/// Where Built-in StikJIT's pairing file came from.
enum JITPairingSource: String {
    /// Made by Husk on this device (iOS 27, OnDevicePairing).
    case onDevice
    /// Imported from a file made on a computer.
    case imported
}

/// The RPPairing file Built-in StikJIT authenticates with. Lives in Documents,
/// so it is visible through Finder file sharing -- it is device-sensitive and
/// is only ever sent to Husk's own helper process.
enum JITPairingFileStore {
    static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StikJIT", isDirectory: true)
    }
    static var url: URL { directory.appendingPathComponent("pairingFile.plist") }
    static var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
    private static let sourceKey = "husk.jitPairingSource"

    static var source: JITPairingSource? {
        guard exists else { return nil }
        return UserDefaults.standard.string(forKey: sourceKey).flatMap(JITPairingSource.init(rawValue:)) ?? .imported
    }

    static func data() throws -> Data { try Data(contentsOf: url) }

    static func importFile(from source: URL) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        try store(try Data(contentsOf: source), source: .imported)
    }

    /// Validates an RPPairing plist and makes it the pairing file.
    static func store(_ data: Data, source: JITPairingSource) throws {
        guard !data.isEmpty,
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = plist as? [String: Any],
              let publicKey = dictionary["public_key"] as? Data, publicKey.count == 32,
              let privateKey = dictionary["private_key"] as? Data, privateKey.count == 32,
              let identifier = dictionary["identifier"] as? String, !identifier.isEmpty else {
            throw NSError(domain: "HuskJIT", code: 10,
                          userInfo: [NSLocalizedDescriptionKey:
                            "That is not a remote pairing file. Make one with the StikDebug pairing-file guide and try again."])
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        UserDefaults.standard.set(source.rawValue, forKey: sourceKey)
    }
}

@MainActor
final class JITCoordinator: ObservableObject {
    static let shared = JITCoordinator()

    /// Why the built-in helper could not reach this device, read from its error.
    enum ConnectionProblem: Equatable {
        /// Nothing answered at LocalDevVPN's address: the VPN is off or not routing.
        case vpn
        /// The device closed the connection, usually because it no longer accepts
        /// this pairing (every new pairing replaces the last).
        case pairing

        init?(helperMessage: String) {
            let text = helperMessage.lowercased()
            let has = { (needles: [String]) in needles.contains(where: text.contains) }
            if has(["connectionreset", "connection reset", "device refused connection"]) {
                self = .pairing
            } else if has(["connectionrefused", "connection refused", "timedout", "timed out",
                           "networkunreachable", "network unreachable", "hostunreachable",
                           "host unreachable", "no route"]) {
                self = .vpn
            } else {
                return nil
            }
        }

        var rawMessage: String {
            switch self {
            case .vpn: return "Husk couldn't reach this device. Connect LocalDevVPN, then try again."
            case .pairing: return "This device closed the connection, which usually means it no longer accepts Husk's pairing. Pair again, and check that LocalDevVPN is connected."
            }
        }

        var message: String {
            Bundle.main.localizedString(forKey: rawMessage, value: rawMessage, table: nil)
        }
    }

    @Published var method: JITMethod {
        didSet { UserDefaults.standard.set(method.rawValue, forKey: "husk.jitMethod") }
    }
    @Published var showSetup = false
    @Published private(set) var connectionProblem: ConnectionProblem?
    @Published private(set) var busy = false
    @Published private(set) var status: String?
    @Published private(set) var error: String?
    @Published private(set) var txmPresent: Bool?
    /// The setup check passed for the current pairing file.
    @Published private(set) var prepared = false
    @Published private(set) var pairingSource = JITPairingFileStore.source
    /// Bumped each time the built-in helper attaches. Husk stays in the
    /// foreground for that, so nothing else tells ContentView to claim the region.
    @Published private(set) var attachGeneration = 0

    var hasPairing: Bool { pairingSource != nil }

    private init() {
        method = UserDefaults.standard.string(forKey: "husk.jitMethod")
            .flatMap(JITMethod.init(rawValue:)) ?? .automatic
    }

    var resolvedMethod: JITMethod {
        guard method == .automatic else { return method }
        if JITBootstrap.isStikDebugInstalled { return .stikDebug }
        if JITBootstrap.isTrollStoreInstalled { return .trollStore }
        if JITBootstrap.isJailbroken { return .jailbreak }
        return .builtIn
    }

    var automaticDescription: String {
        switch resolvedMethod {
        case .stikDebug: return String(localized: "StikDebug is installed, so Husk will open it.")
        case .trollStore: return String(localized: "TrollStore is installed, so Husk will ask it to enable JIT.")
        case .jailbreak: return String(localized: "This device is jailbroken, so JIT comes from the jailbreak's Allow JIT in Apps setting.")
        default: return String(localized: "StikDebug, TrollStore and a jailbreak were not found, so Husk will use its built-in helper.")
        }
    }

    func refreshPairingStatus() {
        pairingSource = JITPairingFileStore.source
    }

    private func log(_ line: String) { HuskLog.log("jit", line) }

    /// Get a debugger attached with whichever method applies, or open the setup
    /// walkthrough when that method is not set up yet.
    /// "Turn on JIT at launch": when Husk opens without JIT, ask the built-in StikJIT for it straight away, once per launch.
    /// Only when StikJIT can do it unattended -- it is available here and already paired -- so opening Husk never lands in
    /// the setup walkthrough by surprise.
    static let autoEnableKey = "husk.jit.autoEnable"
    private var autoTried = false

    /// A Husk TrollStore installed asks TrollStore for JIT each time it opens without it (#135), unless turned off in Settings:
    /// TrollStore attaches to the running Husk for a moment, with nothing to tap.
    static let trollStoreAutoKey = "husk.jit.trollStoreAuto"
    static var trollStoreAuto: Bool { UserDefaults.standard.object(forKey: trollStoreAutoKey) as? Bool ?? true }

    func enableAtLaunchIfAsked() {
        guard !JITBootstrap.android17Running else { return }
        if !autoTried, JITBootstrap.isInstalledWithTrollStore, Self.trollStoreAuto {
            autoTried = true
            guard !JITBootstrap.ready else { return }
            log("installed by TrollStore: asking it for JIT at launch")
            method = .trollStore
            enable()
            return
        }
        guard !autoTried, UserDefaults.standard.bool(forKey: Self.autoEnableKey) else { return }
        autoTried = true
        guard !JITBootstrap.ready else { return }
        guard HuskBuiltInJIT.isAvailable, hasPairing else {
            log("JIT at launch is on, but built-in StikJIT is not available or not paired; skipped")
            return
        }
        log("turning JIT on at launch with built-in StikJIT")
        method = .builtIn
        enable()
    }

    func enable() {
        guard !JITBootstrap.ready else { return }
        error = nil
        connectionProblem = nil
        if JITBootstrap.android17Running {
            error = String(localized: "Android 17 is using the memory JIT needs. Close Husk and open it again to turn JIT on.")
            showSetup = true
            return
        }
        switch resolvedMethod {
        case .automatic:
            assertionFailure("Automatic must resolve to a concrete JIT method")
        case .stikDebug:
            // requestAttach() calls open() on stikjit:// and cannot report failure
            // synchronously: an unclaimed scheme fails open() silently. Wait for
            // CS_DEBUGGED so a missing StikDebug still ends in a clear message.
            if JITBootstrap.requestAttach() {
                awaitStikDebug()
            } else if JITBootstrap.requestTrollStoreAttach() {
                awaitTrollStore()
            } else {
                error = String(localized: "StikDebug is not installed. Install it, or set up Built-in StikJIT.")
                showSetup = true
            }
        case .trollStore:
            if JITBootstrap.requestTrollStoreAttach() {
                awaitTrollStore()
            } else {
                error = String(localized: "TrollStore could not be opened. Install Husk through TrollStore, or choose another method.")
                showSetup = true
            }
        case .jailbreak:
            // Nothing to ask: a jailbreak marks an app as debugged as it opens, if it has been told to. Say what to turn on.
            error = String(localized: "Turn on Allow JIT in Apps in Dopamine's settings, then open Husk again.")
            showSetup = true
        case .builtIn:
            guard HuskBuiltInJIT.isAvailable, hasPairing else {
                log("built-in JIT is not set up; opening the walkthrough")
                showSetup = true
                return
            }
            enableBuiltIn()
        }
    }

    /// After TrollStore is asked: it opens Husk again and attaches to it for a moment, which marks the process as debugged. Watch for
    /// that, so the Games tab and the Library notice without waiting for another trip to the foreground, and say what to check if
    /// it never comes -- TrollStore only answers enable-jit once its URL Scheme setting is on.
    private func awaitTrollStore() {
        busy = true
        status = String(localized: "Waiting for TrollStore to enable JIT…")
        log("waiting for TrollStore's attach")
        _ = Self.waitForDebugger(timeout: 60) { [weak self] attached in
            guard let self else { return }
            busy = false
            if attached {
                status = String(localized: "JIT is on.")
                error = nil
                attachGeneration += 1
                log("TrollStore enabled JIT")
            } else {
                status = nil
                error = String(localized: "TrollStore did not enable JIT. In TrollStore's Settings turn on URL Scheme, and make sure Husk was installed through TrollStore (or is signed with get-task-allow).")
                log("TrollStore did not enable JIT within a minute")
                showSetup = true
            }
        }
    }

    /// After StikDebug is asked to attach: open() cannot say whether it found StikDebug,
    /// so watch CS_DEBUGGED the same way awaitTrollStore does.
    private func awaitStikDebug() {
        busy = true
        status = String(localized: "Waiting for StikDebug to attach…")
        log("waiting for StikDebug's attach")
        _ = Self.waitForDebugger(timeout: 60) { [weak self] attached in
            guard let self else { return }
            busy = false
            if attached {
                status = String(localized: "JIT is on.")
                error = nil
                attachGeneration += 1
                log("StikDebug attached")
            } else {
                status = nil
                error = String(localized: "StikDebug did not attach within a minute. Make sure it's installed and try again.")
                log("StikDebug did not attach within a minute")
                showSetup = true
            }
        }
    }

    func importPairingFile(_ source: URL) {
        do {
            try JITPairingFileStore.importFile(from: source)
            OnDevicePairing.shared.cancel()
            refreshPairingStatus()
            method = .builtIn
            prepared = false
            status = String(localized: "Pairing file imported.")
            error = nil
            log("pairing file imported")
        } catch {
            self.error = Self.displayHelperError(error)
        }
    }

    /// OnDevicePairing finished: its file becomes the pairing file and Built-in StikJIT the method.
    func storeOnDevicePairing(_ data: Data) throws {
        try JITPairingFileStore.store(data, source: .onDevice)
        refreshPairingStatus()
        method = .builtIn
        prepared = false
        status = String(localized: "Paired on this device.")
        error = nil
    }

    /// Check LocalDevVPN and the Developer Disk Image, mounting it when needed.
    func prepareBuiltIn() {
        guard let pairing = builtInPairing() else { return }
        busy = true
        error = nil
        connectionProblem = nil
        status = String(localized: "Checking LocalDevVPN and the Developer Disk Image…")
        RemotePairingPortDiscovery.resolve { port in
            HuskBuiltInJIT.send(.prepare(pairingData: pairing, rsdPort: port)) { [weak self] result in
                guard let self else { return }
                busy = false
                switch result {
                case .success(let response):
                    txmPresent = response.txmPresent
                    prepared = response.success
                    status = response.success ? Self.displayHelperReply(response.message) : nil
                    error = response.success ? nil : helperFailure(response.message)
                    log("setup check \(response.success ? "passed" : "failed"): \(response.message)")
                case .failure(let failure):
                    prepared = false
                    status = nil
                    error = Self.displayHelperError(failure)
                }
            }
        }
    }

    func enableBuiltIn() {
        guard let pairing = builtInPairing() else { return }
        guard let script = JITBootstrap.scriptBase64 else {
            error = String(localized: "Husk's JIT script is missing from this installation. Reinstall Husk.")
            return
        }

        busy = true
        error = nil
        connectionProblem = nil
        status = String(localized: "Starting Husk's JIT helper…")
        log("enabling JIT with the built-in helper")
        var readiness: Timer?
        var finished = false
        let finish: (String?, String?) -> Void = { [weak self] failure, rawFailure in
            guard let self, !finished else { return }
            finished = true
            readiness?.invalidate()
            busy = false
            if let failure {
                status = nil
                error = failure
                log("built-in JIT failed: \(rawFailure ?? failure)")
                showSetup = true
            } else {
                status = String(localized: "JIT is on.")
                error = nil
                log("built-in helper attached")
                // Claim the region here, while the helper is still attached.
                // SwiftUI onChange(of: attachGeneration) does not run evaluate()
                // on iPadOS 27 before the extension is suspended, so MAP_JIT never
                // happens if we only bump the generation.
                JITBootstrap.prewarm()
                attachGeneration += 1
            }
        }

        RemotePairingPortDiscovery.resolve { port in
            HuskBuiltInJIT.send(
                .enable(targetPID: getpid(), pairingData: pairing, scriptBase64: script, rsdPort: port),
                started: { [weak self] in
                    self?.status = String(localized: "Waiting for the helper to attach…")
                    readiness = Self.waitForDebugger { attached in
                        let timeout = "The helper did not attach within 90 seconds. Check that LocalDevVPN is connected, then try again."
                        finish(attached ? nil : Bundle.main.localizedString(forKey: timeout, value: timeout, table: nil), attached ? nil : timeout)
                    }
                },
                completion: { [weak self] result in
                    // The helper replies once Husk detaches, or when attaching failed.
                    switch result {
                    case .success(let response):
                        self?.txmPresent = response.txmPresent
                        HuskLog.log("jit", "helper: \(response.message)")
                        if !response.success {
                            if let self {
                                let display = self.helperFailure(response.message)
                                finish(display, self.connectionProblem?.rawMessage ?? response.message)
                            } else {
                                finish(response.message, response.message)
                            }
                        }
                    case .failure(let failure):
                        finish(Self.displayHelperError(failure), failure.localizedDescription)
                    }
                })
        }
    }

    func resetDDI() {
        busy = true
        error = nil
        status = String(localized: "Resetting the Developer Disk Image cache…")
        HuskBuiltInJIT.send(.resetDDI) { [weak self] result in
            guard let self else { return }
            busy = false
            prepared = false
            switch result {
            case .success(let response):
                status = response.success ? Self.displayHelperReply(response.message) : nil
                error = response.success ? nil : Self.displayHelperReply(response.message)
            case .failure(let failure):
                status = nil
                error = Self.displayHelperError(failure)
            }
        }
    }

    private func builtInPairing() -> Data? {
        if let reason = HuskBuiltInJIT.displayUnavailableReason {
            error = reason
            return nil
        }
        guard let pairing = try? JITPairingFileStore.data() else {
            error = String(localized: "Pair this device or import its pairing file first.")
            return nil
        }
        return pairing
    }

    private static func displayHelperError(_ error: Error) -> String {
        let ns = error as NSError
        let raw = ns.localizedDescription
        if ns.domain == "HuskJIT", ns.code == 10 {
            return Bundle.main.localizedString(forKey: raw, value: raw, table: nil)
        }
        guard ns.domain == "HuskBuiltInJIT" else { return raw }
        switch ns.code {
        case 1: return Bundle.main.localizedString(forKey: raw, value: raw, table: nil)
        case 2:
            let prefix = "Husk's JIT helper ("
            let suffix = " Reinstall Husk."
            if raw.hasPrefix(prefix), raw.hasSuffix(suffix) {
                let fields = raw.dropFirst(prefix.count).dropLast(suffix.count)
                if let separator = fields.range(of: ") could not be found: ") {
                    let identifier = String(fields[..<separator.lowerBound])
                    let reason = String(fields[separator.upperBound...])
                    return String(localized: "Husk's JIT helper (\(identifier)) could not be found: \(reason) Reinstall Husk.")
                }
            }
            return Bundle.main.localizedString(forKey: raw, value: raw, table: nil)
        case 3: return Bundle.main.localizedString(forKey: "iOS did not provide the extension API Husk's JIT helper needs.", value: raw, table: nil)
        case 4: return Bundle.main.localizedString(forKey: "The request for Husk's JIT helper could not be encoded.", value: raw, table: nil)
        case 6: return Bundle.main.localizedString(forKey: "Husk's JIT helper stopped unexpectedly. Try again.", value: raw, table: nil)
        case 7: return Bundle.main.localizedString(forKey: "Husk's JIT helper did not start. Reinstall Husk, and keep its app extensions if your sideloader asks.", value: raw, table: nil)
        case 8: return Bundle.main.localizedString(forKey: "Husk's JIT helper finished without an answer.", value: raw, table: nil)
        case 5:
            let prefix = "Husk's JIT helper stopped: "
            guard raw.hasPrefix(prefix) else { return raw }
            let suffix = String(raw.dropFirst(prefix.count))
            let reason = suffix == "the request was cancelled" ? String(localized: "the request was cancelled") : suffix
            return String(localized: "Husk's JIT helper stopped: \(reason)")
        default: return raw
        }
    }

    /// Translate only exact messages owned by Husk, retaining any protocol diagnostic suffix.
    private static func displayHelperReply(_ raw: String) -> String {
        let end = [" [no advertised port from the app; scanning ", " [port scan:"]
            .compactMap { raw.range(of: $0)?.lowerBound }.min() ?? raw.endIndex
        let message = String(raw[..<end])
        switch message {
        case "Developer Disk Image cache reset.":
            return String(localized: "Developer Disk Image cache reset.") + String(raw[end...])
        case "The pairing file was not provided.":
            return String(localized: "The pairing file was not provided.") + String(raw[end...])
        case "LocalDevVPN is reachable and the Developer Disk Image is ready.":
            return String(localized: "LocalDevVPN is reachable and the Developer Disk Image is ready.") + String(raw[end...])
        case "StikJIT returned an unknown preparation state.":
            return String(localized: "StikJIT returned an unknown preparation state.") + String(raw[end...])
        case "The target process or Husk's JIT script was not provided.":
            return String(localized: "The target process or Husk's JIT script was not provided.") + String(raw[end...])
        case "Husk's JIT helper received no request.":
            return String(localized: "Husk's JIT helper received no request.") + String(raw[end...])
        default: return raw
        }
    }

    /// The helper's failure as shown: a connection problem gets its plain
    /// explanation (the helper's own message is already in the log).
    private func helperFailure(_ message: String) -> String {
        connectionProblem = ConnectionProblem(helperMessage: message)
        return connectionProblem?.message ?? Self.displayHelperReply(message)
    }

    /// Polls CS_DEBUGGED until it is set or `timeout` passes.
    private static func waitForDebugger(timeout: TimeInterval = 90,
                                        completion: @escaping (Bool) -> Void) -> Timer {
        let deadline = Date().addingTimeInterval(timeout)
        let timer = Timer(timeInterval: 0.5, repeats: true) { timer in
            if JITBootstrap.debuggedFlag {
                timer.invalidate()
                completion(true)
            } else if Date() >= deadline {
                timer.invalidate()
                completion(false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

/// LocalDevVPN, which Built-in StikJIT and StikDebug reach the device through:
/// open it to connect when it is installed, otherwise its App Store page.
enum LocalDevVPN {
    static let appStore = URL(string: "https://apps.apple.com/us/app/localdevvpn/id6755608044")!
    /// `enable` connects the VPN; `scheme` has LocalDevVPN return to Husk afterwards.
    static let connect = URL(string: "localdevvpn://enable?scheme=husk")!

    static var isInstalled: Bool { UIApplication.shared.canOpenURL(URL(string: "localdevvpn://")!) }
    static var actionTitle: String { isInstalled ? String(localized: "Connect LocalDevVPN") : String(localized: "Get LocalDevVPN") }

    @MainActor static func open() {
        let installed = isInstalled
        HuskLog.log("jit", "LocalDevVPN \(installed ? "connect" : "app-store")")
        UIApplication.shared.open(installed ? connect : appStore)
    }
}

/// The device advertises RemotePairing on a port it picks at boot, while
/// StikJIT defaults to the old fixed 49152. Find the advertised port so
/// Built-in StikJIT keeps working after the device restarts.
enum RemotePairingPortDiscovery {
    private static let serviceType = "_remotepairing._tcp"
    private static let queue = DispatchQueue(label: "com.husk.app.remotepairing-discovery", qos: .utility)
    private static let lock = NSLock()
    private static var cachedPort: UInt16?
    private static var lastFailure: Date?

    /// Calls back on the main thread. nil means the helper should use StikJIT's
    /// default.
    static func resolve(timeout: TimeInterval = 3, completion: @escaping (UInt16?) -> Void) {
        lock.lock()
        if let cachedPort {
            lock.unlock()
            DispatchQueue.main.async { completion(cachedPort) }
            return
        }
        if let lastFailure, Date().timeIntervalSince(lastFailure) < 30 {
            lock.unlock()
            DispatchQueue.main.async { completion(nil) }
            return
        }
        lock.unlock()

        queue.async {
            let port = discover(timeout: timeout)
            lock.lock()
            if let port {
                cachedPort = port
                lastFailure = nil
            } else {
                lastFailure = Date()
            }
            lock.unlock()
            HuskLog.log("jit", "RemotePairing port "
                        + (port.map { String($0) } ?? "not found; using StikJIT's default"))
            DispatchQueue.main.async { completion(port) }
        }
    }

    private static func discover(timeout: TimeInterval) -> UInt16? {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: parameters)

        let semaphore = DispatchSemaphore(value: 0)
        let resultLock = NSLock()
        var finished = false
        var resolvedPort: UInt16?
        var pendingConnection: NWConnection?

        func finish(_ port: UInt16?) {
            resultLock.lock()
            if !finished {
                finished = true
                resolvedPort = port
                semaphore.signal()
            }
            resultLock.unlock()
        }

        func hasFinished() -> Bool {
            resultLock.lock()
            defer { resultLock.unlock() }
            return finished
        }

        browser.browseResultsChangedHandler = { results, _ in
            guard !hasFinished() else { return }

            let preferred = results.first { result in
                result.interfaces.contains { $0.name == "lo0" }
            } ?? results.first
            guard let result = preferred, case .service = result.endpoint else { return }

            resultLock.lock()
            let alreadyConnecting = pendingConnection != nil
            if !alreadyConnecting {
                pendingConnection = NWConnection(to: result.endpoint, using: parameters)
            }
            let connection = pendingConnection
            resultLock.unlock()

            guard !alreadyConnecting, let connection else { return }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let remoteEndpoint = connection.currentPath?.remoteEndpoint,
                       case .hostPort(_, let port) = remoteEndpoint {
                        finish(port.rawValue)
                    } else {
                        finish(nil)
                    }
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }

        browser.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled:
                finish(nil)
            default:
                break
            }
        }

        browser.start(queue: queue)
        _ = semaphore.wait(timeout: .now() + timeout)
        browser.cancel()

        resultLock.lock()
        let connectionToCancel = pendingConnection
        resultLock.unlock()
        connectionToCancel?.cancel()

        resultLock.lock()
        defer { resultLock.unlock() }
        return resolvedPort
    }
}

