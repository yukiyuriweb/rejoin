import AppKit
import SwiftUI

extension Tool {
    var symbol: String {
        switch self {
        case .claude: "asterisk"
        case .codex: "terminal.fill"
        case .antigravity: "arrow.up"
        case .copilot: "airplane"
        }
    }
}

/// A rounded square in the tool's color with a symbol for it
struct ToolIcon: View {
    let tool: Tool
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: tool.symbol)
            .font(.system(size: size * 0.45, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tool.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
    }
}

/// Mail-style date: the time today, then Yesterday, the weekday within a week, and the date beyond that
func shortDate(_ date: Date) -> String {
    let cal = Calendar.current
    if cal.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    if cal.isDateInYesterday(date) { return String(localized: "Yesterday") }
    if let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: .now)).day, days < 7 {
        return date.formatted(.dateTime.weekday(.wide))
    }
    return date.formatted(date: .numeric, time: .omitted)
}

struct SessionRow: View {
    let session: Session
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ToolIcon(tool: session.tool, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(session.title)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    if session.isPinned {
                        Label("Pinned", systemImage: "pin.fill")
                            .labelStyle(.iconOnly)
                            .font(.caption)
                            .foregroundStyle(.tint)
                            .help("Pinned")
                    }
                    if session.isArchived {
                        Label("Archived", systemImage: "archivebox")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.secondary)
                            .help("Archived")
                    }
                    Spacer(minLength: 6)
                    Text(shortDate(session.updated))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 5)
        .help(session.title)
    }
}

struct CopyMenuItems: View {
    let session: Session

    var body: some View {
        Button("Copy Reference") { copy(session.reference) }
        Button("Copy ID") { copy(session.sessionID) }
        Button("Copy Title") { copy(session.title) }
        if session.canResume {
            Divider()
            Button("Copy Resume Command") { copy(session.command) }
            Button("Copy with cd") { copy(session.commandWithCd) }
        }
    }
}

struct PinButton: View {
    @EnvironmentObject var store: Store
    let sessions: [Session]

    private var targets: [Session] { sessions.filter { !$0.isArchived } }
    private var allPinned: Bool { !targets.isEmpty && targets.allSatisfy(\.isPinned) }
    var title: LocalizedStringKey { allPinned ? "Unpin" : "Pin" }

    var body: some View {
        Button { store.setPinned(targets, pinned: !allPinned) } label: {
            Label(title, systemImage: allPinned ? "pin.slash" : "pin")
        }
        .disabled(targets.isEmpty || targets.allSatisfy { store.changingSessions.contains($0.id) })
        .help(Text(title))
    }
}

struct ArchiveButton: View {
    @EnvironmentObject var store: Store
    let sessions: [Session]

    private var allArchived: Bool { !sessions.isEmpty && sessions.allSatisfy(\.isArchived) }
    var title: LocalizedStringKey { allArchived ? "Restore from Archive" : "Archive" }

    var body: some View {
        Button { store.setArchived(sessions, archived: !allArchived) } label: {
            Label(title, systemImage: allArchived ? "arrow.up.bin" : "archivebox")
        }
        .disabled(sessions.isEmpty || sessions.allSatisfy { store.changingSessions.contains($0.id) })
        .help(Text(title))
    }
}

struct PendingDelete {
    let sessions: [Session]
    let skippedCount: Int
}

enum SidebarItem: Hashable {
    case all
    case tool(Tool)
    case folder(String)
}

enum SessionFilter: CaseIterable, Hashable {
    case active, archived, all

    var label: LocalizedStringKey {
        switch self {
        case .active: "Active"
        case .archived: "Archived"
        case .all: "All"
        }
    }

    var symbol: String {
        switch self {
        case .active: "tray"
        case .archived: "archivebox"
        case .all: "square.stack"
        }
    }

    func includes(_ session: Session) -> Bool {
        switch self {
        case .active: !session.isArchived
        case .archived: session.isArchived
        case .all: true
        }
    }
}

struct SessionFilterBar: View {
    @Binding var selection: SessionFilter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedFilter: SessionFilter?
    @State private var hasReceivedFocus = false

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 8) {
                ForEach(SessionFilter.allCases, id: \.self) { filter in
                    let selected = selection == filter
                    Button { selection = filter } label: {
                        HStack(spacing: 7) {
                            Image(systemName: filter.symbol)
                                .font(.system(size: 14, weight: .semibold))
                            if selected {
                                Text(filter.label)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                    .transition(.opacity)
                            }
                        }
                        .foregroundStyle(selected ? .primary : .secondary)
                        .frame(minWidth: 42, maxWidth: selected ? .infinity : 42, minHeight: 32)
                        .contentShape(.rect(cornerRadius: 10))
                        .glassEffect(
                            .regular.tint(selected ? Color.teal.opacity(0.35) : nil).interactive(),
                            in: .rect(cornerRadius: 10)
                        )
                    }
                    .buttonStyle(.plain)
                    .focused($focusedFilter, equals: filter)
                    .help(Text(filter.label))
                    .accessibilityLabel(Text(filter.label))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .onChange(of: focusedFilter) { _, focused in
            guard focused != nil, !hasReceivedFocus else { return }
            hasReceivedFocus = true
            // The first button can receive focus automatically when the window opens.
            switch NSApp.currentEvent?.type {
            case .keyDown, .leftMouseDown, .leftMouseUp: break
            default: focusedFilter = nil
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Session Filter")
    }
}

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var selection: SidebarItem? = .all
    @State private var selectedSessionIDs: Set<String> = []
    @State private var search = ""
    @State private var filter: SessionFilter = .active
    @State private var pendingDelete: PendingDelete?
    @State private var showingMobileSharing = false
    @State private var isUpdatingHistory = false
    @State private var historyMessage: String?

    var sidebarSessions: [Session] {
        store.sessions.filter(filter.includes)
    }

    func isShown(_ session: Session) -> Bool {
        guard filter.includes(session) else { return false }
        switch selection {
        case .tool(let tool): if session.tool != tool { return false }
        case .folder(let cwd): if session.cwd != cwd { return false }
        case .all, nil: break
        }
        return search.isEmpty || session.title.localizedCaseInsensitiveContains(search)
            || session.cwd.localizedCaseInsensitiveContains(search)
    }

    var shownSessions: [Session] { store.sessions.filter(isShown) }
    var selectedSessions: [Session] { shownSessions.filter { selectedSessionIDs.contains($0.id) } }

    func pinAction(for targets: [Session]) -> PinAction {
        let allPinned = !targets.isEmpty && targets.allSatisfy(\.isPinned)
        let isDisabled = targets.isEmpty || targets.allSatisfy { store.changingSessions.contains($0.id) }
        return PinAction(title: allPinned ? "Unpin" : "Pin", isDisabled: isDisabled) {
            store.setPinned(targets, pinned: !allPinned)
        }
    }

    var hasSelectedFolder: Bool {
        guard case .folder(let cwd) = selection else { return true }
        return store.sessions.contains { $0.cwd == cwd }
    }

    var body: some View {
        // Filtering runs once per update; searching hundreds of sessions repeatedly made typing lag
        let shown = shownSessions
        let selected = shown.filter { selectedSessionIDs.contains($0.id) }
        let pinnable = selected.filter { !$0.isArchived }
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 230, max: 320)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                SessionFilterBar(selection: $filter)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                sessionList(shown)
                    .frame(maxHeight: .infinity)
            }
            .navigationSplitViewColumnWidth(min: 300, ideal: 360)
            .navigationTitle(title)
        } detail: {
            if selected.count == 1, let session = selected.first {
                TranscriptView(session: session)
                    // Lets other apps (such as time trackers) read the session's directory through the Accessibility API.
                    .navigationDocument(URL(fileURLWithPath: session.cwd.isEmpty ? home.path : session.cwd))
            } else if selected.count > 1 {
                ContentUnavailableView(
                    String(localized: "^[\(selected.count) session](inflect: true) selected"),
                    systemImage: "checkmark.circle"
                )
            } else {
                ContentUnavailableView("Select a Session", systemImage: "text.bubble")
            }
        }
        .searchable(text: $search, placement: .sidebar)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { store.refresh() } label: { Label("Reload", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r")
                    .help("Reload")
            }
            ToolbarItem(placement: .primaryAction) {
                if !pinnable.isEmpty { PinButton(sessions: pinnable) }
            }
            ToolbarItem(placement: .primaryAction) {
                if !selected.isEmpty { ArchiveButton(sessions: selected) }
            }
            ToolbarItem(placement: .primaryAction) {
                if case .folder(let cwd) = selection, !cwd.isEmpty {
                    Button { updateHistory(cwd) } label: {
                        Label("Update Project History", systemImage: "book.pages")
                    }
                    .disabled(isUpdatingHistory)
                    .help(String(localized: "Update Project History") + ": " + folderName(cwd))
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { showingMobileSharing = true } label: {
                    Label("Mobile Sharing", systemImage: "iphone")
                }
                .help("Mobile Sharing")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { requestDelete(selected) } label: { Label("Delete", systemImage: "trash") }
                    .keyboardShortcut(.delete)
                    .disabled(!selected.contains(where: canDelete))
                    .help("Delete")
            }
        }
        .sheet(isPresented: $showingMobileSharing) {
            MobileSharingView(sharing: store.mobileSharing)
        }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { pending in
            Button("Delete", role: .destructive) {
                selectedSessionIDs.subtract(pending.sessions.map(\.id))
                store.delete(pending.sessions)
            }
        } message: { pending in
            Text(deleteMessage(for: pending))
        }
        .alert("Could not delete the session", isPresented: Binding(get: { store.deleteError != nil }, set: { if !$0 { store.deleteError = nil } })) {
        } message: {
            Text(store.deleteError ?? "")
        }
        .alert("Project History", isPresented: Binding(get: { historyMessage != nil }, set: { if !$0 { historyMessage = nil } })) {
        } message: {
            Text(historyMessage ?? "")
        }
        .alert("Could not change the archive status", isPresented: Binding(get: { store.archiveError != nil }, set: { if !$0 { store.archiveError = nil } })) {
        } message: {
            Text(store.archiveError ?? "")
        }
        .frame(minWidth: 1000, minHeight: 520)
        .focusedSceneValue(\.pinAction, pinAction(for: pinnable))
        .onChange(of: shown.map(\.id)) { _, ids in
            selectedSessionIDs.formIntersection(ids)
        }
        .onChange(of: hasSelectedFolder) { _, exists in
            if !exists { selection = .all }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refresh()
        }
        .task { store.reloadUsage() }
    }

    var sidebar: some View {
        let sessions = sidebarSessions
        var dirs = directories(sessions)
        if case .folder(let cwd) = selection, hasSelectedFolder, !dirs.contains(where: { $0.cwd == cwd }) {
            dirs.append((cwd: cwd, count: 0))
        }
        // Folder names that occur more than once get their parent folder alongside
        let names = Dictionary(grouping: dirs.map { folderName($0.cwd) }, by: { $0 }).filter { $0.value.count > 1 }
        return List(selection: $selection) {
            Section {
                Label("All Sessions", systemImage: "tray.full")
                    .badge(sessions.count)
                    .tag(SidebarItem.all)
                ForEach(Tool.allCases, id: \.self) { tool in
                    Label {
                        Text(tool.name)
                    } icon: {
                        ToolIcon(tool: tool, size: 18)
                    }
                    .badge(sessions.filter { $0.tool == tool }.count)
                    .tag(SidebarItem.tool(tool))
                }
            }
            Section("Directories") {
                ForEach(dirs, id: \.cwd) { dir in
                    let name = folderName(dir.cwd)
                    Label {
                        HStack(spacing: 4) {
                            Text(name)
                            if names[name] != nil, !dir.cwd.isEmpty {
                                Text(URL(fileURLWithPath: dir.cwd).deletingLastPathComponent().lastPathComponent)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .lineLimit(1)
                    } icon: {
                        Image(systemName: "folder")
                    }
                    .badge(dir.count)
                    .help(displayPath(dir.cwd))
                    .tag(SidebarItem.folder(dir.cwd))
                }
            }
        }
    }

    @ViewBuilder func sessionList(_ sessions: [Session]) -> some View {
        if sessions.isEmpty && store.errors.isEmpty {
            if search.isEmpty {
                ContentUnavailableView("No Sessions", systemImage: "tray")
            } else {
                ContentUnavailableView.search(text: search)
            }
        } else {
            let pinned = sessions.filter(\.isPinned)
            let unpinned = sessions.filter { !$0.isPinned }
            List(selection: $selectedSessionIDs) {
                ForEach(store.errors, id: \.self) {
                    Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                if pinned.isEmpty {
                    ForEach(sessions) { s in
                        SessionRow(session: s, subtitle: subtitle(for: s))
                            .tag(s.id)
                    }
                } else {
                    Section("Pinned") {
                        ForEach(pinned) { s in
                            SessionRow(session: s, subtitle: subtitle(for: s))
                                .tag(s.id)
                        }
                    }
                    if !unpinned.isEmpty {
                        Section("Sessions") {
                            ForEach(unpinned) { s in
                                SessionRow(session: s, subtitle: subtitle(for: s))
                                    .tag(s.id)
                            }
                        }
                    }
                }
            }
            // Double-click or Return resumes the session in the terminal
            .contextMenu(forSelectionType: String.self) { ids in
                let targets = self.sessions(for: ids)
                if targets.count == 1, let s = targets.first {
                    if s.canResume {
                        Button("Open in \(terminalName)") { openInTerminal(s) }
                        Divider()
                    }
                    CopyMenuItems(session: s)
                    Divider()
                    if !s.isArchived { PinButton(sessions: [s]) }
                    ArchiveButton(sessions: [s])
                    if s.tool.canDelete {
                        Divider()
                        Button("Delete…", role: .destructive) { requestDelete([s]) }
                            .keyboardShortcut(.delete, modifiers: [])
                            .disabled(!canDelete(s))
                    }
                } else if targets.count > 1 {
                    let pinnable = targets.filter { !$0.isArchived }
                    if !pinnable.isEmpty { PinButton(sessions: pinnable) }
                    ArchiveButton(sessions: targets)
                    let deletable = targets.filter(canDelete)
                    if !deletable.isEmpty {
                        Divider()
                        Button(String(localized: "Delete ^[\(deletable.count) session](inflect: true)…"), role: .destructive) {
                            requestDelete(targets)
                        }
                        .keyboardShortcut(.delete, modifiers: [])
                    }
                }
            } primaryAction: { ids in
                let targets = self.sessions(for: ids)
                if targets.count == 1, let s = targets.first, s.canResume { openInTerminal(s) }
            }
            .onDeleteCommand {
                requestDelete(selectedSessions)
            }
            .onCopyCommand {
                selectedSessions.isEmpty
                    ? []
                    : [NSItemProvider(object: selectedSessions.map(\.reference).joined(separator: "\n") as NSString)]
            }
        }
    }

    /// Inside a directory the directory is already known, so the row names the tool instead
    func subtitle(for s: Session) -> String {
        if case .folder = selection { return s.tool.name }
        return folderName(s.cwd)
    }

    func sessions(for ids: Set<String>) -> [Session] {
        shownSessions.filter { ids.contains($0.id) }
    }

    func updateHistory(_ directory: String) {
        isUpdatingHistory = true
        Task {
            defer { isUpdatingHistory = false }
            do {
                if try await !store.updateProjectHistory(directory) {
                    historyMessage = String(localized: "No sessions have been updated since the last update.")
                }
            } catch {
                historyMessage = error.localizedDescription
            }
        }
    }

    func canDelete(_ session: Session) -> Bool {
        session.tool.canDelete && !store.changingSessions.contains(session.id)
    }

    func requestDelete(_ targets: [Session]) {
        let deletable = targets.filter(canDelete)
        guard !deletable.isEmpty else { return }
        let skipped = targets.filter { !$0.tool.canDelete }.count
        pendingDelete = PendingDelete(sessions: deletable, skippedCount: skipped)
    }

    var deleteTitle: String {
        guard let pending = pendingDelete else { return "" }
        if pending.sessions.count == 1, let s = pending.sessions.first {
            return String(localized: "Delete \u{201C}\(s.title)\u{201D}?")
        }
        return String(localized: "Delete ^[\(pending.sessions.count) session](inflect: true)?")
    }

    func deleteMessage(for pending: PendingDelete) -> String {
        let tools = Set(pending.sessions.map(\.tool))
        let main: String
        if tools.count > 1 {
            var lines: [String] = []
            if tools.contains(.codex) {
                lines.append(String(localized: "Codex sessions are deleted permanently with codex delete and cannot be undone."))
            }
            if tools.contains(.antigravity) {
                lines.append(String(localized: "Antigravity conversations are deleted permanently with agy conversations clean and cannot be undone."))
            }
            if tools.contains(.claude) {
                lines.append(String(localized: "Claude conversation files are moved to the Trash."))
            }
            main = lines.joined(separator: "\n")
        } else if pending.sessions.count == 1 {
            main = switch pending.sessions[0].tool {
            case .codex: String(localized: "The session is deleted permanently with codex delete. This cannot be undone.")
            case .antigravity: String(localized: "The conversation is deleted permanently with agy conversations clean. This cannot be undone.")
            default: String(localized: "The conversation file is moved to the Trash.")
            }
        } else {
            main = switch pending.sessions[0].tool {
            case .codex: String(localized: "The sessions are deleted permanently with codex delete. This cannot be undone.")
            case .antigravity: String(localized: "The conversations are deleted permanently with agy conversations clean. This cannot be undone.")
            default: String(localized: "The conversation files are moved to the Trash.")
            }
        }
        guard pending.skippedCount > 0 else { return main }
        let skipped = String(localized: "^[\(pending.skippedCount) selected session](inflect: true) cannot be deleted and will be kept.")
        return main + "\n" + skipped
    }

    var title: String {
        switch selection {
        case .tool(let tool): tool.name
        case .folder(let cwd): folderName(cwd)
        case .all, nil: String(localized: "All Sessions")
        }
    }
}
