// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - where a popup goes

/// The one place a UIKit popup is presented from.
///
/// Every failure of this family looks the same from the log: a popup asked for, no
/// error, nothing on screen. Each one was presented from a controller that was not
/// the thing in front -- the window's root while a screen opened from an icon
/// covered it, or a sheet halfway through dismissing. Resolving the front-most
/// controller in one place, and naming it in the log, keeps that from being
/// rediscovered feature by feature.
@MainActor
enum HuskTop {
    static func present(_ controller: UIViewController, animated: Bool = true) {
        guard let presenter = self.controller() else {
            HuskLog.log("ui", "nothing to present \(type(of: controller)) from")
            return
        }
        HuskLog.log("ui", "presenting \(type(of: controller)) from \(type(of: presenter))")
        presenter.present(controller, animated: animated)
    }

    /// The front-most controller: the screen an icon opened when it is up, then
    /// whatever that is presenting. Never a controller on its way out.
    static func controller() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.flatMap(\.windows).first
        guard let window, let root = window.rootViewController else { return nil }
        var top: UIViewController = root
        // A route is a child of the root, so the root is behind it: a popup asked
        // for by the root would land under the screen the person is looking at.
        if let host = root.children.compactMap({ $0 as? SpringboardRouteHost }).first,
           host.view.window === window, !host.view.isHidden {
            top = host
        }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}

/// The system's file picker, presented from UIKit.
///
/// SwiftUI's `.fileImporter` is attached to a view, and it is known to go quiet -- the picker's Open button
/// does nothing -- when more than one is attached anywhere above or beside it, or when its host view is rebuilt
/// while it is up. This is presented from the topmost view controller instead, with nothing of the view tree
/// involved, and a failure is reported rather than dropped.
///
/// Copies (`asCopy: true`) are the default: on iOS 26/27 the open-in-place picker often never calls back
/// (Open does nothing), especially when files and folders are asked for together, or when the app was
/// installed over usbmuxd/`devicectl`. A folder still has to be opened in place — you cannot copy one —
/// so pass `asCopy: false` and only `.folder` for that case.
@MainActor
enum HuskFilePicker {
    private static var live: Coordinator?

    static func present(types: [UTType] = [.item], multiple: Bool = true, asCopy: Bool = true,
                        onPick: @escaping ([URL]) -> Void, onFail: ((String) -> Void)? = nil,
                        onCancel: (() -> Void)? = nil) {
        if let previous = live {
            previous.replace()
            live = nil
            if let shown = previous.picker, shown.presentingViewController != nil {
                shown.dismiss(animated: false)
            }
        }
        // Files and folders in one sheet: iOS 27 never delivers the pick. Folders cannot be copied.
        let copying = asCopy && !types.contains(where: { $0.conforms(to: .folder) || $0 == .folder })
        HuskLog.log("ui", "file picker: types=\(types.map(\.identifier).joined(separator: ",")) asCopy=\(copying)")
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: copying)
        picker.allowsMultipleSelection = multiple
        if #available(iOS 16.0, *) { picker.shouldShowFileExtensions = true }
        let coordinator = Coordinator(picker: picker, onPick: onPick, onCancel: onCancel)
        picker.delegate = coordinator
        live = coordinator
        guard HuskTop.controller() != nil else {
            live = nil
            onFail?("There is no screen to show the file picker on.")
            onCancel?()
            return
        }
        HuskTop.present(picker)
    }

    private static func clear(_ coordinator: Coordinator) {
        if live === coordinator { live = nil }
    }

    private final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        let onCancel: (() -> Void)?
        weak var picker: UIDocumentPickerViewController?
        private var finished = false
        init(picker: UIDocumentPickerViewController, onPick: @escaping ([URL]) -> Void, onCancel: (() -> Void)?) {
            self.picker = picker
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func replace() {
            guard !finished else { return }
            finished = true
            onCancel?()
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            HuskLog.log("ui", "file picker: \(urls.count) picked: " + urls.map(\.lastPathComponent).joined(separator: ", "))
            finishPick(controller, urls)
        }

        /// iOS 14 and some later builds call only the singular method.
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentAt url: URL) {
            HuskLog.log("ui", "file picker: picked \(url.lastPathComponent)")
            finishPick(controller, [url])
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            HuskLog.log("ui", "file picker: cancelled")
            finishCancel()
        }

        private func finishPick(_ controller: UIDocumentPickerViewController, _ urls: [URL]) {
            guard !finished else { return }
            finished = true
            let pick = onPick
            let cancel = onCancel
            Self.afterPickerGone(controller) {
                HuskFilePicker.clear(self)
                if urls.isEmpty { cancel?(); return }
                pick(urls)
            }
        }

        private func finishCancel() {
            guard !finished else { return }
            finished = true
            HuskFilePicker.clear(self)
            onCancel?()
        }

        /// The system usually dismisses the picker itself. Dismiss only that controller, never its presenter:
        /// dismissing the presenter after the first pick tore down the game and the next import did nothing.
        private static func afterPickerGone(_ controller: UIViewController, _ work: @escaping () -> Void) {
            let run = { DispatchQueue.main.async(execute: work) }
            if controller.presentingViewController != nil, !controller.isBeingDismissed {
                controller.dismiss(animated: true, completion: run)
            } else {
                run()
            }
        }
    }
}

extension View {
    /// Present the file picker when `isPresented` turns true (and turn it back off), calling `onPick` with what was chosen.
    func huskFilePicker(isPresented: Binding<Bool>, types: [UTType] = [.item], multiple: Bool = true,
                        asCopy: Bool = true, onPick: @escaping ([URL]) -> Void) -> some View {
        onChange(of: isPresented.wrappedValue) { shown in
            guard shown else { return }
            isPresented.wrappedValue = false
            HuskFilePicker.present(types: types, multiple: multiple, asCopy: asCopy, onPick: onPick)
        }
    }
}
