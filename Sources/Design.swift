import SwiftUI

// One place for interface metrics, so the text-size setting reaches every control.
enum UIMetrics {
    static let scales: [Double] = [1, 1.1, 1.25]
    private static let lock = NSLock()
    private static var current: CGFloat = 1
    static var scale: CGFloat {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
    static func apply(_ value: Double) { scale = scales.contains(value) ? CGFloat(value) : 1 }
}

func uiFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
    .system(size: size * UIMetrics.scale, weight: weight)
}

enum PaperStyle {
    static let paper = Color(nsColor: .windowBackgroundColor)
    static let surface = Color(nsColor: .controlBackgroundColor)
    static let text = Color(nsColor: .labelColor)
    static let muted = Color(nsColor: .secondaryLabelColor)
    static let line = Color(nsColor: .separatorColor)
    static let accent = Color(nsColor: .controlAccentColor)
    static let sidebar = Color(nsColor: NSColor(name: nil) { appearance in
        NSColor(white: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.15 : 0.95, alpha: 1)
    })
    static let tint = accent.opacity(0.10)

}

private struct HoverHighlight: ViewModifier {
    let radius: CGFloat
    var pressed = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var fill: Double {
        guard enabled else { return 0 }
        let base = pressed ? 0.10 : (hovered ? 0.06 : 0)
        return base * (contrast == .increased ? 1.7 : 1)
    }

    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.primary.opacity(fill))
                .animation(reduceMotion || pressed ? nil : .easeOut(duration: 0.09), value: fill)
                .allowsHitTesting(false).accessibilityHidden(true)
        }.overlay {
            if focused && enabled {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(PaperStyle.accent, lineWidth: 2)
                    .padding(-1.5)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }.onHover { hovered = $0 }
    }
}

struct ReaderButtonStyle: ButtonStyle {
    var radius: CGFloat = 6
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
            .modifier(HoverHighlight(radius: radius, pressed: configuration.isPressed))
    }
}

struct GlyphButton: View {
    var symbol: String
    var title: String
    var active = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(uiFont(14, weight: .medium))
                .frame(width: 30, height: 29)
                .foregroundStyle(active ? PaperStyle.accent : PaperStyle.text)
                .background(active ? PaperStyle.tint : .clear,
                            in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(ReaderButtonStyle()).help(title).accessibilityLabel(title)
    }
}
struct SectionEmpty: View {
    var symbol: String
    var title: String
    var detail: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(uiFont(24, weight: .regular))
                .foregroundStyle(.secondary).padding(.bottom, 2).accessibilityHidden(true)
            Text(title).font(uiFont(16, weight: .semibold))
            if !detail.isEmpty { Text(detail).font(uiFont(14)).foregroundStyle(PaperStyle.muted).multilineTextAlignment(.center).lineSpacing(3) }
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.bordered).padding(.top, 4)
            }
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
struct SidebarTabs<Item: Hashable>: View {
    let items: [Item]
    let selection: Item
    let title: (Item) -> String
    var count: (Item) -> Int? = { _ in nil }
    let select: (Item) -> Void

    var body: some View {
        let labels = items.map { item in
            let value = count(item) ?? 0
            return value > 0 ? "\(title(item))  \(value)" : title(item)
        }
        SidebarSegments(labels: labels, selected: items.firstIndex(of: selection) ?? -1) { index in
            if items.indices.contains(index) { select(items[index]) }
        }.frame(maxWidth: .infinity)
            .padding(.horizontal, 9).padding(.vertical, 10)
    }
}

private struct SidebarSegments: NSViewRepresentable {
    let labels: [String]
    let selected: Int
    let select: (Int) -> Void

    final class Coordinator: NSObject {
        var select: (Int) -> Void
        init(select: @escaping (Int) -> Void) { self.select = select }
        @objc func changed(_ control: NSSegmentedControl) { select(control.selectedSegment) }
    }
    func makeCoordinator() -> Coordinator { Coordinator(select: select) }
    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.controlSize = .large
        control.segmentStyle = .rounded
        control.segmentDistribution = .fillEqually
        control.trackingMode = .selectOne
        control.target = context.coordinator
        control.action = #selector(Coordinator.changed(_:))
        return control
    }
    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.select = select
        if control.segmentCount != labels.count { control.segmentCount = labels.count }
        for (index, label) in labels.enumerated() where control.label(forSegment: index) != label {
            control.setLabel(label, forSegment: index)
        }
        if control.selectedSegment != selected { control.selectedSegment = selected }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        let ideal = nsView.intrinsicContentSize
        return CGSize(width: proposal.width ?? ideal.width, height: ideal.height)
    }
}

private struct SidebarSurfaceStyle: ViewModifier {
    let field: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let strong = contrast == .increased
        if field {
            content
                .background(Color.primary.opacity(strong ? 0.09 : 0.045), in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(strong ? 0.32 : 0.07), lineWidth: strong ? 1 : 0.6).allowsHitTesting(false) }
        } else {
            content
                .background(PaperStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(strong ? 0.32 : 0.09), lineWidth: strong ? 1 : 0.7).allowsHitTesting(false) }
                .shadow(color: .black.opacity(0.035), radius: 2, y: 1)
        }
    }
}

extension View {
    func hoverHighlight(radius: CGFloat = 6) -> some View {
        modifier(HoverHighlight(radius: radius))
    }

    func sidebarCardSurface() -> some View {
        modifier(SidebarSurfaceStyle(field: false))
    }
    func sidebarFieldSurface() -> some View {
        modifier(SidebarSurfaceStyle(field: true))
    }
}
