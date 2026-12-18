import SwiftUI
import PDFKit

struct NavigationPane: View {
    @ObservedObject var r: Reader
    let paneWidth: CGFloat
    @State private var editing: Bookmark?
    // Thumbnails follow the pane instead of leaving a wide sidebar half empty.
    private var thumbWidth: CGFloat { min(220, max(96, paneWidth - 30)) }
    var body: some View {
        VStack(spacing: 0) {
            SidebarTabs(items: NavigationTab.allCases, selection: r.nav, title: { L($0.rawValue) }, select: { r.nav = $0 })
            Divider()
            switch r.nav {
            case .pages:
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 9) {
                            ForEach(0..<(r.document?.pageCount ?? 0), id: \.self) { i in
                                PageThumb(r: r, index: i, width: thumbWidth).id(i)
                            }
                        }.padding(9)
                    }.onAppear { proxy.scrollTo(r.pageIndex, anchor: .center) }
                        .onChange(of: r.pageIndex) { _, index in proxy.scrollTo(index, anchor: .center) }
                }
            case .outline:
                if let root = r.document?.outlineRoot, root.numberOfChildren > 0 {
                    ScrollView { VStack(alignment: .leading, spacing: 7) { OutlineChildren(r: r, item: root) }.frame(maxWidth: .infinity, alignment: .leading).padding(9) }
                } else { SectionEmpty(symbol: "list.bullet.indent", title: L("没有内置目录"), detail: L("可通过页面或书签定位。")) }
            case .marks:
                if r.state.bookmarks.isEmpty {
                    SectionEmpty(symbol: "bookmark", title: L("还没有书签"), detail: "",
                                 actionTitle: bilingual("添加当前页书签", "Bookmark current page"), action: r.addBookmark)
                }
                else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(r.state.bookmarks) { mark in
                                HStack(spacing: 8) {
                                    Button { r.go(mark.page, point: mark.point) } label: {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(mark.displayName).lineLimit(2)
                                            Text(pageName(mark.page)).font(.caption).foregroundStyle(PaperStyle.muted)
                                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    }.buttonStyle(ReaderButtonStyle())
                                    Menu {
                                        Button(L("重命名")) { editing = mark }
                                        Button(L("删除书签")) { r.state.bookmarks.removeAll { $0.id == mark.id } }
                                    } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                }.padding(11).sidebarCardSurface()
                            }
                        }.padding(9)
                    }
                }
            }
            Spacer(minLength: 0)
        }.background(SidebarSurface(strength: r.glassStrength))
            .sheet(item: $editing) { mark in
            EditTextSheet(title: L("重命名书签"), initial: mark.displayName, multiline: false) { text in
                if let index = r.state.bookmarks.firstIndex(where: { $0.id == mark.id }) { r.state.bookmarks[index].name = text; r.state.bookmarks[index].automatic = false }
            }
        }
    }
}
private struct PageThumb: View {
    @ObservedObject var r: Reader
    let index: Int
    let width: CGFloat
    @State private var image: CGImage?
    var body: some View {
        let request = PageThumbnailRequest(page: index, rotation: r.state.rotations[index], marksRevision: r.thumbnailMarksRevision)
        Button { r.go(index) } label: {
            VStack(spacing: 7) {
                Group {
                    if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
                    else { Rectangle().fill(PaperStyle.surface).aspectRatio(122.0 / 150, contentMode: .fit) }
                }
                .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                .overlay { if r.pageIndex == index { Rectangle().strokeBorder(PaperStyle.accent, lineWidth: 2) } }
                .frame(width: width, height: width * 150 / 122)
                Text(pageName(index)).font(InspectorType.detail.monospacedDigit())
                    .foregroundStyle(r.pageIndex == index ? PaperStyle.accent : PaperStyle.muted)
            }.padding(.vertical, 6).frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(pageName(index)).accessibilityAddTraits(r.pageIndex == index ? .isSelected : [])
            .task(id: request) {
                let result = await r.pageThumbnails?.image(for: request, excerpts: r.state.excerpts, tags: r.prefs.tags, deleted: r.state.deletedHighlights ?? [])
                if !Task.isCancelled { image = result }
            }.onDisappear { image = nil }
    }
}

private struct OutlineChildren: View {
    @ObservedObject var r: Reader
    let item: PDFOutline
    var body: some View {
        ForEach(0..<item.numberOfChildren, id: \.self) { index in
            if let child = item.child(at: index) { OutlineRow(r: r, item: child) }
        }
    }
}
private struct OutlineRow: View {
    @ObservedObject var r: Reader
    let item: PDFOutline
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if item.numberOfChildren > 0 {
                    Button { expanded.toggle() } label: {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption2).frame(width: 13)
                    }.buttonStyle(ReaderButtonStyle()).accessibilityLabel(L("展开或收起章节"))
                }
                Button {
                    if let d = item.destination { r.pdf?.go(to: d) } else if let action = item.action { r.pdf?.perform(action) } else { expanded.toggle() }
                } label: { Text(item.label ?? L("未命名章节")).multilineTextAlignment(.leading).lineLimit(3).padding(.vertical, 4) }.buttonStyle(ReaderButtonStyle())
            }
            if expanded { OutlineChildren(r: r, item: item).padding(.leading, 8) }
        }.padding(.horizontal, 8).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
            .background { if item.parent?.parent == nil { RoundedRectangle(cornerRadius: 9).fill(PaperStyle.surface) } }
    }
}

struct Inspector: View {
    @ObservedObject var r: Reader
    @ObservedObject var drag: CardDrag
    @State private var enlarged: Pin?
    @State private var coloring: Pin?
    @State private var editing: Excerpt?
    @State private var editingPin: Pin?
    @State private var filter: UUID?
    @State private var noteSearch = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarTabs(items: Panel.allCases, selection: r.panel,
                        title: { $0 == .chat ? bilingual("对话", "Chat") : $0 == .notes ? bilingual("批注", "Marks") : L($0.rawValue) },
                        count: { $0 == .notes ? r.state.excerpts.count : $0 == .pins ? r.state.pins.count : r.conversations.count }) { panel in
                if panel == .chat { r.composerOpen = true }
                r.panel = panel
            }
            Group {
                switch r.panel {
                case .pins: pins
                case .notes: notes
                case .chat: ChatPane(r: r)
                }
            }
            if let deletion = r.lastDeletion, deletion.panel == r.panel, drag.placement == nil {
                Divider()
                HStack {
                    Text(L(deletion.panel == .pins ? "便签已删除" : "批注已删除")).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("撤销"), action: r.undoCardDeletion)
                    Button(action: r.dismissCardDeletion) { Image(systemName: "xmark") }
                        .buttonStyle(ReaderButtonStyle()).accessibilityLabel(L("关闭"))
                }.font(InspectorType.detail).padding(.horizontal, 12).frame(height: 36)
            }
        }.background { SidebarSurface(strength: r.glassStrength) }.overlay(alignment: .trailing) {
            if r.panel != .chat {
                TrashMarker(drag: drag, remove: r.deleteCard)
                    .frame(width: CardDeletionFeedback.edgeWidth).frame(maxHeight: .infinity)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }.font(InspectorType.control).frame(maxHeight: .infinity, alignment: .top)
            .onDisappear { drag.cancel() }
            .onChange(of: r.key) { drag.cancel(); enlarged = nil; filter = nil; noteSearch = "" }
            .onChange(of: r.panel) { drag.cancel() }
            .onChange(of: filter) { drag.cancel() }
            .onChange(of: r.prefs.tags) {
                if let filter, !r.prefs.tags.contains(where: { $0.id == filter }) { self.filter = nil }
            }
            .sheet(item: $enlarged) { pin in
                PinDrawingEditor(r: r, reference: r.cardReference(pin.id, in: .pins)) { enlarged = nil }
            }.sheet(item: $coloring) { pin in
                if let key = r.key {
                    PinColorEditor(r: r, reference: CardReference(document: key, list: .pins, id: pin.id))
                }
            }.sheet(item: $editingPin) { pin in
                EditTextSheet(title: L("编辑个人备注"), initial: pin.note ?? "", multiline: true, editorFont: r.memoFont) { text in
                    r.setPinNote(pin.id, text: text)
                }
            }.sheet(item: $editing) { note in
                EditTextSheet(title: L("编辑个人备注"), initial: note.note, multiline: true, editorFont: r.memoFont) { text in
                    r.setNote(note.id, text: text)
                }
            }.onChange(of: r.state.excerpts.count) { old, new in if new > old { filter = nil } }
    }
    @ViewBuilder private var pins: some View {
        if r.state.pins.isEmpty {
            SectionEmpty(symbol: "pin", title: L("还没有便签"), detail: L("用右上角的虚线框选中图表。\n点「固定」后，翻页时也能对照。"))
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(drag.arrange(r.state.pins)) { pin in
                            let ref = r.cardReference(pin.id, in: .pins)
                            SidebarCard(reference: ref, customTitle: pin.customTitle, rename: { r.renameCard(ref, to: $0) },
                                        tint: pin.color, collapsed: pin.collapsed, scale: pin.cardScale ?? 1, setScale: { size in
                                if let i = r.state.pins.firstIndex(where: { $0.id == pin.id }) { r.state.pins[i].cardScale = size }
                            }, toggle: {
                                if let i = r.state.pins.firstIndex(where: { $0.id == pin.id }) { r.state.pins[i].collapsed.toggle() }
                            }, page: pin.source.page, goToPage: { r.go(pin.source) },
                                        memoTitle: pin.note == nil ? bilingual("添加备注", "Add comment") : L("编辑备注"),
                                        editMemo: { editingPin = pin }, drag: drag, commit: r.moveCard) {
                                let title = pin.customTitle ?? L("便签")
                                Text(title).font(InspectorType.control.weight(.semibold)).lineLimit(1).help(title)
                            } content: {
                                if let store = r.pinPreviews {
                                    let page = r.document?.safePage(pin.source.page)
                                    let rotation = r.state.rotations[pin.source.page] ?? page?.rotation ?? 0
                                    let rect = pin.source.rect.intersection(page?.pageRef?.getBoxRect(.cropBox) ?? pin.source.rect)
                                    let ratio = max(1, rect.width) / max(1, rect.height)
                                    PinContent(store: store, pin: pin, rotation: rotation, aspect: rotation % 180 == 0 ? ratio : 1 / ratio,
                                               scale: pin.cardScale ?? 1) { enlarged = pin }
                                        .contextMenu { Button(L("复制图片")) { r.copyPin(pin.id) } }
                                }
                                if let note = pin.note {
                                    SidebarMemo(text: note, date: pin.noteEditedAt, font: r.memoFont) { editingPin = pin }
                                        .padding(.horizontal, 10).padding(.bottom, 10)
                                }
                            } actions: {
                                Button(L("编辑备注")) { editingPin = pin }
                                Button(L("卡片颜色…")) { coloring = pin }
                                moveCommands(ref, ids: r.state.pins.map(\.id))
                                Divider()
                                Button(bilingual("查看与标注图片…", "View and Mark Up Image…")) { enlarged = pin }
                                Button(L("复制图片")) { r.copyPin(pin.id) }
                                Button(L("移除便签")) { r.deleteCard(ref) }
                            }.id(pin.id).transition(.opacity)
                        }
                    }.padding(10)
                }.onChange(of: r.state.pins.count) { old, new in
                    if new > old, let last = r.state.pins.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }
    @ViewBuilder private func moveCommands(_ ref: CardReference, ids: [UUID]) -> some View {
        if let index = ids.firstIndex(of: ref.id) {
            Button(L("上移")) {
                r.moveCard(ref, relativeTo: r.cardReference(ids[index - 1], in: ref.list), after: false)
            }.disabled(index == 0)
            Button(L("下移")) {
                r.moveCard(ref, relativeTo: r.cardReference(ids[index + 1], in: ref.list), after: true)
            }.disabled(index + 1 >= ids.count)
        }
    }
    @ViewBuilder private var notes: some View {
        if r.state.excerpts.isEmpty && !r.highlightsLoaded {
            ProgressView(L("正在读取批注…")).controlSize(.small).padding()
        } else if r.state.excerpts.isEmpty {
            SectionEmpty(symbol: "highlighter", title: L("还没有批注"), detail: L("选中文字并高亮后，可以在批注下写备注。"))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(bilingual("搜索批注…", "Search annotations…"), text: $noteSearch).textFieldStyle(.plain)
                    }.font(InspectorType.detail).padding(.horizontal, 9).frame(height: 29).sidebarFieldSurface()
                    Menu {
                        Picker(L("标签"), selection: $filter) {
                            Text(L("全部标签")).tag(nil as UUID?)
                            ForEach(r.prefs.tags) { tag in Text(tag.displayName).tag(Optional(tag.id)) }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(r.prefs.tags.first { $0.id == filter }?.displayName ?? L("全部标签")).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption2)
                        }.padding(.horizontal, 8).frame(height: 29).sidebarFieldSurface()
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }.padding(.horizontal, 9).padding(.bottom, 10)
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        let entries = r.state.excerpts.filter { entry in
                            (filter == nil || entry.tag == filter) && entry.matches(noteSearch)
                        }
                        ForEach(drag.arrange(entries)) { entry in
                            let tag = r.prefs.tags.first { $0.id == entry.tag }
                            let ref = r.cardReference(entry.id, in: .notes)
                            let size = entry.cardScale ?? 1
                            SidebarCard(reference: ref, customTitle: entry.customTitle, rename: { r.renameCard(ref, to: $0) },
                                        collapsed: entry.collapsed ?? false, scale: size, setScale: { value in
                                if let i = r.state.excerpts.firstIndex(where: { $0.id == entry.id }) { r.state.excerpts[i].cardScale = value }
                            }, toggle: {
                                if let i = r.state.excerpts.firstIndex(where: { $0.id == entry.id }) { r.state.excerpts[i].collapsed = !(entry.collapsed ?? false) }
                            }, page: entry.lines.first?.page, goToPage: {
                                guard let anchor = entry.lines.first else { return }
                                r.setRegionMode(false)
                                r.go(anchor)
                                r.focusHighlight(HighlightHit(id: entry.id, line: anchor))
                            }, memoTitle: entry.note.isEmpty ? bilingual("添加备注", "Add comment") : L("编辑备注"),
                                        editMemo: { editing = entry }, drag: drag, commit: r.moveCard) {
                                HStack(spacing: 6) {
                                    if let tag { Circle().fill(Color(nsColor: tag.color)).frame(width: 7, height: 7) }
                                    else { Image(systemName: "note.text").foregroundStyle(.secondary) }
                                    if let title = entry.customTitle {
                                        Text(title).font(InspectorType.control.weight(.semibold)).lineLimit(1).help(title).layoutPriority(1)
                                        if let tag { Text("· " + tag.displayName).font(InspectorType.detail).foregroundStyle(.secondary).lineLimit(1) }
                                    } else {
                                        Text(tag?.displayName ?? L("批注")).font(InspectorType.detail.weight(.semibold)).lineLimit(1)
                                    }
                                }
                            } content: {
                                VStack(alignment: .leading, spacing: 9) {
                                    if !entry.text.isEmpty {
                                        AnnotationPassage(text: entry.text, scale: size,
                                                          plainText: entry.plainTextLayout == true && r.document?.allowsCopying == true)
                                    }
                                    if !entry.note.isEmpty {
                                        SidebarMemo(text: entry.note, date: entry.noteEditedAt, font: r.memoFont) { editing = entry }
                                    }
                                }.padding(.horizontal, 13).padding(.bottom, 8)
                            } actions: {
                                moveCommands(ref, ids: entries.map(\.id))
                                Divider()
                                if !entry.text.isEmpty, r.document?.allowsCopying == true {
                                    Toggle(bilingual("纯文本两端对齐", "Justify plain text"), isOn: Binding(
                                        get: { entry.plainTextLayout == true },
                                        set: { enabled in
                                            if let i = r.state.excerpts.firstIndex(where: { $0.id == entry.id }) {
                                                r.state.excerpts[i].plainTextLayout = enabled
                                            }
                                        }
                                    ))
                                }
                                Menu(L("更改标签")) {
                                    ForEach(r.prefs.tags) { tag in
                                        Button { r.assignTag(tag.id, to: entry.id) } label: {
                                            if entry.tag == tag.id { Label(tag.displayName, systemImage: "checkmark") }
                                            else { Text(tag.displayName) }
                                        }
                                    }
                                }
                                Button(L("编辑备注")) { editing = entry }
                                Button(L("删除批注"), role: .destructive) { r.deleteCard(ref) }
                                    .help(L("取消高亮"))
                            }
                        }
                        if entries.isEmpty {
                            Text(L(noteSearch.isEmpty ? "此标签还没有批注。" : "没有匹配的批注。")).font(InspectorType.detail).foregroundStyle(PaperStyle.muted).padding(8)
                        }
                    }.padding(.horizontal, 9).padding(.top, 11).padding(.bottom, 12)
                }
            }
        }
    }
}

private struct SidebarMemo: View {
    let text: String
    let date: Date?
    let font: Font
    let edit: () -> Void
    var body: some View {
        Button(action: edit) {
            VStack(alignment: .leading, spacing: 3) {
                if let date {
                    Text(date, format: .dateTime.month().day().hour().minute())
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(verbatim: text).font(font).lineSpacing(2).foregroundStyle(PaperStyle.muted)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }.padding(.leading, 9).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    Capsule().fill(PaperStyle.line).frame(width: 2).accessibilityHidden(true)
                }
        }.buttonStyle(.plain).help(L("编辑备注")).accessibilityHint(L("编辑备注"))
    }
}

struct EditTextSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let multiline: Bool
    let editorFont: Font
    let allowEmpty: Bool
    let prompt: String
    let save: (String) -> Void
    @State private var text: String
    init(title: String, initial: String, multiline: Bool, editorFont: Font = .body, allowEmpty: Bool? = nil, prompt: String = L("书签名称"), save: @escaping (String) -> Void) {
        self.title = title; self.multiline = multiline; self.allowEmpty = allowEmpty ?? multiline; self.prompt = prompt; self.save = save; _text = State(initialValue: initial)
        self.editorFont = editorFont
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.bold())
            if multiline { TextEditor(text: $text).font(editorFont).frame(height: 110).border(PaperStyle.line) }
            else { TextField(prompt, text: $text) }
            HStack { Spacer(); Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction); Button(L("保存")) { save(text); dismiss() }.disabled(!allowEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction) }
        }.padding(22).frame(width: 360)
    }
}

// Register the native transcript viewport so embedded WebKit answers cannot consume vertical wheel events.
struct TranscriptScrollMarker: NSViewRepresentable {
    let conversation: UUID
    let sending: Bool
    let showsPrompts: Bool

    final class Marker: NSView {
        private var readingY: CGFloat?
        private var pending = false
        private weak var observedDocument: NSView?
        private var conversation: UUID?
        private var sending = false
        private var showsPrompts = false
        var trackingScroller = false
        var awaitingJump: UUID?

        func update(conversation: UUID, sending: Bool, showsPrompts: Bool) {
            if conversation != self.conversation || (sending && !self.sending) || showsPrompts != self.showsPrompts {
                readingY = showsPrompts ? 0 : nil
                awaitingJump = nil
                scheduleLayout()
            }
            self.conversation = conversation
            self.sending = sending
            self.showsPrompts = showsPrompts
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            (window as? ReaderWindow)?.transcriptMarker = self
            scheduleLayout()
        }
        override func setFrameSize(_ size: NSSize) {
            let changed = size != frame.size
            super.setFrameSize(size)
            if changed { scheduleLayout() }
        }
        func rememberPosition() {
            guard let scroll = enclosingScrollView else { return }
            let clip = scroll.contentView
            let bottom = bottomOrigin(scroll)
            readingY = clip.bounds.minY < bottom - 3 ? clip.bounds.minY : nil
        }
        func land(on target: NSView, id: UUID) -> Bool {
            guard awaitingJump == id, let scroll = enclosingScrollView, let doc = scroll.documentView,
                  target.window === window, target.isDescendant(of: doc), target.bounds.height > 0 else { return false }
            let box = doc.convert(target.bounds, from: target), clip = scroll.contentView
            var bounds = clip.bounds
            bounds.origin.y = doc.isFlipped ? box.minY - 10 : box.maxY - bounds.height + 10
            clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
            scroll.reflectScrolledClipView(clip)
            awaitingJump = nil
            rememberPosition()
            return true
        }
        private func bottomOrigin(_ scroll: NSScrollView) -> CGFloat {
            var bounds = scroll.contentView.bounds
            bounds.origin.y = scroll.documentView?.frame.maxY ?? bounds.minY
            return scroll.contentView.constrainBoundsRect(bounds).minY
        }
        @objc private func documentChanged(_ note: Notification) { scheduleLayout() }
        private func scheduleLayout() {
            guard !pending else { return }
            pending = true
            DispatchQueue.main.async { [weak self] in self?.applyLayout() }
        }
        private func applyLayout() {
            pending = false
            guard window != nil, let scroll = enclosingScrollView, let doc = scroll.documentView else { return }
            if observedDocument !== doc {
                NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: observedDocument)
                observedDocument = doc
                doc.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(documentChanged(_:)),
                                                       name: NSView.frameDidChangeNotification, object: doc)
            }
            guard !trackingScroller, awaitingJump == nil else { return }
            let clip = scroll.contentView
            var bounds = clip.bounds
            bounds.origin.y = readingY ?? bottomOrigin(scroll)
            let origin = clip.constrainBoundsRect(bounds).origin
            if abs(origin.y - clip.bounds.minY) > 0.5 {
                clip.scroll(to: origin)
                scroll.reflectScrolledClipView(clip)
            }
        }
    }
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.update(conversation: conversation, sending: sending, showsPrompts: showsPrompts) }
}
private struct QuestionRow: View {
    let prompt: PaperPrompt
    let choose: () -> Void
    private let titleFont = uiFont(14.5)
    @State private var hovered = false

    private var symbol: String {
        guard prompt.english != nil else { return "text.quote" }
        switch prompt.id {
        case "problem": return "scope"
        case "evidence": return "chart.bar"
        case "method": return "point.3.connected.trianglepath.dotted"
        case "comparison": return "arrow.left.arrow.right"
        case "limitations": return "magnifyingglass"
        default: return "text.quote"
        }
    }
    var body: some View {
        Button(action: choose) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).font(uiFont(14)).frame(width: 18)
                    .foregroundStyle(hovered ? PaperStyle.accent : PaperStyle.muted)
                Text(verbatim: prompt.displayText).font(titleFont).multilineTextAlignment(.leading)
                    .lineSpacing(2).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.left").font(uiFont(11, weight: .medium))
                    .foregroundStyle(.secondary).opacity(hovered ? 1 : 0)
            }
            .padding(.horizontal, 9).padding(.vertical, 11).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(ReaderButtonStyle(radius: 8)).onHover { hovered = $0 }
            .accessibilityLabel(prompt.displayText).help(prompt.displayText)
    }
}

private struct AnswerActions: View {
    let text: String
    let time: Date?
    let pasteboard: NSPasteboard
    var language = UIStrings.language
    var font = uiFont(12)
    @State private var copied = false
    var body: some View {
        HStack(spacing: 8) {
            Button {
                pasteboard.clearContents()
                copied = pasteboard.setString(text, forType: .string)
            } label: {
                Label(language == .chinese ? (copied ? "已复制" : "复制回答") : (copied ? "Copied" : "Copy response"),
                      systemImage: copied ? "checkmark" : "doc.on.doc")
                    .padding(.horizontal, 5).frame(height: 24).contentShape(Rectangle())
            }.buttonStyle(ReaderButtonStyle(radius: 5))
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    if !Task.isCancelled { copied = false }
                }
            Spacer(minLength: 0)
            if let time { Text(time, format: .dateTime.hour().minute()).monospacedDigit() }
        }.font(font).foregroundStyle(.secondary)
    }
}

struct ChatPane: View {
    @ObservedObject var r: Reader
    @State private var deleting: UUID?
    @State private var selectedTurn: UUID?
    @State private var jump: UUID?
    @State private var editingPrompts = false
    private var scrollMarker: TranscriptScrollMarker.Marker? { (r.pdf?.window as? ReaderWindow)?.transcriptMarker }
    @ViewBuilder private func anchor(_ id: UUID) -> some View {
        if selectedTurn == id {
            ChatJumpAnchor(id: id) { landed in if jump == landed { jump = nil } }
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
    var body: some View {
        let turns = r.chat.filter { $0.role == "user" } + (r.pendingTurn.map { [$0] } ?? [])
        let showsPrompts = r.chat.isEmpty && !r.sending && r.citation == nil && r.attachments.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 0) {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if showsPrompts {
                                if r.paperPrompts.isEmpty {
                                    SectionEmpty(symbol: "text.bubble", title: bilingual("向论文提问", "Ask about this paper"),
                                                 detail: "", actionTitle: bilingual("添加提示词", "Add a prompt")) { editingPrompts = true }
                                } else {
                                    VStack(spacing: 1) {
                                        ForEach(r.paperPrompts) { prompt in
                                            QuestionRow(prompt: prompt) {
                                                r.wholePaper = true; r.question = prompt.displayText; r.composerOpen = true
                                            }
                                            if prompt.id != r.paperPrompts.last?.id { Divider().padding(.leading, 37).opacity(0.5) }
                                        }
                                    }
                                }
                            }
                            // Virtualize history only. The live row must keep receiving updates
                            // while the transcript follows the bottom or the user reads above it.
                            if !r.chat.isEmpty {
                                LazyVStack(alignment: .leading, spacing: 16) {
                                    ForEach(r.chat) { line in
                                        bubble(line.role, line.bubbleText, selection: line.selection, time: line.createdAt).contextMenu {
                                            if line.role == "user" {
                                                Button(bilingual("删除这轮问答", "Delete this exchange"), role: .destructive) { r.deleteExchange(line.id) }
                                                    .disabled(r.sending)
                                            }
                                        }
                                        .background { anchor(line.id) }.id(line.id)
                                    }
                                }
                            }
                            if !r.sending, let pending = r.citation { quotation(pending) }
                            if !r.sending && r.chat.isEmpty && !r.attachments.isEmpty {
                                ForEach(r.attachments) { item in
                                    Label(item.label, systemImage: item.symbol).font(InspectorType.detail)
                                        .foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            if r.sending {
                                if let turn = r.pendingTurn {
                                    bubble("user", turn.bubbleText, selection: turn.selection, time: turn.createdAt).background { anchor(turn.id) }.id(turn.id)
                                } else { bubble("user", r.question, selection: r.citation) }
                                if r.partialAnswer.isEmpty {
                                    HStack(spacing: 6) {
                                        ThinkingIndicator(size: 22)
                                        Text(ThinkingIndicator.title).font(InspectorType.detail).foregroundStyle(.secondary)
                                    }
                                }
                                else { bubble("assistant", r.partialAnswer, streaming: true) }
                            }
                        }.padding(.leading, showsPrompts ? 7 : 14).padding(.trailing, showsPrompts ? 7 : (turns.isEmpty ? 14 : 3))
                            .padding(.vertical, showsPrompts ? 5 : 14).frame(maxWidth: .infinity, alignment: .leading)
                            .background { TranscriptScrollMarker(conversation: r.conversationID, sending: r.sending, showsPrompts: showsPrompts) }
                    }.onChange(of: jump) { _, id in
                        if let id { reader.scrollTo(id, anchor: .top) }
                    }
                }
                if !turns.isEmpty {
                    ChatTimeline(turns: turns, selected: selectedTurn) { id in
                        selectedTurn = id
                        scrollMarker?.awaitingJump = id
                        jump = id
                    }
                }
            }
            .background(PaperStyle.surface.opacity(0.52))
            .onChange(of: r.conversationID) { _, _ in selectedTurn = nil; jump = nil; scrollMarker?.awaitingJump = nil }
            .onChange(of: turns.map(\.id)) { _, ids in
                if let selectedTurn, !ids.contains(selectedTurn) { self.selectedTurn = nil }
                if let jump, !ids.contains(jump) { self.jump = nil; scrollMarker?.awaitingJump = nil }
            }
        }.sheet(isPresented: $editingPrompts) {
            PaperPromptEditor(prompts: r.paperPrompts, save: r.savePaperPrompts)
        }.alert(bilingual("删除这段对话？", "Delete this conversation?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button(L("删除"), role: .destructive) { if let deleting { r.deleteChat(deleting) } }
            Button(L("取消"), role: .cancel) {}
        }
    }
    private var toolbar: some View {
        let current = r.conversations.first { $0.id == r.conversationID }
        let title = current?.title ?? (r.citation != nil ? bilingual("选区提问", "Selection") :
            r.wholePaper ? bilingual("全文提问", "Full paper") : L("新对话"))
        return HStack(spacing: 4) {
            if r.conversations.isEmpty {
                Text(title).font(uiFont(15, weight: .semibold)).padding(.leading, 5)
            } else {
                Menu {
                    ForEach(r.conversations) { session in
                        Button { r.openChat(session) } label: {
                            if session.id == current?.id { Label(session.title, systemImage: "checkmark") }
                            else { Text(verbatim: session.title) }
                        }
                    }
                    if current != nil {
                        Divider()
                        Button(bilingual("删除对话", "Delete chat"), role: .destructive) { deleting = r.conversationID }
                    }
                } label: {
                    Label(bilingual("对话记录", "History"), systemImage: "clock.arrow.circlepath").font(InspectorType.control)
                }.menuStyle(.borderlessButton).help(bilingual("聊天记录", "Chat history"))
            }
            Spacer(minLength: 0)
            Button { editingPrompts = true } label: {
                Text(bilingual("提示词", "Prompts")).font(uiFont(13, weight: .medium))
                    .fixedSize().padding(.horizontal, 7).frame(height: 28)
            }.buttonStyle(ReaderButtonStyle()).foregroundStyle(.secondary).help(bilingual("编辑全文提示词", "Edit full-paper prompts"))
            if r.sending {
                GlyphButton(symbol: "stop.circle", title: bilingual("停止回答", "Stop response"), action: r.stopAnswer)
            } else {
                GlyphButton(symbol: "square.and.pencil", title: bilingual("新对话", "New chat")) { r.resetChat(); r.composerOpen = true }
            }
        }.lineLimit(1).padding(.horizontal, 9).padding(.top, 2).padding(.bottom, 8)
    }
    private func quotation(_ selection: Citation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SourceChips(r: r, cite: selection)
            Text(verbatim: selection.text).font(InspectorType.detail).foregroundStyle(.secondary)
                .lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }.padding(.leading, 10).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) { Capsule().fill(PaperStyle.accent.opacity(0.48)).frame(width: 2) }
    }
    private func bubble(_ role: String, _ text: String, selection: Citation? = nil, time: Date? = nil, streaming: Bool = false) -> some View {
        let user = role == "user"
        return VStack(alignment: user ? .trailing : .leading, spacing: 8) {
            if let selection { quotation(selection) }
            if user {
                Text(verbatim: text).textSelection(.enabled).font(InspectorType.reading).lineSpacing(3)
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    .background(PaperStyle.accent.opacity(0.11), in: UnevenRoundedRectangle(
                        topLeadingRadius: 14, bottomLeadingRadius: 14, bottomTrailingRadius: 4, topTrailingRadius: 14))
                    .padding(.leading, 20)
            } else {
                MathAnswer(text: text, streaming: streaming, pasteboard: r.imagePasteboard, language: r.language,
                           fontSize: 15.5 * r.uiScale)
                if !streaming { AnswerActions(text: text, time: time, pasteboard: r.imagePasteboard, language: r.language) }
            }
        }
            .frame(maxWidth: .infinity, alignment: user ? .trailing : .leading)
            .accessibilityElement(children: .contain).accessibilityLabel(user ? L("提问") : L("回答"))
    }
}
private struct SourceChips: View {
    @ObservedObject var r: Reader
    let cite: Citation
    var body: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(cite.pages, id: \.self) { page in
                    Button { if let a = cite.anchors.first(where: { $0.page == page }) { r.go(a) } } label: {
                        Label(pageName(page), systemImage: "arrow.up.right").font(uiFont(13, weight: .medium))
                    }.buttonStyle(ReaderButtonStyle()).foregroundStyle(PaperStyle.accent)
                }
            }
        }.scrollIndicators(.hidden)
    }
}
