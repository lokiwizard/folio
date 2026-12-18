import SwiftUI

extension PinColor {
    init?(hex: String) {
        let text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = text.dropFirst(text.hasPrefix("#") ? 1 : 0)
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit),
              let value = UInt32(digits, radix: 16) else { return nil }
        self.init(rgb: value)
    }
    var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
}

struct HighlightSwatch: Identifiable {
    let id: PinColor
    let chinese: String
    let english: String
    var title: String { bilingual(chinese, english) }

    private init(_ rgb: UInt32, _ chinese: String, _ english: String) {
        id = PinColor(rgb: rgb)
        self.chinese = chinese
        self.english = english
    }
    static let all: [Self] = [
        .init(0xE87A70, "红色", "Red"),      .init(0xEE9658, "橙色", "Orange"),
        .init(0xE8B84A, "黄色", "Yellow"),   .init(0xDDCF58, "柠檬黄", "Lemon"),
        .init(0xAAC65C, "青柠绿", "Lime"),   .init(0x70B37D, "绿色", "Green"),
        .init(0x43B594, "薄荷绿", "Mint"),   .init(0x33A6A4, "青色", "Teal"),
        .init(0x67C6DE, "天蓝色", "Sky"),    .init(0x63A3D6, "蓝色", "Blue"),
        .init(0x728DDA, "靛蓝色", "Indigo"), .init(0x8C80D7, "鸢尾紫", "Iris"),
        .init(0xAD8AD1, "紫色", "Purple"),   .init(0xCE7BC6, "兰紫色", "Orchid"),
        .init(0xE784A7, "粉色", "Pink"),     .init(0xCD6579, "莓红色", "Berry"),
        .init(0xB99069, "棕色", "Brown"),    .init(0x94A3B5, "蓝灰色", "Slate")
    ]

    static func next(for tags: [SemanticTag]) -> PinColor {
        let used = Set(tags.compactMap { PinColor($0.color) })
        return all.first { !used.contains($0.id) }?.id ?? all[tags.count % all.count].id
    }
}

extension Reader {
    func addTag(named name: String, color: PinColor) -> SemanticTag {
        var tag = SemanticTag(name: name, ink: .blue)
        tag.setColor(color)
        prefs.tags.append(tag)
        persistPreferences()
        return tag
    }
}

struct HighlightPalette: View {
    let existingName: String?
    let applyHighlight: Bool
    let save: (String, PinColor) -> Void
    @State private var name = ""
    @State private var selection: PinColor
    @State private var hexDraft: String?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var naming: Bool

    init(tag: SemanticTag? = nil, tags: [SemanticTag], applyHighlight: Bool = false,
         save: @escaping (String, PinColor) -> Void) {
        existingName = tag?.displayName
        self.applyHighlight = applyHighlight
        self.save = save
        _selection = State(initialValue: tag.flatMap { PinColor($0.color) } ?? HighlightSwatch.next(for: tags))
    }
    private var title: String { existingName ?? name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var invalidHex: Bool { hexDraft.map { PinColor(hex: $0) == nil } ?? false }

    private func choose(_ color: PinColor) {
        selection = color
        hexDraft = nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Circle().fill(Color(nsColor: selection.color)).frame(width: 14, height: 14)
                Text(existingName ?? bilingual("新建标签", "New tag")).font(uiFont(16, weight: .semibold)).lineLimit(2)
            }
            if existingName == nil {
                TextField(L("标签名称"), text: $name).focused($naming).textFieldStyle(.roundedBorder)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 7) {
                ForEach(HighlightSwatch.all) { swatch in
                    let active = selection == swatch.id
                    Button { choose(swatch.id) } label: {
                        Circle().fill(Color(nsColor: swatch.id.color)).frame(width: 26, height: 26)
                            .overlay { if active { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.black) } }
                            .frame(width: 34, height: 34).contentShape(Circle())
                    }.buttonStyle(ReaderButtonStyle(radius: 17)).help(swatch.title).accessibilityLabel(swatch.title)
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            HStack {
                ColorPicker(L("自选颜色"), selection: Binding(
                    get: { Color(nsColor: selection.color) },
                    set: { if let rgb = PinColor(NSColor($0)) { choose(rgb) } }
                ), supportsOpacity: false)
                Spacer()
                TextField("#RRGGBB", text: Binding(get: { hexDraft ?? selection.hex }, set: { text in
                    hexDraft = text
                    if let color = PinColor(hex: text) { selection = color }
                }))
                .textFieldStyle(.roundedBorder).frame(width: 96)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(invalidHex ? Color.red : Color.primary)
                .accessibilityLabel(bilingual("十六进制颜色值", "Hex color"))
                .help(bilingual("输入六位色值，如 #43B594", "Enter six hex digits, e.g. #43B594"))
            }
            Divider()
            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(applyHighlight ? bilingual("创建并高亮", "Create & Highlight") : L("保存")) {
                    save(title, selection)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(title.isEmpty || invalidHex)
            }
        }.padding(20).frame(width: 316).onAppear { naming = existingName == nil }
    }
}
