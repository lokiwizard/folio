import SwiftUI
import WebKit

struct MathAnswer: View {
    let text: String
    var streaming = false

    static let page = Bundle.main.url(forResource: "answer", withExtension: "html", subdirectory: "Math")
    // Some providers escape the first hash in a Markdown heading.
    private static func hasHeading(_ text: String) -> Bool {
        text.contains("#") && text.range(of: #"(?m)^ {0,3}\\?#{1,6}[ \t]+"#, options: .regularExpression) != nil
    }

    private static func hasTable(_ text: String) -> Bool {
        text.contains("|") && text.range(of: #"(?m)^(?=[^\r\n]*\|)[^\r\n]+\r?\n {0,3}\|?[ \t]*:?-+:?(?:[ \t]*\|[ \t]*:?-+:?)*[ \t]*\|?[ \t]*\r?$"#, options: .regularExpression) != nil
    }

    static func containsMarkup(_ text: String) -> Bool {
        hasHeading(text) || text.contains("**") || text.contains("__") || mayContainFormula(text) || hasTable(text)
    }
    static func mayContainFormula(_ text: String) -> Bool {
        if text.contains(#"\("#) || text.contains(#"\["#) { return true }
        guard let first = text.firstIndex(of: "$") else { return false }
        return text[text.index(after: first)...].contains("$")
    }

    static func nativeEmphasis(_ text: String) -> AttributedString? {
        guard text.contains("**") || text.contains("__"),
              !text.contains("$"), !text.contains(#"\("#), !text.contains(#"\["#), !hasHeading(text), !hasTable(text),
              let rich = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return nil }
        let visible = String(rich.characters)
        // Fall back to the math-aware renderer for delimiter pairs Foundation leaves in CJK prose.
        return visible.contains("**") || visible.contains("__") ? nil : rich
    }
    var body: some View {
        if !streaming, let rich = Self.nativeEmphasis(text) {
            Text(rich).textSelection(.enabled).font(InspectorType.reading).lineSpacing(4)
        } else if let page = Self.page, Self.containsMarkup(text) {
            TypesetAnswer(page: page, text: text)
        } else {
            Text(verbatim: text).textSelection(.enabled).font(InspectorType.reading).lineSpacing(4)
        }
    }
}

private struct TypesetAnswer: View {
    let page: URL
    let text: String
    @Environment(\.colorScheme) private var scheme
    @State private var height: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            MathSurface(page: page, text: text, dark: scheme == .dark, height: $height)
                .frame(maxWidth: .infinity).frame(height: max(1, height))
            if height == 0 {
                Text(verbatim: text).textSelection(.enabled).font(InspectorType.reading).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct MathSurface: NSViewRepresentable {
    let page: URL
    let text: String
    let dark: Bool
    @Binding var height: CGFloat
    var passageSize: CGFloat = 0
    static let passageIdentifier = NSUserInterfaceItemIdentifier("folio.annotation.formula")

    // All formula views display bundled, offline resources in the same ephemeral store.
    private static let formulaStore = WKWebsiteDataStore.nonPersistent()
    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.formulaStore
        config.userContentController.add(context.coordinator, name: "answerHeight")
        let view = WKWebView(frame: .zero, configuration: config)
        if passageSize > 0 { view.identifier = Self.passageIdentifier }
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = context.coordinator
        view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        let state = context.coordinator
        state.source = text
        state.dark = dark
        state.passageSize = passageSize
        state.update(view)
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "answerHeight")
        view.navigationDelegate = nil
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var source = ""
        var dark = false
        var passageSize: CGFloat = 0
        private var rendered: String?
        private var renderedDark = false
        private var renderedSize: CGFloat = 0
        private var ready = false
        private var inFlight = false
        private var hasContent = false
        private let height: Binding<CGFloat>
        init(height: Binding<CGFloat>) { self.height = height }
        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            rendered = nil
            update(view)
        }
        func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
            ready = false
            inFlight = false
            hasContent = false
            height.wrappedValue = 0
            view.reload()
        }
        func update(_ view: WKWebView) {
            guard ready, !inFlight, source != rendered || dark != renderedDark || passageSize != renderedSize else { return }
            rendered = source
            renderedDark = dark
            renderedSize = passageSize
            inFlight = true
            // An offscreen or newly attached WebKit view may defer ResizeObserver until the
            // next scroll. Measure the first rendered content in the same JavaScript call.
            view.callAsyncJavaScript("""
                renderAnswer(source, dark, size);
                const box = document.getElementById("answer").getBoundingClientRect();
                return box.width > 0 ? Math.ceil(box.height) : 0;
                """, arguments: ["source": source, "dark": dark, "size": passageSize],
                in: nil, in: .page) { [weak self, weak view] result in
                    guard let self, let view else { return }
                    self.inFlight = false
                    switch result {
                    case .success(let value):
                        self.hasContent = true
                        if let measured = value as? Double { self.setHeight(measured) }
                    case .failure:
                        self.hasContent = false
                        self.height.wrappedValue = 0
                    }
                    self.update(view)
                }
        }
        private func setHeight(_ measured: Double) {
            guard measured > 0, measured.isFinite, height.wrappedValue != CGFloat(measured) else { return }
            height.wrappedValue = CGFloat(measured)
        }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard hasContent, message.frameInfo.isMainFrame, let measured = message.body as? Double,
                  let view = message.webView, view.bounds.width > 0 else { return }
            setHeight(measured)
        }
    }
}
