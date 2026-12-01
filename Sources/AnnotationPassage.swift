import SwiftUI

// PDF text layers often insert a newline at each printed line. Keep blank paragraph
// boundaries and let the card width determine where each paragraph wraps.
func reflowPassage(_ text: String) -> String {
    guard text.contains(where: { $0.isNewline }) else { return text }
    let lines = text.replacingOccurrences(of: #"[ \t]*(?:\r\n?|\n)[ \t]*"#, with: "\n", options: .regularExpression)
    let cjk = #"\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}\u3000-\u303F\uFF00-\uFFEF"#
    let tightWrap = #"(?<=[-\#(cjk)])\n(?=\S)|(?<=\S)\n(?=[\#(cjk)])"#
    return lines
        .replacingOccurrences(of: #"\u00AD\n(?=\S)"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: tightWrap, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"(?<=\S)\n(?=\S)"#, with: " ", options: .regularExpression)
}

private func justifiedText(_ text: String, size: CGFloat) -> NSAttributedString {
    let style = NSMutableParagraphStyle()
    style.alignment = .justified
    style.lineSpacing = 3
    return NSAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor, .paragraphStyle: style
    ])
}

private struct PlainPassageText: NSViewRepresentable {
    let text: String
    let fontSize: CGFloat
    let lineLimit: Int
    let selectable: Bool

    final class TextView: NSTextView {
        override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
        override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
            let ranges = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
            guard type == .string, !ranges.isEmpty else { return false }
            let source = string as NSString
            return pboard.setString(ranges.map(source.substring(with:)).joined(separator: "\n"), forType: .string)
        }
    }

    func makeNSView(context: Context) -> NSTextView {
        let view = TextView()
        view.isEditable = false
        view.isRichText = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateNSView(_ view: NSTextView, context: Context) {
        if view.isSelectable != selectable { view.isSelectable = selectable }
        view.identifier = selectable ? AnnotationPassage.selectionID : nil
        view.textContainer?.maximumNumberOfLines = lineLimit
        guard view.string != text || view.font?.pointSize != fontSize else { return }
        view.textStorage?.setAttributedString(justifiedText(text, size: fontSize))
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0, let manager = nsView.layoutManager,
              let container = nsView.textContainer else { return nil }
        container.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(manager.usedRect(for: container).height))
    }
}

private struct JustifiedLabel: NSViewRepresentable {
    let text: String
    let fontSize: CGFloat
    let lineLimit: Int

    func makeNSView(context: Context) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "")
        label.alignment = .justified
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
    func updateNSView(_ label: NSTextField, context: Context) {
        label.maximumNumberOfLines = lineLimit
        label.cell?.truncatesLastVisibleLine = lineLimit > 0
        guard label.stringValue != text || label.font?.pointSize != fontSize else { return }
        label.attributedStringValue = justifiedText(text, size: fontSize)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0, let cell = nsView.cell else { return nil }
        let size = cell.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(size.height))
    }
}

struct AnnotationPassage: View {
    let text: String
    let scale: Double
    var plainText = false
    static let selectionID = NSUserInterfaceItemIdentifier("folio.annotation.plainText")
    @State private var expanded = false
    @State private var visibleHeight: CGFloat = 0
    @State private var measuredHeight: CGFloat = 0
    @State private var mathHeight: CGFloat = 0
    @Environment(\.colorScheme) private var scheme
    private var fontSize: CGFloat { 15 * scale }
    private var mathPreviewHeight: CGFloat { ceil(fontSize * 1.45 * 5) }
    private var formulaPage: URL? {
        !plainText && MathAnswer.mayContainFormula(text) ? MathAnswer.page : nil
    }

    private func passage(_ content: String, limit: Int?, selectable: Bool = false) -> some View {
        Group {
            if plainText {
                PlainPassageText(text: content, fontSize: fontSize, lineLimit: limit ?? 0, selectable: selectable)
            } else {
                JustifiedLabel(text: content, fontSize: fontSize, lineLimit: limit ?? 0)
            }
        }.fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var disclosure: some View {
        Button { expanded.toggle() } label: {
            HStack(spacing: 4) {
                Text(expanded ? bilingual("收起全文", "Show less") : bilingual("展开全文", "Show full text"))
                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold))
            }.font(.system(size: 13, weight: .medium)).padding(.vertical, 3)
        }.buttonStyle(ReaderButtonStyle()).foregroundStyle(PaperStyle.accent)
    }
    var body: some View {
        let content = plainText ? reflowPassage(text) : text
        let page = formulaPage
        let overflows = page != nil && mathHeight > 0 ? mathHeight > mathPreviewHeight : abs(measuredHeight - visibleHeight) > 1
        VStack(alignment: .leading, spacing: 3) {
            if expanded && overflows { disclosure }
            ZStack(alignment: .topLeading) {
                if page == nil || mathHeight == 0 {
                    passage(content, limit: expanded ? nil : 5, selectable: plainText)
                        .allowsHitTesting(plainText)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visibleHeight = $0 }
                        .background(alignment: .topLeading) {
                            // One extra line detects truncation without laying out the full excerpt.
                            passage(content, limit: expanded ? 5 : 6)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measuredHeight = $0 }
                                .hidden().allowsHitTesting(false).accessibilityHidden(true)
                        }
                }
                if let page {
                    MathSurface(page: page, text: text, dark: scheme == .dark, height: $mathHeight, passageSize: fontSize)
                        .frame(height: max(1, expanded ? mathHeight : min(mathPreviewHeight, mathHeight)))
                        .opacity(mathHeight > 0 ? 1 : 0)
                }
            }
            if !expanded && overflows { disclosure }
        }
    }
}
