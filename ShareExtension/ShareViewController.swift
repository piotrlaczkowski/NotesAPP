import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
typealias ShareController = UIViewController
#else
import AppKit
typealias ShareController = NSViewController
#endif

final class ShareViewController: ShareController {
    private var started = false

    #if os(macOS)
    override func loadView() { view = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 150)) }
    override func viewDidAppear() { super.viewDidAppear(); begin() }
    #else
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); begin() }
    #endif

    private func begin() {
        guard !started else { return }
        started = true
        show("Saving to your library…", failed: false)
        Task { @MainActor in
            do {
                let item = try await sharedItem()
                let file = try CaptureInbox.enqueue(item, in: CaptureInbox.sharedDirectory())
                #if os(macOS)
                // Opening a document grants the containing app access to this sandboxed capture.
                let host = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                let config = NSWorkspace.OpenConfiguration()
                config.activates = false
                let pending = try CaptureInbox.files(in: file.deletingLastPathComponent())
                _ = try await NSWorkspace.shared.open(pending, withApplicationAt: host, configuration: config)
                #else
                _ = file
                #endif
                extensionContext?.completeRequest(returningItems: nil)
            } catch {
                show(error.localizedDescription, failed: true)
            }
        }
    }

    private func sharedItem() async throws -> CaptureItem {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let value = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) {
                let text = (value as? URL)?.absoluteString ?? (value as? String) ?? (value as? Data).flatMap { String(data: $0, encoding: .utf8) }
                if let text, let url = CaptureItem.webURL(text) { return CaptureItem(url: url) }
            }
        }
        var sharedText = items.compactMap { $0.attributedContentText?.string }.joined(separator: "\n")
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let value = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil),
               let text = (value as? String) ?? (value as? Data).flatMap({ String(data: $0, encoding: .utf8) }), !text.isEmpty {
                sharedText = text
                break
            }
        }
        let text = sharedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = CaptureItem.webURL(text) { return CaptureItem(url: url) }
        if !text.isEmpty {
            let detector = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
            let url = detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.url.flatMap { CaptureItem.webURL($0.absoluteString) }
            return CaptureItem(url: url, text: text)
        }
        throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSLocalizedDescriptionKey: "Share a web link or selected text to save it."])
    }

    private func show(_ message: String, failed: Bool) {
        let content = VStack(spacing: 14) {
            Image(systemName: failed ? "exclamationmark.circle" : "books.vertical").font(.title)
            Text(message).multilineTextAlignment(.center)
            if failed { Button("Close") { self.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled)) } }
        }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(macOS)
        view = NSHostingView(rootView: content)
        preferredContentSize = NSSize(width: 340, height: 150)
        #else
        children.forEach { $0.willMove(toParent: nil); $0.view.removeFromSuperview(); $0.removeFromParent() }
        let host = UIHostingController(rootView: content)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        #endif
    }
}
