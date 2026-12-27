// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import UIKit
import os

/// `csops(2)`. Reading CS_DEBUGGED is how we ask "is a debugger attached right
/// now" without executing anything — unlike the brk probe, which costs a trap.
@_silgen_name("csops")
private func csops(_ pid: Int32, _ ops: Int32,
                   _ useraddr: UnsafeMutableRawPointer?, _ usersize: Int) -> Int32

@_silgen_name("husk_prepare_compressed_heap")
private func prepareCompressedHeap()
@_silgen_name("husk_release_unused_compressed_heap")
private func releaseUnusedCompressedHeap()

private let CS_OPS_STATUS = Int32(0)
private let CS_DEBUGGED = UInt32(0x10000000)

/// Gets Husk from "launched normally, no executable memory" to "JIT is live".
///
/// On iOS 27 every supported device enforces TXM, so the app cannot grant itself
/// executable memory — only an attached debugger can. That debugger is either
/// StikDebug, which Husk hands the JIT script inline over its URL scheme, or
/// Husk's own built-in StikJIT helper (JITSetup.swift), which runs the same
/// script from an app extension.
enum JITBootstrap {
    private static let log = Logger(subsystem: "com.husk.app", category: "jit")

    enum State: Equatable {
        case unknown
        case waitingForDebugger
        case live
        case failed(String)
    }

    /// Install the trap guard. Must run before anything can execute a `brk`.
    ///
    /// Without this, a `brk` that StikDebug is not there to service is a fatal
    /// SIGTRAP rather than a failed call — the process simply dies.
    static func installTrapGuard() {
        HuskLog.log("jit", "installing brk trap guard")
        husk_ios_jit_install_trap_handler()
        HuskLog.log("jit", "trap guard installed -- an unserviced brk will now "
                         + "return 0 instead of killing the process")
    }

    /// Size QEMU will ask for. Must match tb-size in the phase 1 command line:
    /// a smaller region here means QEMU allocates a second one, at a point where
    /// StikDebug may be long gone.
    // Back to 256 MiB. Raising this to 512 was one of three changes made at
    // once in v15, and v15 was the first build to die inside qemu_init(). The
    // guest RAM -- the other suspect -- has since been shown to map and write
    // cleanly at 6144 MiB, which leaves this. The region itself allocates and
    // passes its selftest at 512; whatever objects is further in, where TCG
    // carves the buffer into per-vCPU regions.
    //
    // 512 MiB since the native runtime runs Minecraft: its main library alone is a 354 MiB image that has to sit in this
    // region, with the stubs the loader places beside it. A larger prewarm is safe for QEMU, which is handed the
    // prewarmed region whenever it is at least what tb-size asks for.
    static let jitBytes = 512 * 1024 * 1024

    /// True once the region is held. The memory budget needs this: after a
    /// prewarm the JIT is already counted in the footprint, so subtracting it
    /// again charges for it twice and cost the guest 256 MiB.
    nonisolated(unsafe) static var prewarmed = false

    /// Take the JIT region now, while StikDebug is definitely still attached.
    ///
    /// StikDebug lets go after a while, and a first run spends a minute
    /// downloading 1.1 GB of guest image before QEMU starts. By the time
    /// qemu_init() asked for memory the debugger had detached, and there is no
    /// recovering from that in-process -- without a debugger there is no
    /// executable memory at all, and asking again later is precisely what does
    /// not work. So claim it first and hold it.
    @discardableResult
    static func prewarm() -> Bool {
        if prewarmed { return true }
        if android17HasMemory {
            letGoForAndroid17()
            return false
        }
        // Before iOS 26 Husk can make the region itself where the device allows it (a jailbreak,
        // a debugger that attached and let go such as TrollStore's enable-jit, or dynamic-codesigning),
        // so it does not wait for CS_DEBUGGED there if jailbroken: Dopamine hides that flag from apps unless
        // "Allow JIT in Apps" is on, while still letting them run code they wrote.
        guard isDebuggerAttached || (canGrantOwnJIT && !selfGrantTried) else {
            HuskLog.log("jit", "no debugger attached yet; not prewarming")
            return false
        }
        if !isDebuggerAttached { selfGrantTried = true }
        // Before iOS 26, unless StikDebug's script is what attached, no brk: TrollStore's enable-jit (and its Open with JIT)
        // attaches for 100 ms and services nothing, and a brk in that window stops Husk for good (TrollStore then says
        // "trollstorehelper returned 3"). A debugged process there makes its own executable memory anyway: QEMU maps its
        // buffer with MAP_JIT and the translation layer makes its region itself.
        if canGrantOwnJIT && !stikDebugMayServiceTraps {
            selfGrantTried = true
            if mapJITWorks {
                HuskLog.log("jit", "not trapping for a JIT region (no StikDebug); MAP_JIT executes here")
                lastFailure = nil
                return true
            }
            // MAP_JIT refused (no dynamic-codesigning after all, or Dopamine): plain memory made executable, which a debugged
            // process or a jailbreak allows -- made here, with no brk for an attach that answers none (#148)
            HuskLog.log("jit", "not trapping for a JIT region (no StikDebug); MAP_JIT does not execute here, trying plain memory")
            prepareCompressedHeap()
            if husk_ios_jit_prewarm_self(jitBytes) {
                prewarmed = true
                lastFailure = nil
                HuskLog.log("jit", "JIT region made by Husk itself (\(husk_ios_jit_self_route().map { String(cString: $0) } ?? "self"))")
                return true
            }
            releaseUnusedCompressedHeap()
            return false
        }
        HuskLog.log("jit", "claiming \(jitBytes / (1024 * 1024)) MiB of JIT memory now, "
                         + "before the guest download -- StikDebug does not stay attached")
        prepareCompressedHeap()
        let ok = husk_ios_jit_prewarm(jitBytes)
        if !ok { releaseUnusedCompressedHeap() }
        if ok {
            prewarmed = true
            lastFailure = nil
            // Before anything the game maps takes the room beside the region: its writable view needs it (husk-tl-xmem.c).
            tl_xmem_reserve_view()
            detachIfDone()
        }
        else if mapJITWorks {
            // Not a failure worth reporting: this is the ordinary shape of an
            // iOS that does not need a trap servicer. QEMU maps its own buffer
            // with MAP_JIT a moment later and runs exactly as well.
            lastFailure = nil
            HuskLog.log("jit", "no trap servicer, but MAP_JIT executes here -- "
                             + "QEMU will map its own buffer")
        } else {
            lastFailure = "The debugger is attached but is not answering trap "
                        + "requests, and this device will not execute a MAP_JIT "
                        + "mapping either, so no executable memory could be "
                        + "claimed. This is what happens when Husk runs inside "
                        + "another container app rather than sideloaded on its own."
        }
        HuskLog.log("jit", ok ? "JIT region secured; it will be handed to QEMU later"
                              : "JIT prewarm FAILED -- StikDebug is not servicing traps")
        return ok
    }

    /// Android 17 is running, or the region was given up for it in this run of Husk.
    ///
    /// Its runtime needs one unbroken 4 GiB stretch of addresses, and without the extended-virtual-addressing entitlement a
    /// process has room for one. The compressed heap takes exactly that, and the JIT region takes 512 MiB of the memory
    /// limit the guest is sized against, so neither can stay while Android 17 runs. iOS frees the region's memory but keeps
    /// its addresses taken, so the guest may still not fit: KernariumRun.startNextLaunch is for that.
    static var android17HasMemory: Bool { android17Running || regionGivenUp }
    nonisolated(unsafe) static private var android17Running = false
    nonisolated(unsafe) static private var regionGivenUp = false

    /// Hands the JIT region and the compressed heap's addresses over before Android 17 starts. False when a game or the
    /// emulator already runs from them, which only closing Husk undoes.
    static func handToAndroid17() -> Bool {
        guard husk_native_loaded_apk() == nil, tl_xmem_give_back() else { return false }
        releaseUnusedCompressedHeap()
        android17Running = true
        if prewarmed {
            prewarmed = false
            regionGivenUp = true
            letGoForAndroid17()
        }
        HuskLog.logFootprint("handed to Android 17")
        return true
    }

    /// Android 17 is over. JIT can be turned on after it only when the region had not been claimed before it.
    static func android17Ended() { android17Running = false }

    /// A debugger that attached while Android 17 has the memory has nothing to hand out, and each stop would halt the guest.
    private static func letGoForAndroid17() {
        guard debuggedFlag, !detached else { return }
        HuskLog.log("jit", "Android 17 has the memory a JIT region needs; detaching the debugger")
        husk_ios_jit_detach()
        detached = true
        regionGivenUp = true
    }

    /// Whether to leave StikDebug attached after the region is held.
    ///
    /// While a debugger is attached, every stop event (a `brk`, a signal, a
    /// Mach exception) halts the whole process until StikDebug answers. iOS
    /// suspends StikDebug soon after it hands the foreground back, so the next
    /// stop freezes Husk with nothing in the log. On iOS 26 that looks like
    /// Android hanging on its boot screen. The RX pages stay valid after detach
    /// (AetherPS4 runs this way on TXM devices), so detaching once the region is
    /// held removes the debugger from the picture.
    static var keepDebuggerAttached: Bool {
        get { UserDefaults.standard.bool(forKey: "husk.keepDebuggerAttached") }
        set { UserDefaults.standard.set(newValue, forKey: "husk.keepDebuggerAttached") }
    }

    /// Whether StikDebug's script may be the debugger: the only one that answers a brk.
    private static var stikDebugMayServiceTraps: Bool {
        let method = UserDefaults.standard.string(forKey: "husk.jitMethod") ?? JITMethod.automatic.rawValue
        return method == JITMethod.stikDebug.rawValue || (method == JITMethod.automatic.rawValue && isStikDebugInstalled)
    }

    /// The one try at making the region without a debugger has been made (it is not repeated: the answer will not change).
    nonisolated(unsafe) static private var selfGrantTried = false

    /// Whether Husk has JIT now: a debugger marked it, or the region is already held. Before iOS 26 this tries, once, to make
    /// the region itself, which is all TrollStore and jailbroken devices need. Cheap after the first call, and logs nothing.
    static var ready: Bool {
        if android17HasMemory { return false }
        if debuggedFlag || prewarmed || isLive { return true }
        guard canGrantOwnJIT, !selfGrantTried else { return false }
        return prewarm()
    }

    /// True once this process has told StikDebug to let go.
    nonisolated(unsafe) static private(set) var detached = false

    /// Release the debugger once the JIT region is held. It is no longer
    /// needed for anything, and leaving it attached is what froze the app.
    private static func detachIfDone() {
        guard prewarmed, !detached, !keepDebuggerAttached else { return }
        HuskLog.log("jit", "JIT region held; detaching StikDebug so a suspended "
                         + "debugger cannot stall the process later")
        husk_ios_jit_detach()
        detached = true
    }

    /// Whether this device enforces TXM, so that only a trap servicer can grant
    /// executable memory. Uses the same rule as the "TXM expected" line in the
    /// log banner, so the two can never disagree.
    static let deviceEnforcesTXM: Bool = HuskLog.expectsTXM(model: HuskLog.deviceModel)

    /// Why the last prewarm failed, for the UI to show.
    ///
    /// CS_DEBUGGED being set is not the same as the debugger servicing traps.
    /// A build running inside LiveContainer reports itself debugged, answers no
    /// brk, and gets no executable memory -- and Husk started QEMU anyway,
    /// which segfaulted inside qemu_init() with a perfectly healthy 4 GB of
    /// headroom. The crash looked like memory pressure and was nothing of the
    /// kind.
    nonisolated(unsafe) static var lastFailure: String?

    /// Whether a plain MAP_JIT mapping executes in this process.
    ///
    /// Not run on a TXM device: MAP_JIT memory cannot execute there, and the
    /// probe is not harmless. With a debugger attached, its fault goes to the
    /// debugger as a stop, not to the probe's signal guard. If StikDebug is not
    /// answering, that stop freezes the app. Views must never trigger this probe
    /// directly.
    static var mapJITWorks: Bool {
        if let known = mapJITResult { return known }
        let result: Bool
        if deviceEnforcesTXM {
            HuskLog.log("jit", "TXM device: MAP_JIT cannot execute here, not probing")
            result = false
        } else {
            result = husk_ios_jit_mapjit_works()
        }
        mapJITResult = result
        return result
    }

    /// The MAP_JIT answer if it has been worked out, without working it out.
    /// For display only: views must never trigger the probe.
    nonisolated(unsafe) static private(set) var mapJITResult: Bool?

    /// True only after a JIT region has been allocated AND passed the execute
    /// self-test — which happens inside `qemu_init`. It is therefore always false
    /// before the guest starts, and must NOT be used to decide whether to start it.
    /// Use `isDebuggerAttached` for that, and this afterwards to confirm it worked.
    static var isLive: Bool { husk_ios_jit_is_available() }

    /// The actual precondition for starting the guest: StikDebug has attached.
    ///
    /// Checked with csops/CS_DEBUGGED rather than the `brk #0x69` probe, because
    /// this costs nothing and is safe to call repeatedly — the brk probe traps
    /// every time, and every trap is a chance to hit a moment when StikDebug is
    /// not listening. The brk probe still runs once, inside the allocator, where
    /// its answer is immediately acted on.
    static var isDebuggerAttached: Bool {
        guard let flags = csStatus() else {
            HuskLog.log("jit", "csops failed (errno \(errno)); assuming no debugger")
            return false
        }
        let attached = (flags & CS_DEBUGGED) != 0
        HuskLog.log("jit", String(format: "csops status = 0x%08x, CS_DEBUGGED = %@",
                                  flags, attached ? "set" : "clear"))
        return attached
    }

    /// `isDebuggerAttached` without the log line, for polling while the
    /// built-in helper attaches.
    static var debuggedFlag: Bool {
        (csStatus() ?? 0) & CS_DEBUGGED != 0
    }

    private static func csStatus() -> UInt32? {
        var flags: UInt32 = 0
        let rc = withUnsafeMutableBytes(of: &flags) { buf in
            csops(getpid(), CS_OPS_STATUS, buf.baseAddress, buf.count)
        }
        return rc == 0 ? flags : nil
    }

    static var isStikDebugInstalled: Bool {
        URL(string: "stikjit://").map(UIApplication.shared.canOpenURL) ?? false
    }

    /// Whether TrollStore is on this device. It answers enable-jit on the `apple-magnifier` scheme, but that scheme is also the
    /// Magnifier app's, on every iPhone, so whether it opens says nothing. A Husk TrollStore installed knows from its marker file;
    /// otherwise SpringBoard is asked to open TrollStore, suspended, which an ordinary app is refused (9) when it exists and told
    /// it does not (7) when it does not. TrollStore installs on iOS 14.0 to 17.0 only.
    static let isTrollStoreInstalled: Bool = {
        if isInstalledWithTrollStore { return true }
        if #available(iOS 17.0.1, *) { return false }
        typealias Launch = @convention(c) (NSString, NSURL?, NSDictionary?, NSDictionary?, Bool) -> Int32
        guard let lib = dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_NOW),
              let sym = dlsym(lib, "SBSLaunchApplicationWithIdentifierAndURLAndLaunchOptions") else { return false }
        let launch = unsafeBitCast(sym, to: Launch.self)
        for id in ["com.opa334.TrollStore", "com.opa334.TrollStoreLite"] {
            let r = launch(id as NSString, nil, nil, nil, true)
            HuskLog.log("jit", "SpringBoard on opening \(id): \(r)")
            if r == 9 { return true }
        }
        return false
    }()

    /// Whether this copy of Husk was installed by TrollStore (or TrollStore Lite): it leaves a marker file next to the app in
    /// its bundle container (TrollStore's `TS_MARKER`).
    static var isInstalledWithTrollStore: Bool {
        let container = Bundle.main.bundleURL.deletingLastPathComponent()
        return ["_TrollStore", "_TrollStoreLite"].contains {
            FileManager.default.fileExists(atPath: container.appendingPathComponent($0).path)
        }
    }

    /// A rootless jailbreak (Dopamine and its kin) puts its files in /var/jb and lets apps see it.
    static var isJailbroken: Bool { FileManager.default.fileExists(atPath: "/var/jb") }

    /// Whether Husk was already marked as debugged when it was opened, before it asked anything of anyone. That is what a
    /// jailbreak that allows JIT in apps does to every app it launches (Dopamine's "Allow JIT in Apps" setting), and it needs
    /// no hand-off at all. Read once, early (HuskApp.init), so a later attach is not mistaken for it.
    nonisolated(unsafe) static var debuggedAtLaunch = false
    static func noteLaunchState() { debuggedAtLaunch = (csStatus() ?? 0) & CS_DEBUGGED != 0 }

    /// Whether this iOS lets a process that is marked as debugged make executable memory for itself, as opposed to needing a
    /// debugger to hand it out: true before iOS 26, which is when the Trusted Execution Monitor arrived. It is what makes
    /// TrollStore and jailbreaks enough, without StikDebug.
    static var canGrantOwnJIT: Bool {
        if #available(iOS 26, *) { return false }
        return true
    }

    /// husk-jit.js as standard base64, which Built-in StikJIT's custom script takes.
    static var scriptBase64: String? {
        loadScript()?.data(using: .utf8)?.base64EncodedString()
    }

    /// Ask StikDebug to attach to us and run the JIT script.
    ///
    /// This backgrounds Husk — iOS switches to StikDebug, which attaches over the
    /// debugserver protocol, runs the script, and relaunches us. Everything after
    /// this point happens in a *new* foreground pass of the app.
    @MainActor
    static func requestTrollStoreAttach() -> Bool {
        HuskLog.log("jit", "requestTrollStoreAttach() -- handing off to TrollStore")
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        
        let url = "apple-magnifier://enable-jit?bundle-id=\(bundleID)"
        guard isTrollStoreInstalled, let launchURL = URL(string: url) else {
            HuskLog.log("jit", "FAIL: TrollStore is not installed")
            return false
        }
        
        HuskLog.log("jit", "opening apple-magnifier:// for bundle \(bundleID)")
        UIApplication.shared.open(launchURL)
        return true
    }

    @MainActor
    static func requestAttach() -> Bool {
        HuskLog.log("jit", "requestAttach() -- handing off to StikDebug")

        guard let bundleID = Bundle.main.bundleIdentifier else {
            HuskLog.log("jit", "FAIL: no bundle identifier")
            return false
        }

        // pid, not just bundle-id: StikDebug's bundle-id path launches that id via installd.
        // A LiveContainer guest has no such record; only the container is installed. The pid
        // path attaches to this already-running process. bundle-id stays as the fallback.
        var url = "stikjit://enable-jit?bundle-id=\(bundleID)&pid=\(getpid())"

        // Sending the script inline makes Husk self-contained. StikDebug accepts
        // script-data unconditionally (HomeView.handleExternalURL), so we do not
        // depend on the user having assigned a script to Husk in StikDebug's UI.
        if let script = loadScript(), let encoded = base64URLEncode(script) {
            HuskLog.log("jit", "loaded husk-jit.js (\(script.count) chars, "
                             + "\(encoded.count) chars encoded); sending inline")
            url += "&script-data=\(encoded)"
        } else {
            HuskLog.log("jit", "WARNING: could not load husk-jit.js from the bundle. "
                             + "Falling back to whatever script StikDebug has assigned "
                             + "to this bundle id -- if none, JIT will not be enabled.")
        }

        guard let launchURL = URL(string: url) else {
            HuskLog.log("jit", "FAIL: malformed StikDebug URL (\(url.count) chars)")
            return false
        }

        // Not canOpenURL first: that needs LSApplicationQueriesSchemes for 'stikjit', which is
        // checked against whichever app iOS actually installed — a container app hosting Husk
        // fails the query even when StikDebug is installed. open() has no such restriction.
        HuskLog.log("jit", "opening stikjit:// for bundle \(bundleID), pid \(getpid()); "
                         + "Husk will be backgrounded and relaunched after attach")
        UIApplication.shared.open(launchURL, options: [:]) { success in
            if !success {
                HuskLog.log("jit", "FAIL: open(stikjit://) did not succeed -- StikDebug is not installed")
            }
        }
        return true
    }

    private static func loadScript() -> String? {
        // Accept either bundle layout: the build copies husk-jit.js to the bundle
        // root, but a folder-reference build phase would put it under Resources/.
        let candidates = [
            Bundle.main.path(forResource: "husk-jit", ofType: "js"),
            Bundle.main.path(forResource: "husk-jit", ofType: "js", inDirectory: "Resources"),
        ]
        for case let path? in candidates {
            if let s = try? String(contentsOfFile: path, encoding: .utf8) { return s }
        }
        return nil
    }

    /// StikDebug expects base64url (`-`/`_`, no padding) and percent-encodes it
    /// into the query string.
    private static func base64URLEncode(_ s: String) -> String? {
        guard let data = s.data(using: .utf8) else { return nil }
        let b64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: "="))
        return b64.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
    }
}
