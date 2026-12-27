// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import MetalKit

/// Opens straight into Android 17 with `-husk.kernarium YES`, for a run started from a Mac. Everyone else starts it from
/// Settings > Android 17 (KernariumPage).
enum KernariumLab {
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "husk.kernarium") }
}

/// The process's one guest. The runtime can boot another only after Android has powered itself off.
@MainActor
enum KernariumRun {
    static var started = false
    static var needsRelaunch = false

    /// Whether Android 17 can start in this run of Husk. Not while JIT is being turned on either: it would claim its region, or
    /// its debugger attach, in the middle of the boot.
    static var hasRoom: Bool {
        !JITCoordinator.shared.busy && !JITBootstrap.debuggerWaiting && HuskKernariumHasRoom()
    }

    private static let startNextKey = "husk.kernarium.startNext"
    /// This launch is the one Husk was closed for.
    private(set) static var resumed = false
    private static var asked = false

    /// Nothing but closing Husk gives back the addresses JIT or a game took, so the next launch starts Android 17 by itself,
    /// before JIT is asked for. Not after a launch that already did: nothing would be different.
    static func startNextLaunch() {
        needsRelaunch = true
        if !resumed { UserDefaults.standard.set(true, forKey: startNextKey) }
    }

    /// At launch: whether Husk was closed to start Android 17. Only the first call in a process answers: the root view appears
    /// again whenever a screen over it closes, and a request made since is for the next launch.
    static func takeStartNext() -> Bool {
        guard !asked else { return false }
        asked = true
        guard UserDefaults.standard.bool(forKey: startNextKey) else { return false }
        UserDefaults.standard.removeObject(forKey: startNextKey)
        resumed = KernariumGuest.unavailable == nil && KernariumRelease.installed
        return resumed
    }

    static var relaunchMessage: String {
        resumed ? "iOS did not give Husk enough memory for Android 17. Restarting the device may help."
                : "JIT or a game is using the memory Android 17 needs. Close Husk and open it again: Android 17 then starts by itself."
    }
}

/// The view the runtime draws into. The run call blocks for the session and SwiftUI rebuilds
/// the representable freely, so the surface is looked up rather than captured.
enum KernariumSurface {
    static weak var view: MTKView?
}

/// An `MTKView` and nothing else. The runtime refuses any other class, sets the view's device,
/// pixel format and draw mode itself, and renders the guest straight into its drawable.
private struct KernariumMetalSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        KernariumSurface.view = view
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        KernariumSurface.view = view
    }
}

/// The guest's touchscreen, over its display. Each finger keeps one of the runtime's ten slots until it lifts.
private struct KernariumTouchSurface: UIViewRepresentable {
    final class TouchView: UIView {
        private var slots: [ObjectIdentifier: UInt32] = [:]

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                guard let slot = (0..<UInt32(10)).first(where: { !slots.values.contains($0) }) else { return }
                slots[ObjectIdentifier(touch)] = slot
                send(touch, slot, pressed: true)
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                if let slot = slots[ObjectIdentifier(touch)] { send(touch, slot, pressed: true) }
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                if let slot = slots.removeValue(forKey: ObjectIdentifier(touch)) { send(touch, slot, pressed: false) }
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                if let slot = slots.removeValue(forKey: ObjectIdentifier(touch)) { HuskKernariumCancelTouch(slot) }
            }
        }

        private func send(_ touch: UITouch, _ slot: UInt32, pressed: Bool) {
            guard bounds.width > 0, bounds.height > 0 else { return }
            let point = touch.location(in: self)
            HuskKernariumTouch(slot, point.x / bounds.width, point.y / bounds.height, pressed ? 1 : 0)
        }
    }

    func makeUIView(context: Context) -> TouchView {
        let view = TouchView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: TouchView, context: Context) {}
}

/// Boots one guest, and says on screen how far it got until the guest draws over it. QEMU, `GuestBridge` and the
/// translation layer have no part in it.
struct KernariumScreen: View {
    /// Leaves the screen once the guest is over; nil when the screen is all Husk is showing.
    var close: (() -> Void)?

    @State private var status = "Starting Android 17…"
    @State private var showStatus = true
    @State private var over = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            KernariumMetalSurface().ignoresSafeArea()
            KernariumTouchSurface().ignoresSafeArea()
            if showStatus {
                VStack(spacing: 16) {
                    if !over { ProgressView().tint(.white) }
                    Text(status)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 24)
                    if over, let close { Button("Close", action: close).buttonStyle(.bordered).tint(.white) }
                }
            }
        }
        // The guest draws edge to edge; the status bar is Husk's, not the guest's.
        .statusBarHidden(true)
        .onAppear(perform: boot)
        // iOS revokes the GPU within seconds of the app leaving the foreground, so the runtime holds the guest's requests
        // until it is back. An app beside others on an iPad can be on screen and inactive, where the guest has to go on
        // drawing: only the background counts.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            HuskKernariumSetGPUHold(1)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            HuskKernariumSetGPUHold(0)
        }
    }

    /// The run blocks for the whole session, so it gets a thread of its own and this screen
    /// only reports what that thread finds.
    private func boot() {
        guard !KernariumRun.started else { return }
        if let why = KernariumGuest.unavailable { return end(why) }
        guard KernariumRelease.installed else { return end("Android 17 is not downloaded yet.") }
        guard KernariumRun.hasRoom else {
            KernariumRun.startNextLaunch()
            return end(KernariumRun.relaunchMessage)
        }
        JITBootstrap.android17Running = true
        KernariumRun.started = true
        UIApplication.shared.isIdleTimerDisabled = true
        Thread.detachNewThread {
            let (result, message) = run()
            HuskLog.log("kernarium", "the guest ended: \(message)")
            DispatchQueue.main.async {
                UIApplication.shared.isIdleTimerDisabled = false
                KernariumRun.started = false
                JITBootstrap.android17Running = false
                KernariumRun.needsRelaunch = result != nil && result != 0
                if result == HuskKernariumMemoryRefused {
                    KernariumRun.startNextLaunch()
                    end(KernariumRun.relaunchMessage)
                } else if result == 0, let close { close() } else { end(message) }
            }
        }
    }

    @MainActor
    private func end(_ message: String) {
        status = message
        over = true
        showStatus = true
    }

    /// The guest's result, or nil when nothing was started, and a sentence for it.
    private func run() -> (Int32?, String) {
        if let why = HuskKernariumSelect() { return (nil, why) }
        let processors: UInt32 = 4
        let mib = HuskKernariumGuestMemoryMiB(4096, processors)
        guard mib > 0 else {
            return (nil, "iOS gives Husk too little memory for Android 17. Installing Husk with the increased memory limit fixes that.")
        }
        // The surface is made on SwiftUI's first frame, so wait for it and for the window it is in.
        var surface: (view: MTKView, size: CGSize)?
        for _ in 0..<100 where surface == nil {
            surface = DispatchQueue.main.sync {
                guard let view = KernariumSurface.view, let screen = view.window?.screen, view.bounds.width > 0 else { return nil }
                return (view, CGSize(width: view.bounds.width * screen.scale, height: view.bounds.height * screen.scale))
            }
            if surface == nil { Thread.sleep(forTimeInterval: 0.1) }
        }
        guard let surface else { return (nil, "Android's screen could not be made.") }
        HuskLog.log("kernarium", "booting \(KernariumRelease.name) with \(mib) MiB and \(processors) vCPUs")
        DispatchQueue.main.async { showStatus = false }
        let result = KernariumRelease.directory.path.withCString { release in
            KernariumRelease.dataDisk.path.withCString { data in
                HuskKernariumRun(surface.view, HuskKernariumRequest(
                    releasePath: release,
                    dataDiskPath: data,
                    width: UInt32(surface.size.width),
                    height: UInt32(surface.size.height),
                    dotsPerInch: 320,
                    guestMemoryMiB: mib,
                    guestProcessors: processors,
                    dataGiB: 8
                ))
            }
        }
        return (result, HuskKernariumDescribe(result))
    }
}
