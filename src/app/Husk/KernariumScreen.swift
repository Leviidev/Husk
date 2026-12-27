// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import MetalKit

/// The first surface that boots the Kernarium runtime, behind `-husk.kernarium YES`.
///
/// Nothing here is Husk's Android guest as it ships: QEMU is untouched, `GuestBridge` is not
/// involved and nothing reaches the translation layer. This is the smallest screen that proves
/// a real Android 17 guest boots on Husk's own hardware through the runtime, and it shows
/// nothing but that guest.
enum KernariumLab {
    /// Off unless the launch arguments or the defaults say otherwise, so a build with the
    /// frameworks left out behaves exactly as Husk does today.
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "husk.kernarium") }

    /// Where a release has to be staged for this screen: the `.kern` directory the runtime
    /// boots, copied in by hand while there is no download flow.
    static var releaseDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kernarium/lineage24-mainline6.18-4k-20261201-los24-r33")
    }

    /// The writable disk beside it. The runtime creates it at the first boot.
    static var dataDisk: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kernarium/guest-data.img")
    }

    /// The runtime builds only for iOS 26 and later; on anything older there is nothing to
    /// load, and this screen says so rather than failing to `dlopen`.
    static var available: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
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

/// Boots one guest, and says on screen how far it got until the guest draws over it.
struct KernariumScreen: View {
    @State private var status = "Preparing the runtime…"
    @State private var showStatus = true
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if KernariumLab.available {
                KernariumMetalSurface().ignoresSafeArea()
                KernariumTouchSurface().ignoresSafeArea()
            }
            if showStatus {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(status)
                        .font(.footnote.monospaced())
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 24)
                }
            }
        }
        // The guest draws edge to edge; the status bar is Husk's, not the guest's.
        .statusBarHidden(true)
        .onAppear(perform: boot)
        // iOS revokes the GPU within seconds of the app leaving the foreground; the runtime holds
        // the guest's requests until it is back. A hold before there is a guest is harmless.
        .onChange(of: scenePhase) { phase in
            HuskKernariumSetGPUHold(phase == .active ? 0 : 1)
        }
    }

    /// The run blocks for the whole session, so it gets a thread of its own and this screen
    /// only reports what that thread finds.
    private func boot() {
        guard KernariumLab.available else {
            status = "This iOS has no Kernarium runtime: the runtime needs iOS 26 or later."
            return
        }
        let release = KernariumLab.releaseDirectory
        let data = KernariumLab.dataDisk
        guard FileManager.default.fileExists(atPath: release.appendingPathComponent("release-manifest.json").path) else {
            status = "No release staged at \(release.path)"
            return
        }
        try? FileManager.default.createDirectory(at: release.deletingLastPathComponent(), withIntermediateDirectories: true)
        Thread.detachNewThread {
            if let why = HuskKernariumSelect() {
                HuskLog.log("kernarium", "the runtime did not load: \(why)")
                onMain { status = why }
                return
            }
            let processors: UInt32 = 4
            let mib = HuskKernariumGuestMemoryMiB(4096, processors)
            guard mib > 0 else {
                HuskLog.log("kernarium", "no guest size is admitted: nothing to boot")
                onMain { status = "This process cannot admit guest memory." }
                return
            }
            HuskLog.log("kernarium", "booting \(release.lastPathComponent) with \(mib) MiB and \(processors) vCPUs")
            onMain { status = "Booting \(mib) MiB on \(processors) vCPUs…"; showStatus = false }
            let result = run(release: release, data: data, mib: mib, processors: processors)
            HuskLog.log("kernarium", "the guest ended: \(HuskKernariumDescribe(result))")
            onMain { status = HuskKernariumDescribe(result); showStatus = true }
        }
    }

    private func run(release: URL, data: URL, mib: UInt32, processors: UInt32) -> Int32 {
        // A latency-critical path cannot wait for a SwiftUI layout pass; the surface is made
        // in `makeUIView` on the first frame, so wait for it and for the window it is in.
        var waited = 0
        while KernariumSurface.view?.window == nil && waited < 100 {
            Thread.sleep(forTimeInterval: 0.1)
            waited += 1
        }
        guard let view = KernariumSurface.view else {
            return -1
        }
        let screen = UIScreen.main
        return release.path.withCString { releasePath in
            data.path.withCString { dataDisk in
                let request = HuskKernariumRequest(
                    releasePath: releasePath,
                    dataDiskPath: dataDisk,
                    width: UInt32(screen.bounds.width * screen.scale),
                    height: UInt32(screen.bounds.height * screen.scale),
                    dotsPerInch: 320,
                    guestMemoryMiB: mib,
                    guestProcessors: processors,
                    dataGiB: 8
                )
                return HuskKernariumRun(view, request)
            }
        }
    }

    private func onMain(_ body: @escaping () -> Void) {
        DispatchQueue.main.async(execute: body)
    }
}
