import SwiftUI
import SwiftData


extension View {
    /// Plain list: no dividing lines; rows are told apart by height and spacing, like the web app.
    func compactList() -> some View {
        listStyle(.plain)
            .environment(\.defaultMinListRowHeight, Space.row)
            .listSectionSpacing(.compact)
            .contentMargins(.top, 8, for: .scrollContent)
            .contentMargins(.horizontal, 4, for: .scrollContent)
            .paper()
    }
}

struct ItemMenu: View {
    var item: Item
    var folders: [String] = []
    /// Called after Delete, so an open editor can step back.
    var onDelete: (() -> Void)? = nil
    /// Editor-only options (emoji, sketch, checklist), placed after Add sub-doc like the web's ··· menu.
    var extra: AnyView? = nil
    @Environment(\.modelContext) private var ctx
    @Environment(Router.self) private var router
    @Query(filter: #Predicate<Item> { $0.deletedAt == nil && $0.folder != nil }) private var filed: [Item]

    @AppStorage(Folders.key) private var emptyFolders = ""
    private var allFolders: [String] { Array(Set(folders + Folders.all(filed, emptyFolders))).sorted() }

    /// The web app's doc menu, in its order: Add sub-doc, Move to, then Delete.
    var body: some View {
        if item.kind == .doc {
            Button("Add sub-doc", systemImage: "doc.badge.plus") {
                let d = Item(.doc, parent: item); d.folder = item.folder
                ctx.insert(d); router.open(d)
            }
        }
        if let extra { extra }
        if item.kind == .doc && !allFolders.isEmpty {
            Menu {
                Picker("Move to folder", selection: Binding(get: { item.folder }, set: { item.folder = $0; item.touch() })) {
                    Label("No folder", systemImage: "tray").tag(String?.none)
                    ForEach(allFolders, id: \.self) { Label($0, systemImage: "folder").tag(String?.some($0)) }
                }
                .pickerStyle(.inline)
            } label: { Label("Move to folder", systemImage: "folder") }
        }
        if item.kind == .doc { Section {
            Button("Copy text", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = "# \(item.displayTitle)\n\n\(item.body)"
                Toaster.shared.show("Copied")
            }
            ShareLink(item: "# \(item.displayTitle)\n\n\(item.body)") { Label("Share…", systemImage: "square.and.arrow.up") }
        } }
        Section {
            Button("Delete", systemImage: "trash", role: .destructive) { item.trash(); onDelete?() }
        }
    }
}

/// One line, like Notion: icon, title, and a quiet date (or length, for recordings).
struct ItemRow: View {
    var item: Item
    var showKind = false
    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let e = item.displayEmoji { Text(e) }
                else { Image(systemName: item.kind.symbol).foregroundStyle(.secondary) }
            }
            .font(.body).frame(width: 22)
            Text(item.displayTitle).lineLimit(1)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 8)
            Text(item.kind == .lecture && item.duration > 0 ? item.duration.clock : item.updatedAt.shortRelative)
                .font(.footnote.monospacedDigit()).foregroundStyle(.tertiary)
        }
    }
}

struct ItemDetail: View {
    var item: Item
    @Environment(LectureRecorder.self) private var recorder
    @Environment(Router.self) private var router
    var body: some View {
        Group {
            switch item.kind {
            case .note, .doc: NoteEditor(item: item)
            case .lecture: LectureView(item: item)
            }
        }
        // A doc or recording gets the whole screen; Back brings the tabs back.
        .toolbarVisibility(.hidden, for: .tabBar)
    }
}

/// A note: a title, then live blocks (checklists, bullets, headings). A sketch area below takes Apple Pencil.
struct NoteEditor: View {
    @Bindable var item: Item
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Environment(Router.self) private var router
    @Environment(LectureRecorder.self) private var recorder
    @State private var sketching = false
    @State private var picking = false
    @FocusState private var titleFocused: Bool
    @State private var bodyFocus = 0

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Where it lives, quietly, above the title: Docs, or its folder.
                    Text(item.folder ?? "Docs").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    PageEmoji(item: item, picking: $picking)
                    TextField("Untitled", text: $item.title, axis: .vertical)
                        .font(.system(size: 32, weight: .bold)).tracking(-0.5)
                        .focused($titleFocused)
                        .submitLabel(.next)
                        .padding(.bottom, 4)
                    BlockEditor(markdown: $item.body, placeholder: "Start writing, or type / for more", focusRequest: bodyFocus, record: recordHere)
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, Space.page + 4)
                .padding(.top, 4)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(maxHeight: sketching ? 260 : .infinity)
            if sketching {
                Divider()
                SketchCanvas(data: $item.drawing)
            } else if let d = item.drawing {
                Button { withAnimation(.snappy) { sketching = true } } label: {
                    SketchPreview(data: d).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 12)
                }
                .buttonStyle(.plain)
            }
        }
        .washed()
        .onChange(of: item.body) { item.touch() }
        .onChange(of: item.title) { titleChanged() }
        .onChange(of: item.drawing) { item.touch() }
        .onAppear { if item.title.isEmpty && item.body.isEmpty && item.drawing == nil { titleFocused = true } }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { router.reading = item }
        .onDisappear {
            if router.reading?.id == item.id { router.reading = nil }
            // A doc left blank isn't kept, so trying "New doc" never leaves an "Untitled" behind.
            if item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && item.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && item.drawing == nil && item.deletedAt == nil && (item.children ?? []).isEmpty {
                ctx.delete(item)
            }
        }
        // One button, ··· for everything (Listen is in there). While it reads aloud, a stop button
        // takes Listen's place up here, so it can be stopped in one tap.
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if Speaker.shared.speakingID == item.id {
                    Button { Speaker.shared.toggle(item) } label: { Image(systemName: "stop.fill") }
                        .accessibilityLabel("Stop reading")
                }
                Menu {
                    ItemMenu(item: item, onDelete: { dismiss() }, extra: AnyView(Group {
                        Button("Record into this doc", systemImage: "mic") { recordAtEnd() }.disabled(recorder.isRecording)
                        Button { Speaker.shared.toggle(item) } label: { Label { Text("Listen") } icon: { Icon.listen } }
                        Button(item.displayEmoji == nil ? "Add emoji" : "Change emoji", systemImage: "face.smiling") { picking = true }
                        Button(sketching ? "Close sketch" : "Sketch", systemImage: "pencil.line") { withAnimation(.snappy) { sketching.toggle() } }
                        if item.body.contains("- [x] ") {
                            Button("Move checked to bottom", systemImage: "line.3.horizontal.decrease") { item.body = MD.checkedLast(item.body) }
                            Button("Uncheck all", systemImage: "checkmark.square") { item.body = item.body.replacingOccurrences(of: "- [x] ", with: "- [ ] ") }
                        }
                    }))
                } label: { Icon.more }
                .accessibilityLabel("More options")
            }
        }
    }

    /// /record (or Record into this doc): a recording that starts now, linked from this doc so the doc keeps it. You
    /// stay in the doc and keep writing; the recording shows above the bar until it's stopped.
    private func recordHere() -> (title: String, url: URL)? {
        guard !recorder.isRecording else { Toaster.shared.show("Already recording"); return nil }
        let l = Item(.lecture, title: "\(item.displayTitle) · Recording \(Date.now.formatted(.dateTime.month(.abbreviated).day()))")
        ctx.insert(l)
        recorder.start(l)
        Haptics.success()
        Toaster.shared.show("Recording", detail: "Linked in this doc")
        guard let url = URL(string: "#doc/\(l.recID)") else { return nil }
        return (l.displayTitle, url)
    }

    private func recordAtEnd() {
        guard let (title, url) = recordHere() else { return }
        let link = "[\(title.replacingOccurrences(of: "]", with: "\\]"))](\(url.absoluteString))"
        let body = item.body.trimmingCharacters(in: .whitespacesAndNewlines)
        item.body = body.isEmpty ? link : body + "\n\n" + link
    }

    /// Return in the title moves on to the body instead of starting a second title line.
    private func titleChanged() {
        if item.title.contains(where: \.isNewline) {
            item.title = item.title.filter { !$0.isNewline }
            titleFocused = false
            bodyFocus += 1
        }
        item.touch()
    }
}

struct DeletedView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<Item> { $0.deletedAt != nil }, sort: \Item.updatedAt, order: .reverse) private var items: [Item]
    @State private var forever: Item?
    var body: some View {
        NavigationStack {
            List {
              if !items.isEmpty {
                Text("Touch and hold to recover, or swipe.").font(.footnote).foregroundStyle(.secondary)
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
              }
              ForEach(items) { item in
                ItemRow(item: item, showKind: true)
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
                    .contextMenu {
                        Button("Recover", systemImage: "arrow.counterclockwise") { recover(item) }
                        Section { Button("Delete forever", systemImage: "trash", role: .destructive) { forever = item } }
                    }
                    .swipeActions(edge: .leading) {
                        Button { recover(item) } label: { Label("Recover", systemImage: "arrow.counterclockwise") }.tint(.blue)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button { forever = item } label: { Label("Delete forever", systemImage: "trash") }.tint(.red)
                    }
            }
            }
            .compactList()
            .confirmationDialog("Delete this \(forever?.kind == .lecture ? "recording" : "doc") forever?",
                                isPresented: Binding(get: { forever != nil }, set: { if !$0 { forever = nil } }),
                                titleVisibility: .visible, presenting: forever) { item in
                Button("Delete forever", role: .destructive) {
                    if let audio = item.audioURL { try? FileManager.default.removeItem(at: audio) }
                    ctx.delete(item)
                }
            } message: { _ in Text("This can’t be undone.") }
            .overlay { if items.isEmpty { EmptyState(symbol: "trash", title: "Nothing here", message: "Deleted notes, docs and recordings wait here until you remove them.") } }
            .navigationTitle("Recently Deleted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func recover(_ item: Item) {
        item.deletedAt = nil
        Toaster.shared.show("\(item.kind == .lecture ? "Recording" : "Doc") recovered")
    }
}


/// A conversation with the assistant. It lives outside the screen that shows it, so it keeps going (and keeps its
/// answer coming) while the chat is minimized to a pill, and opens again just as it was.
@MainActor @Observable
final class Chat: Identifiable {
    let id = UUID()
    /// An answer as it arrives can end mid-format ("**Wednesday, Nov"). Close what the last line left open, so the
    /// half-written words show bold or as code, never as stray asterisks or backticks.
    static func settled(_ raw: String) -> String {
        let text = readableDates(raw)
        var lines = text.components(separatedBy: "\n")
        guard var last = lines.popLast() else { return text }
        if last.components(separatedBy: "`").count % 2 == 0 { last += "`" }
        if last.components(separatedBy: "**").count % 2 == 0 { last = last.hasSuffix("**") ? String(last.dropLast(2)) : last + "**" }
        if text.components(separatedBy: "```").count % 2 == 0 { lines.append(last); return lines.joined(separator: "\n") + "\n```" }
        lines.append(last)
        return lines.joined(separator: "\n")
    }

    /// The model is given dates as 2026-11-23 so it copies them exactly; people read "Nov 23" (with the year only
    /// when it isn't this one).
    static func readableDates(_ text: String) -> String {
        guard let re = try? NSRegularExpression(pattern: #"\b(\d{4})-(\d{2})-(\d{2})\b"#) else { return text }
        let ns = text as NSString
        var out = text
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            guard let date = DateComponents(calendar: .current, year: Int(ns.substring(with: m.range(at: 1))), month: Int(ns.substring(with: m.range(at: 2))), day: Int(ns.substring(with: m.range(at: 3)))).date,
                  let r = Range(m.range, in: out) else { continue }
            let thisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
            out.replaceSubrange(r, with: thisYear ? date.formatted(.dateTime.month(.abbreviated).day()) : date.formatted(.dateTime.month(.abbreviated).day().year()))
        }
        return out
    }

    struct Turn { var q: String; var a: String?; var sources: [Item] = []; var failed = false; var tasksMade = false }
    var turns: [Turn] = []
    /// Docs put into the conversation, first one leading (the doc it was asked from, or ones added with +).
    var context: [Item] = []
    var request: Task<Void, Never>?
    private let conversation = Assistant.Conversation()

    init(about: Item?) { if let about { context = [about] } }

    var busy: Bool { request != nil }
    /// The chat's name: the doc it's about, or its first question.
    var title: String { context.first?.displayTitle ?? turns.first?.q ?? "Ask Monolith" }

    func stop() {
        request?.cancel(); request = nil
        if let i = turns.indices.last, turns[i].a == nil { turns[i].a = "Stopped."; turns[i].failed = true }
    }

    /// The items most related to the question, best first, with how well each matched.
    static func ranked(_ items: [Item], for prompt: String) -> [(item: Item, score: Int)] {
        let terms = Set(prompt.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count >= 4 }.map(String.init))
        return items.map { item in
            let title = item.displayTitle.lowercased()
            let content = (item.body + " " + item.transcript.prefix(24).map(\.text).joined(separator: " ")).lowercased()
            return (item, terms.reduce(0) { $0 + (title.contains($1) ? 3 : content.contains($1) ? 1 : 0) })
        }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.item.updatedAt > $1.item.updatedAt }
    }

    func send(_ raw: String, items: [Item], events: [Event]) {
        let prompt = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, request == nil, Assistant.isAvailable else { return }
        let pinned = context
        let ranking = Self.ranked(items.filter { i in !pinned.contains { $0.id == i.id } }, for: prompt)
        // Only what actually matched counts as a source, after the docs that were put in.
        let sources = pinned + ranking.filter { $0.score > 0 }.prefix(3).map(\.item)
        let notes = ranking.prefix(6).map(\.item).map { item in
            "From \(item.displayTitle): \(String((item.body + " " + item.transcript.prefix(12).map(\.text).joined(separator: " ")).prefix(600)))"
        }
        let start = Calendar.current.startOfDay(for: .now)
        let end = Calendar.current.date(byAdding: .day, value: 7, to: start) ?? start
        let schedule = agenda(events, from: start, to: end).prefix(16).map {
            "- \(Assistant.day($0.start))\($0.allDay ? " all day" : " " + $0.start.formatted(date: .omitted, time: .shortened) + "–" + $0.end.formatted(date: .omitted, time: .shortened)): \($0.title)\(($0.location ?? "").isEmpty ? "" : " @ " + ($0.location ?? ""))"
        }.joined(separator: "\n")
        let allTodos = (try? Storage.container.mainContext.fetch(FetchDescriptor<Todo>(predicate: #Predicate { !$0.done }))) ?? []
        let tasks = Todos.open(allTodos).prefix(12).map { t in
            "- \(t.title)" + (t.due == nil ? "" : " (due \(Todos.label(t)))") + (t.docID.flatMap { id in items.first { $0.recID == id } }.map { " (for \($0.displayTitle))" } ?? "")
        }.joined(separator: "\n")
        // Docs put in go first and whole (up to a point); a recording brings its transcript.
        let open = pinned.map { d in
            let words = d.kind == .lecture ? d.transcript.map(\.text).joined(separator: " ") : d.body
            return "\(d.kind == .lecture ? "Recording" : "Doc"), \(d.displayTitle):\n\(String(words.prefix(pinned.count > 1 ? 1600 : 2400)))"
        }
        let device = Integrations.shared.context
        // Short, exact things first so trimming never cuts them. They're sent once per conversation; the
        // session remembers them, and earlier turns, so follow-ups only carry the question and new notes.
        let fixed = Assistant.dates + "\n" + (device.isEmpty ? "" : device + "\n")
            + "Calendar:\n\(schedule.isEmpty ? "(nothing scheduled)" : schedule)\n" + (tasks.isEmpty ? "" : "Open tasks:\n\(tasks)\n")
        Integrations.shared.refresh()
        turns.append(Turn(q: prompt, a: nil, sources: Array(sources)))
        let index = turns.count - 1
        let conversation = conversation
        request = Task {
            defer { if !Task.isCancelled { request = nil } }
            do {
                // Show the answer word by word as the model writes it.
                let r = try await conversation.ask(prompt, fixed: fixed, pieces: open + notes) { partial in
                    if !partial.isEmpty, !Task.isCancelled, self.turns.indices.contains(index) { self.turns[index].a = partial }
                }
                if !Task.isCancelled {
                    if r.isEmpty { turns[index].a = "No answer came back. Try asking again."; turns[index].failed = true }
                    else { turns[index].a = r }
                }
            } catch {
                if !Task.isCancelled { turns[index].a = error.localizedDescription; turns[index].failed = true }
            }
        }
    }

    /// The things to do in an answer: its list items or checklist lines, as plain words. Empty when it isn't a list.
    static func listItems(_ answer: String) -> [String] {
        let lines = answer.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let items = lines.compactMap { line -> String? in
            for p in ["- [ ] ", "- [x] ", "- ", "* ", "• "] where line.hasPrefix(p) { return String(line.dropFirst(p.count)) }
            if let r = line.range(of: #"^\d+[.)] "#, options: .regularExpression) { return String(line[r.upperBound...]) }
            return nil
        }
        .map { $0.replacingOccurrences(of: #"\*\*|__|`"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty && $0.count <= 140 }
        return items.count >= 2 ? Array(items.prefix(12)) : []
    }
}

/// A conversation with the assistant about the workspace. Swipe it down, or ⌄, and it waits as a pill; × in its
/// menu ends it. What it knows shows only when it matters: the docs put in, and a doc worth adding.
struct ChatView: View {
    @Bindable var chat: Chat
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Environment(Router.self) private var router
    @Query(filter: #Predicate<Item> { $0.deletedAt == nil }, sort: \Item.updatedAt, order: .reverse) private var items: [Item]
    @Query(sort: \Event.start) private var events: [Event]
    @FocusState private var focused: Bool
    @AppStorage("assistantModel") private var choice = "default"
    @State private var query = ""
    @State private var settings = false
    @State private var picking = false

    private var text: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A doc worth offering as context: the one on screen, or the best match for what's being typed. Never one
    /// that's already in, and only before it'd be too late to matter.
    private var suggestion: Item? {
        let inside = Set(chat.context.map(\.id))
        if let r = router.reading, !inside.contains(r.id), chat.turns.count < 2 { return r }
        guard text.count >= 6 else { return nil }
        return Chat.ranked(items.filter { !inside.contains($0.id) }, for: text).first { $0.score >= 3 }?.item
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        ForEach(Array(chat.turns.enumerated()), id: \.offset) { i, t in
                            turnView(t, i).id(i)
                        }
                        if !Assistant.isAvailable {
                            Text(Assistant.ModelError.unavailable.localizedDescription).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: 640, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: chat.turns.count) { withAnimation(.snappy) { proxy.scrollTo(chat.turns.count - 1, anchor: .top) } }
                .onAppear { if let last = chat.turns.indices.last { proxy.scrollTo(last, anchor: .top) } }
            }
            .navigationTitle(chat.title)
            .navigationSubtitle(Assistant.modelName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "chevron.down") }.accessibilityLabel("Minimize")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("New chat", systemImage: "square.and.pencil") { chat.stop(); chat.turns = []; chat.context = []; focused = true }
                        Button("Assistant settings", systemImage: "slider.horizontal.3") { settings = true }
                        Section { Button("End chat", systemImage: "xmark", role: .destructive) { router.endChat() } }
                    } label: { Icon.more }
                    .accessibilityLabel("More")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    contextRow
                    ChatField(text: $query, focused: $focused, busy: chat.busy,
                              prompt: chat.turns.isEmpty ? (chat.context.first.map { "Ask about \u{201C}\($0.displayTitle)\u{201D}" } ?? "Ask anything") : "Ask a follow-up",
                              send: send, stop: chat.stop) {
                        Button { picking = true } label: {
                            Image(systemName: "plus").font(.body.weight(.medium)).frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .accessibilityLabel("Add a doc to the chat")
                    }
                }
                .padding(.horizontal, 14).padding(.top, 24).padding(.bottom, 8)
                .background(Fog())
                .animation(.snappy(duration: 0.2), value: chat.context.map(\.id))
                .animation(.snappy(duration: 0.2), value: suggestion?.id)
            }
            .washed()
            .sheet(isPresented: $settings) { SettingsSheet() }
            .sheet(isPresented: $picking) { ContextPicker(chat: chat) }
        }
        .presentationDragIndicator(.visible)
    }

    /// What the chat is using, only when there's something: the docs put in (× takes one out), and a doc worth
    /// adding, dashed, with +.
    @ViewBuilder private var contextRow: some View {
        if !chat.context.isEmpty || suggestion != nil {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(chat.context) { d in
                        HStack(spacing: 6) {
                            Image(systemName: d.kind.symbol).imageScale(.small).foregroundStyle(.secondary)
                            Text(d.displayTitle).lineLimit(1)
                            Button { Haptics.tap(); chat.context.removeAll { $0.id == d.id } } label: {
                                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary).frame(width: 20, height: 20)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Take \(d.displayTitle) out of the chat")
                        }
                        .font(.footnote.weight(.medium))
                        .padding(.leading, 12).padding(.trailing, 6).frame(height: 32)
                        .background(Theme.wash, in: .capsule)
                    }
                    if let s = suggestion {
                        Button { Haptics.tap(); chat.context.append(s) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus").imageScale(.small)
                                Text(s.displayTitle).lineLimit(1)
                            }
                            .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                            .padding(.horizontal, 12).frame(height: 32)
                            .overlay(Capsule().strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add \(s.displayTitle) to the chat")
                    }
                }
                .padding(.horizontal, 4)
            }
            .frame(maxWidth: 640).frame(maxWidth: .infinity)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    private func send() {
        guard !text.isEmpty else { return }
        chat.send(text, items: items, events: events)
        query = ""
    }

    @ViewBuilder private func turnView(_ t: Chat.Turn, _ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(t.q)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(Theme.card, in: .rect(cornerRadius: 22, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 56)
            if let a = t.a {
                if t.failed {
                    Label { Text(a) } icon: { Image(systemName: "exclamationmark.circle") }
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    MarkdownBlocks(markdown: Chat.settled(a), roomy: true).textSelection(.enabled)
                    let done = !chat.busy || i != chat.turns.count - 1
                    if done && !t.sources.isEmpty { sourcesView(t.sources) }
                    if done { actions(a, i) }
                }
            } else { progress }
        }
    }

    /// The docs this answer drew on, by name. Tap one to open it (the chat waits as a pill).
    private func sourcesView(_ sources: [Item]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(sources) { item in
                    Button { dismiss(); router.open(item) } label: {
                        Label(item.displayTitle, systemImage: item.kind.symbol).font(.footnote).lineLimit(1)
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(Theme.wash, in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .accessibilityLabel(sources.count == 1 ? "Source" : "Sources")
    }

    /// Copy, then what fits this answer: add it to the doc it's about or keep it as a doc; a list becomes tasks.
    private func actions(_ raw: String, _ i: Int) -> some View {
        let a = Chat.readableDates(raw)
        let todo = chat.turns[i].tasksMade ? [] : Chat.listItems(a)
        return HStack(spacing: 4) {
            action("Copy", "doc.on.doc") { UIPasteboard.general.string = a; Toaster.shared.show("Copied") }
            if let about = chat.context.first, about.kind == .doc {
                action("Add to doc", "text.append") {
                    about.body += (about.body.hasSuffix("\n") || about.body.isEmpty ? "" : "\n\n") + a
                    about.touch()
                    Toaster.shared.show("Added to \u{201C}\(about.displayTitle)\u{201D}")
                }
            } else {
                action("Save as doc", "doc.badge.plus") {
                    let d = Item(.doc, title: String(chat.turns[i].q.prefix(80)), body: a)
                    ctx.insert(d)
                    Toaster.shared.show("Saved to Docs", action: ("Open", { dismiss(); router.open(d) }))
                }
            }
            if !todo.isEmpty {
                action("Make \(todo.count) tasks", "checklist") { makeTasks(todo, from: i) }
            }
        }
        .padding(.leading, -8)
    }

    private func makeTasks(_ lines: [String], from i: Int) {
        let made = lines.compactMap { Todos.make($0, docID: chat.context.first?.recID) }
        guard !made.isEmpty else { return }
        withAnimation(.snappy) { made.forEach(ctx.insert); chat.turns[i].tasksMade = true }
        Haptics.success()
        Toaster.shared.show("Added \(made.count) tasks", action: ("Undo", { [ctx, chat] in
            withAnimation(.snappy) { made.forEach(ctx.delete); chat.turns[i].tasksMade = false }
        }))
    }

    private func action(_ label: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(label, systemImage: symbol).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 10).frame(height: 32).contentShape(.capsule)
        }
        .buttonStyle(.row)
    }

    @ViewBuilder private var progress: some View {
        let models = OpenModels.shared
        if let model = Assistant.openModel(for: choice), models.preparingID == model.id, case .loading(let fraction) = models.phase {
            ProgressView(value: fraction) { Text("Preparing \(model.name)").font(.footnote) }
        } else {
            // The Monolith mark breathes while the answer is worked out, as the Claude app's mark does.
            HStack(spacing: 10) {
                MarkIcon(size: 20)
                    .phaseAnimator([1.0, 0.82]) { v, k in v.scaleEffect(k).opacity(k == 1 ? 1 : 0.55) } animation: { _ in .easeInOut(duration: 0.8) }
                Text("Thinking").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

/// Put a doc or recording into the chat: the recent ones, or search by name.
private struct ContextPicker: View {
    @Bindable var chat: Chat
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Item> { $0.deletedAt == nil }, sort: \Item.updatedAt, order: .reverse) private var items: [Item]
    @State private var search = ""
    private var shown: [Item] {
        let inside = Set(chat.context.map(\.id))
        let all = items.filter { !inside.contains($0.id) }
        let q = search.trimmingCharacters(in: .whitespaces)
        return Array((q.isEmpty ? all : all.filter { $0.displayTitle.localizedCaseInsensitiveContains(q) || $0.body.localizedCaseInsensitiveContains(q) }).prefix(30))
    }
    var body: some View {
        NavigationStack {
            List(shown) { item in
                Button { chat.context.append(item); Haptics.tap(); dismiss() } label: {
                    Label { Text(item.displayTitle).lineLimit(1) } icon: { Image(systemName: item.kind.symbol) }
                }
                .foregroundStyle(.primary)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a doc or recording")
            .navigationTitle("Add to the chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .paper()
        }
        .presentationDetents([.medium, .large])
    }
}

/// A minimized chat, waiting at the foot of the screen: its name, "Writing…" while an answer comes, × to end it.
/// Tap to open it again, just as it was.
struct ChatPill: View {
    @Environment(Router.self) private var router
    var body: some View {
        if let chat = router.chat, !router.chatOpen {
            HStack(spacing: 10) {
                MarkIcon(size: 18).foregroundStyle(.tint)
                    .phaseAnimator(chat.busy ? [1.0, 0.35] : [1.0]) { v, o in v.opacity(o) } animation: { _ in .easeInOut(duration: 0.7) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(chat.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if chat.busy { Text("Writing…").font(.caption).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { Haptics.tap(); router.endChat() } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.secondary).frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("End chat")
            }
            .padding(.leading, 16).padding(.trailing, 8).frame(height: 52)
            .contentShape(.capsule)
            .onTapGesture { Haptics.tap(); router.chatOpen = true }
            .background(Theme.raised, in: .capsule).overlay { Capsule().strokeBorder(Theme.rule) }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens the chat")
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// The composer: fogged-glass field with a round send button, used by the chat bar and inside the chat.
struct ChatField<Leading: View>: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var busy = false
    var prompt = "Ask Monolith"
    var send: () -> Void
    /// While an answer is being written, the button stops it.
    var stop: (() -> Void)? = nil
    @ViewBuilder var leading: Leading
    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// The button only appears when it can do something: send what's typed, or stop an answer.
    private var showsButton: Bool { busy ? stop != nil : !empty }
    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            leading
            HStack(alignment: .bottom, spacing: 8) {
                TextField(prompt, text: $text, axis: .vertical)
                    .lineLimit(1...6).focused(focused)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .padding(.vertical, 13)
                    .frame(minHeight: 48)
                if showsButton {
                    Button { busy ? stop?() : send() } label: {
                        Image(systemName: busy ? "stop.fill" : "arrow.up").font(.subheadline.weight(.bold))
                            .frame(width: 36, height: 36)
                            .foregroundStyle(Theme.paper)
                            .background(Color.primary, in: .circle)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 6)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .accessibilityLabel(busy ? "Stop" : "Send")
                }
            }
            .padding(.leading, 20).padding(.trailing, showsButton ? 6 : 20)
            .glassEffect(.regular, in: .rect(cornerRadius: 24, style: .continuous))
            .animation(.snappy(duration: 0.2), value: showsButton)
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }
}

extension ChatField where Leading == EmptyView {
    init(text: Binding<String>, focused: FocusState<Bool>.Binding, busy: Bool = false, send: @escaping () -> Void) {
        self.init(text: text, focused: focused, busy: busy, send: send) { EmptyView() }
    }
}

/// The soft fade behind a bottom bar, so content dissolves under it instead of hard-clipping.
struct Fog: View {
    var body: some View {
        LinearGradient(stops: [.init(color: Theme.paper.opacity(0), location: 0),
                               .init(color: Theme.paper.opacity(0.92), location: 0.22),
                               .init(color: Theme.paper, location: 0.34)], startPoint: .top, endPoint: .bottom)
            // Only under the home indicator, not behind the keyboard, or the solid part ends up out of sight.
            .ignoresSafeArea(.container, edges: .bottom)
            .allowsHitTesting(false)
    }
}

extension View {
    /// Search only appears once a list is long enough to need it.
    @ViewBuilder func searchable(if on: Bool, text: Binding<String>) -> some View {
        if on { searchable(text: text, placement: .navigationBarDrawer(displayMode: .automatic)) } else { self }
    }
}

/// What a hold on a doc or recording shows above its menu: the first lines, so you can check it's the right one
/// without opening it.
struct ItemPeek: View {
    var item: Item
    var body: some View {
        let words = Self.readable(item.body)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let e = item.displayEmoji { Text(e) } else { Image(systemName: item.kind.symbol).foregroundStyle(.secondary) }
                Text(item.displayTitle).font(.headline).lineLimit(2)
            }
            Text(words.isEmpty ? "Empty" : String(words.prefix(600)))
                .font(.subheadline).foregroundStyle(words.isEmpty ? .tertiary : .secondary)
                .lineLimit(9)
            Text("Edited \(item.updatedAt.shortRelative)").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(18)
        .frame(width: 320, alignment: .leading)
        .background(Theme.raised)
    }
    /// The doc as words: no heading marks, quote marks or checkbox brackets, and no runs of blank lines.
    static func readable(_ md: String) -> String {
        MD.plain(md).components(separatedBy: "\n").map { line in
            var l = line.trimmingCharacters(in: .whitespaces)
            for (pattern, with) in [(#"^#{1,6}\s+"#, ""), (#"^>\s?"#, ""), (#"^[-*+]\s+\[[ xX]?\]\s*"#, "☐ "), (#"^\[[ xX]?\]\s*"#, "☐ "), (#"^[-*+]\s+"#, "• ")] {
                l = l.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
            }
            return l
        }
        .joined(separator: "\n")
        .replacingOccurrences(of: #"\n{2,}"#, with: "\n", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension View {
    /// Hold a doc or recording: a preview of it and its menu.
    func itemMenu(_ item: Item, folders: [String] = []) -> some View {
        contextMenu { ItemMenu(item: item, folders: folders) } preview: { ItemPeek(item: item) }
    }
}
