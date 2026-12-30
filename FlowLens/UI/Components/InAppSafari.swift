import SwiftUI
import UIKit
import SafariServices

/// Presents a URL inside the app with `SFSafariViewController`.
///
/// The certificate / Wi-Fi profile install flow used to hand the URL to the
/// system Safari app, which pushed FlowLens to the background — and iOS suspends
/// backgrounded apps within seconds, so the loopback helper server could die
/// before Safari finished downloading the `.mobileconfig`. Presenting Safari
/// *inside* FlowLens keeps the app in the foreground the whole time, so the
/// helper server (and the capture proxy) always answer, and iOS still shows its
/// native "This website is trying to download a configuration profile" prompt
/// because SFSafariViewController has been able to hand profiles to the profile
/// installer since iOS 11.3.
///
/// It presents on top of whatever FlowLens is currently showing — onboarding
/// cover, settings stack, sheets — so a single call site works everywhere.
enum InAppBrowser {
    static func present(_ url: URL, onClose: (() -> Void)? = nil) {
        DispatchQueue.main.async {
            guard let window = keyWindow(), var top = window.rootViewController else { return }
            while let next = top.presentedViewController, !next.isBeingDismissed {
                top = next
            }

            // Already showing a browser? Swap it for the new URL.
            if let existing = top as? SFSafariViewController {
                existing.dismiss(animated: false) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        presentController(url: url, from: window.rootViewController, onClose: onClose)
                    }
                }
                return
            }
            presentController(url: url, from: top, onClose: onClose)
        }
    }

    private static func presentController(url: URL, from presenter: UIViewController?, onClose: (() -> Void)?) {
        guard var top = presenter else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        let config = SFSafariViewController.Configuration()
        config.entersReaderIfAvailable = false
        config.barCollapsingEnabled = false
        let vc = ProfileSafariController(url: url, configuration: config)
        vc.onClose = onClose
        vc.modalPresentationStyle = .fullScreen
        vc.dismissButtonStyle = .close
        vc.preferredControlTintColor = UIColor(FL.accent)
        top.present(vc, animated: true)
    }

    private static func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        return active?.windows.first(where: { $0.isKeyWindow }) ?? active?.windows.first
    }
}

/// `SFSafariViewController` that reports when the user closes it, so FlowLens
/// can re-check certificate trust the moment they come back.
final class ProfileSafariController: SFSafariViewController, SFSafariViewControllerDelegate {
    var onClose: (() -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
    }

    func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        onClose?()
    }
}
