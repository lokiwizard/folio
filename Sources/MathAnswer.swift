import SwiftUI
import WebKit

struct MathAnswer: View {
    let text: String
    var streaming = false
    var pasteboard: NSPasteboard = .general
    var language = UIStrings.language
    var fontSize = 15.5 * UIMetrics.scale

    static let page = Bundle.main.url(forResource: "answer", withExtension: "html", subdirectory: "Math")
    // Some providers escape the first hash in a Markdown heading.
    private static func hasHeading(_ text: String) -> Bool {
        text.contains("#") && text.range(of: #"(?m)^ {0,3}\\?#{1,6}[ \t]+"#, options: .regularExpression) != nil
    }

    private static func hasTable(_ text: String) -> Bool {
        text.contains("|") && text.range(of: #"(?m)^(?=[^\r\n]*\|)[^\r\n]+\r?\n {0,3}\|?[ \t]*:?-+:?(?:[ \t]*\|[ \t]*:?-+:?)*[ \t]*\|?[ \t]*\r?$"#, options: .regularExpression) != nil
    }

    private static func hasCode(_ text: String) -> Bool {
        text.contains("`") || text.contains("~~~")
    }
    static func containsMarkup(_ text: String) -> Bool {
        hasCode(text) || hasHeading(text) || text.contains("**") || text.contains("__") || mayContainFormula(text) || hasTable(text)
    }
    static func mayContainFormula(_ text: String) -> Bool {
        if text.contains(#"\("#) || text.contains(#"\["#) { return true }
        guard let first = text.firstIndex(of: "$") else { return false }
        return text[text.index(after: first)...].contains("$")
    }

    static func nativeEmphasis(_ text: String) -> AttributedString? {
        guard !hasCode(text), text.contains("**") || text.contains("__"),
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
            TypesetAnswer(page: page, text: text, pasteboard: pasteboard, language: language, fontSize: fontSize)
        } else {
            Text(verbatim: text).textSelection(.enabled).font(InspectorType.reading).lineSpacing(4)
        }
    }
}

private struct TypesetAnswer: View {
    let page: URL
    let text: String
    let pasteboard: NSPasteboard
    let language: InterfaceLanguage
    let fontSize: CGFloat
    @Environment(\.colorScheme) private var scheme
    @State private var height: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            MathSurface(page: page, text: text, dark: scheme == .dark, height: $height, pasteboard: pasteboard,
                        language: language, answerSize: fontSize)
                .frame(maxWidth: .infinity).frame(height: max(1, height))
            if height == 0 {
                Text(verbatim: text).textSelection(.enabled).font(InspectorType.reading).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private final class AnswerWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct MathSurface: NSViewRepresentable {
    let page: URL
    let text: String
    let dark: Bool
    @Binding var height: CGFloat
    var passageSize: CGFloat = 0
    var pasteboard: NSPasteboard = .general
    var language = UIStrings.language
    var answerSize = 15.5 * UIMetrics.scale
    static let passageIdentifier = NSUserInterfaceItemIdentifier("folio.annotation.formula")

    // All formula views display bundled, offline resources in the same ephemeral store.
    private static let formulaStore = WKWebsiteDataStore.nonPersistent()
    func makeCoordinator() -> Coordinator { Coordinator(height: $height, pasteboard: pasteboard) }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.formulaStore
        config.userContentController.add(context.coordinator, name: "answerHeight")
        config.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "copyCode")
        let view = AnswerWebView(frame: .zero, configuration: config)
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = context.coordinator
        view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        let state = context.coordinator
        state.source = text
        state.dark = dark
        // SwiftUI can reuse a WebKit view across answer and verbatim passage updates.
        state.passage = passageSize > 0
        view.identifier = state.passage ? Self.passageIdentifier : nil
        state.size = passageSize > 0 ? passageSize : answerSize
        state.language = language
        state.update(view)
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "answerHeight")
        view.configuration.userContentController.removeScriptMessageHandler(forName: "copyCode", contentWorld: .page)
        view.navigationDelegate = nil
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
        var source = ""
        var dark = false
        var passage = false
        var size: CGFloat = 0
        var language = UIStrings.language
        private var renderedLanguage: InterfaceLanguage?
        private var rendered: String?
        private var renderedDark = false
        private var renderedPassage = false
        private var renderedSize: CGFloat = 0
        private var ready = false
        private var inFlight = false
        private var hasContent = false
        private let height: Binding<CGFloat>
        private let pasteboard: NSPasteboard
        init(height: Binding<CGFloat>, pasteboard: NSPasteboard) {
            self.height = height
            self.pasteboard = pasteboard
        }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                                   replyHandler: @escaping (Any?, String?) -> Void) {
            guard !passage, message.name == "copyCode", message.frameInfo.isMainFrame, message.webView?.url == MathAnswer.page,
                  let code = message.body as? String, !code.isEmpty else { replyHandler(false, nil); return }
            pasteboard.clearContents()
            replyHandler(pasteboard.setString(code, forType: .string), nil)
        }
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
            guard ready, !inFlight, source != rendered || dark != renderedDark || passage != renderedPassage ||
                    size != renderedSize || language != renderedLanguage else { return }
            rendered = source
            renderedDark = dark
            renderedPassage = passage
            renderedSize = size
            renderedLanguage = language
            inFlight = true
            // An offscreen or newly attached WebKit view may defer ResizeObserver until the
            // next scroll. Measure the first rendered content in the same JavaScript call.
            view.callAsyncJavaScript("""
                renderAnswer(source, dark, passage, size, language);
                const box = document.getElementById("answer").getBoundingClientRect();
                return box.width > 0 ? Math.ceil(box.height) : 0;
                """, arguments: ["source": source, "dark": dark, "size": size, "language": language.rawValue,
                                 "passage": passage],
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
