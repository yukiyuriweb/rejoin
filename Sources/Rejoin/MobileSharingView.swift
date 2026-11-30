import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class MobileSharing: ObservableObject {
    enum Progress {
        case finding(Int, Int), syncing(Int, Int)

        var fraction: Double? {
            switch self {
            case let .finding(done, total), let .syncing(done, total):
                total > 0 ? Double(done) / Double(total) : nil
            }
        }

        var label: LocalizedStringKey {
            switch self {
            case let .finding(done, total): "Finding sessions… \(done) of \(total) tools"
            case let .syncing(done, total): "Syncing sessions… \(done) of \(total)"
            }
        }
    }

    @Published private(set) var connected = false
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var progress: Progress?
    @Published var automaticallySyncs = UserDefaults.standard.bool(forKey: "automaticallySyncsToDrive") {
        didSet { UserDefaults.standard.set(automaticallySyncs, forKey: "automaticallySyncsToDrive") }
    }

    func loadConnection() async {
        guard !busy else { return }
        do { connected = try await DriveSharing.shared.isConnected() }
        catch { message = error.localizedDescription }
    }

    func startPeriodicSync(store: Store) async {
        await loadConnection()
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(300)) }
            catch { return }
            if automaticallySyncs { sync(store: store, manual: false) }
        }
    }

    func connect(_ url: URL) {
        perform { [self] in
            let scoped = url.startAccessingSecurityScopedResource()
            let client: DriveDesktopClient
            do {
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                client = try DriveDesktopClient.read(url)
            }
            message = String(localized: "Complete Google authorization in your browser.")
            try await DriveSharing.shared.connect(client)
            connected = true
            message = String(localized: "Google Drive connected.")
        }
    }

    func disconnect() {
        perform { [self] in
            try await DriveSharing.shared.disconnect()
            connected = false
            automaticallySyncs = false
            message = nil
        }
    }

    func report(_ error: any Error) {
        message = error.localizedDescription
    }

    func sync(store: Store, manual: Bool) {
        guard connected else { return }
        perform { [self] in
            let (updates, continuation) = AsyncStream<Progress>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let progressTask = Task {
                for await progress in updates {
                    guard !Task.isCancelled else { return }
                    self.progress = progress
                }
            }
            defer {
                progressTask.cancel()
                continuation.finish()
                progress = nil
            }
            let sessions = try await store.sessionsForSharing { done, total in
                continuation.yield(.finding(done, total))
            }
            guard let result = try await DriveSharing.shared.sync(sessions, manual: manual, onProgress: { done, total in
                continuation.yield(.syncing(done, total))
            }) else { return }

            let summary: String
            if result.unavailable > 0 {
                summary = String(localized: "Sent \(result.uploaded) conversations. \(result.unavailable) have no available transcript.")
            } else if result.deferred > 0 {
                summary = String(localized: "Sent \(result.uploaded) conversations.")
            } else {
                summary = String(localized: "Drive is up to date. Sent \(result.uploaded) conversations.")
            }
            var lines = [summary]
            if result.deferred > 0 {
                lines.append(String(localized: "Kept the previous text for \(result.deferred) conversations. Rejoin will retry on the next sync."))
            }
            if result.cleanupPending {
                lines.append(String(localized: "Old Drive files could not be deleted. Rejoin will retry on the next sync."))
            }
            message = lines.joined(separator: "\n")
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() }
            catch { report(error) }
        }
    }
}

struct MobileSharingView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var sharing: MobileSharing
    @State private var choosingClient = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mobile Sharing")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Send new and changed conversations, including archived ones, to your private Google Drive.")
                .foregroundStyle(.secondary)
            HStack {
                Label(sharing.connected ? "Google Drive Connected" : "Google Drive Disconnected",
                      systemImage: sharing.connected ? "checkmark.circle" : "icloud.slash")
                Spacer()
                if sharing.connected {
                    Button("Disconnect") { sharing.disconnect() }
                }
                Button(sharing.connected ? "Reconnect…" : "Connect with OAuth JSON…") { choosingClient = true }
            }
            .disabled(sharing.busy)

            Toggle("Sync automatically every 5 minutes", isOn: $sharing.automaticallySyncs)
                .disabled(!sharing.connected || sharing.busy)

            if let progress = sharing.progress {
                ProgressView(value: progress.fraction) {
                    Text(progress.label)
                }
                .progressViewStyle(.linear)
            } else if let message = sharing.message {
                Text(message)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            HStack {
                if sharing.busy, sharing.progress == nil { ProgressView().controlSize(.small) }
                Text("All sessions: \(store.sessions.count)").foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Sync Now") { sharing.sync(store: store, manual: true) }
                    .buttonStyle(.borderedProminent)
                    .disabled(sharing.busy || !sharing.connected)
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(SharingFocusAnchor().frame(width: 0, height: 0))
        .fileImporter(isPresented: $choosingClient, allowedContentTypes: [.json]) { result in
            switch result {
            case let .success(url): sharing.connect(url)
            case let .failure(error): sharing.report(error)
            }
        }
    }
}

private struct SharingFocusAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {}

    final class Anchor: NSView {
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // SwiftUI attaches the view before AppKit marks its window as a sheet.
            guard let window else { return }
            window.initialFirstResponder = self
            DispatchQueue.main.async { [weak self, weak window] in
                if let self, let window, self.window === window {
                    window.makeFirstResponder(self)
                }
            }
        }
    }
}
