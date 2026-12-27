// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import UIKit

/// Which way the app may turn. The app follows the device, except while a landscape game is on screen:
/// Geometry Dash is a landscape game, and a fixed-size surface cannot follow a rotation.
enum HuskOrientation {
    static var standard: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : [.portrait, .landscapeLeft, .landscapeRight]
    }
    static var mask: UIInterfaceOrientationMask = standard

    /// Allow only `new`, and turn the screen to it if it is not already there.
    ///
    /// A game's screen asks as it appears, while its full-screen cover is still being presented, and iOS can refuse then
    /// ("Supported: portrait") because it has not yet asked the cover what it allows. So a refusal is retried a few times,
    /// a moment apart, for as long as `new` is still what is wanted.
    @MainActor static func set(_ new: UIInterfaceOrientationMask, attempt: Int = 0) {
        mask = new
        guard #available(iOS 16, *) else {
            // iOS 15 asks the view controllers again when the device turns; nudge it to ask now
            UIViewController.attemptRotationToDeviceOrientation()
            return
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            var vc = scene.keyWindow?.rootViewController
            while let v = vc { v.setNeedsUpdateOfSupportedInterfaceOrientations(); vc = v.presentedViewController }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: new)) { error in
                HuskLog.log("ui", "orientation change refused (attempt \(attempt + 1)): \(error.localizedDescription)")
                guard attempt < 5 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if mask == new { set(new, attempt: attempt + 1) }
                }
            }
        }
    }
}

final class HuskAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        HuskOrientation.mask
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // The download session reconnects to whatever was running before Husk was closed or relaunched in the background.
        _ = Downloads.shared
        return true
    }

    /// iOS woke Husk because background downloads finished or need attention: handle them, then say so.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == Downloads.sessionID else { completionHandler(); return }
        HuskLog.log("downloads", "woken for background download events")
        Downloads.shared.backgroundCompletion = completionHandler
    }
}

#if !TRIPTYCH_EMBED
@main
struct HuskApp: App {
    @UIApplicationDelegateAdaptor(HuskAppDelegate.self) private var appDelegate

    init() { HuskBoot.run() }

    var body: some Scene {
        WindowGroup { HuskRootView() }
    }
}
#endif

private final class HuskBundleToken {}

extension Bundle {
    static let husk = Bundle(for: HuskBundleToken.self)

    static func huskResourcePath(_ name: String, ofType ext: String? = nil, inDirectory sub: String? = nil) -> String? {
        husk.path(forResource: name, ofType: ext, inDirectory: sub)
            ?? main.path(forResource: name, ofType: ext, inDirectory: sub)
    }

    static func huskSubdirectory(_ name: String) -> String? {
        for bundle in [husk, main] {
            if let p = bundle.resourcePath.map({ $0 + "/" + name }),
               FileManager.default.fileExists(atPath: p) {
                return p
            }
        }
        return nil
    }

    static func huskPrivateFrameworkFile(_ relative: String) -> String {
        for bundle in [main, husk] {
            if let fw = bundle.privateFrameworksPath {
                let candidate = fw + "/" + relative
                if FileManager.default.fileExists(atPath: candidate) { return candidate }
            }
        }
        return (main.privateFrameworksPath ?? "") + "/" + relative
    }
}

/// Start-up work, shared by the Husk app and by hosts that embed Husk
/// (Triptych loads HuskRuntime.framework as a dynamic library and calls the C entry points below).
@MainActor
enum HuskBoot {
    private static var done = false

    static func run() {
        if done { return }
        done = true
        // Order matters. HuskLog redirects stderr, so anything that logs before
        // this point is lost -- and the JIT path is exactly what we cannot afford
        // to lose the first line of.
        HuskLog.start()
        HuskLog.logFootprint("app-launch")
        _ = Downloads.shared
        // Before anything asks a debugger for anything: was this process already marked as debugged (a jailbreak that allows JIT in apps)?
        JITBootstrap.noteLaunchState()
        HuskLog.log("jit", "debugged at launch: \(JITBootstrap.debuggedAtLaunch); TrollStore install: \(JITBootstrap.isInstalledWithTrollStore); jailbreak: \(JITBootstrap.isJailbroken); can grant its own JIT: \(JITBootstrap.canGrantOwnJIT)")

        // Then the trap guard: without it, any brk we issue when StikDebug is
        // absent kills the process outright rather than returning an error.
        JITBootstrap.installTrapGuard()

        // Android no longer starts by itself unless someone turns that on: once, for everyone who had it from the old default.
        let d = UserDefaults.standard
        if !d.bool(forKey: "husk.autoStart.offByDefault") {
            d.set(false, forKey: "husk.autoStart")
            d.set(true, forKey: "husk.autoStart.offByDefault")
        }
        // Copies of shared APKs that were never placed.
        IncomingFiles.clearLeftovers()

        // Game controllers, for the games the native runtime runs.
        Task { @MainActor in HuskGamepads.shared.start() }
    }
}

struct HuskRootView: View {
    var body: some View {
        ContentView()
            // An APK shared to Husk, or opened in it from Files.
            .onOpenURL { url in
                HuskBoot.handleURL(url)
            }
    }
}

extension HuskBoot {
    @discardableResult
    static func handleURL(_ url: URL) -> Bool {
        // husk://open_app?unique_identifier=… from a Home Screen clip; anything else may be a shared APK
        if GameLink.handle(url) { return true }
        if SigningCertificate.shared.handle(url) { return true }   // husk://certificate from SideStore / AltStore
        if AppClip.handle(url) { return true }
        IncomingFiles.shared.receive(url)
        return true
    }
}

// MARK: - Embedding (Triptych)

/// Returns a retained UIViewController that shows Husk. Runs the start-up work once.
@_cdecl("husk_embed_make_root")
public func husk_embed_make_root() -> UnsafeMutableRawPointer {
    MainActor.assumeIsolated {
        HuskBoot.run()
        let vc = UIHostingController(rootView: HuskRootView())
        return Unmanaged.passRetained(vc as UIViewController).toOpaque()
    }
}

/// Hands a URL (husk://…, a shared .apk) to Husk. Returns 1 if it was used.
@_cdecl("husk_embed_open_url")
public func husk_embed_open_url(_ cstr: UnsafePointer<CChar>) -> Int32 {
    guard let url = URL(string: String(cString: cstr)) else { return 0 }
    return MainActor.assumeIsolated {
        HuskBoot.run()
        return HuskBoot.handleURL(url) ? 1 : 0
    }
}
