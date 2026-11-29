import SwiftUI
import UniformTypeIdentifiers

struct MobileSharingView: View {
    private enum UploadProgress {
        case starting, listing(Int, Int), reading(Int, Int), encoding, preparingDrive, sending(Double)

        var fraction: Double? {
            switch self {
            case let .listing(done, total), let .reading(done, total):
                total > 0 ? Double(done) / Double(total) : nil
            case let .sending(fraction) where fraction < 1: fraction
            default: nil
            }
        }

        var label: LocalizedStringKey {
            switch self {
            case .starting: "Preparing sessions for upload…"
            case let .listing(done, total): "Finding sessions… \(done) of \(total) tools"
            case let .reading(done, total): "Reading conversations… \(done) of \(total) sessions"
            case .encoding: "Creating the snapshot…"
            case .preparingDrive: "Preparing Google Drive upload…"
            case let .sending(fraction) where fraction < 1: "Uploading to Google Drive… \(Int(fraction * 100))%"
            case .sending: "Waiting for Google Drive…"
            }
        }
    }

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var connected = false
    @State private var busy = false
    @State private var choosingClient = false
    @State private var message: String?
    @State private var uploadProgress: UploadProgress?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mobile Sharing")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Upload all sessions, including archived conversations, to your private Google Drive. Each upload replaces the previous snapshot.")
                .foregroundStyle(.secondary)
            HStack {
                Label(connected ? "Google Drive Connected" : "Google Drive Disconnected",
                      systemImage: connected ? "checkmark.circle" : "icloud.slash")
                Spacer()
                if connected {
                    Button("Disconnect") {
                        perform {
                            try await DriveSharing.shared.disconnect()
                            connected = false
                        }
                    }
                }
                Button(connected ? "Reconnect…" : "Connect with OAuth JSON…") { choosingClient = true }
            }
            .disabled(busy)

            if let uploadProgress {
                ProgressView(value: uploadProgress.fraction) {
                    Text(uploadProgress.label)
                }
                .progressViewStyle(.linear)
            } else if let message {
                Text(message)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            HStack {
                if busy, uploadProgress == nil { ProgressView().controlSize(.small) }
                Text("All sessions: \(store.sessions.count)").foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                Button("Upload All Sessions") { upload() }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || !connected)
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(SharingFocusAnchor().frame(width: 0, height: 0))
        .interactiveDismissDisabled(busy)
        .task {
            do { connected = try await DriveSharing.shared.isConnected() }
            catch { message = error.localizedDescription }
        }
        .fileImporter(isPresented: $choosingClient, allowedContentTypes: [.json]) { result in
            perform {
                let url = try result.get()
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
    }

    private func upload() {
        perform {
            uploadProgress = .starting
            let (updates, continuation) = AsyncStream<UploadProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let progressTask = Task { @MainActor in
                for await progress in updates {
                    guard !Task.isCancelled else { return }
                    uploadProgress = progress
                }
            }
            defer {
                progressTask.cancel()
                continuation.finish()
                uploadProgress = nil
            }
            let sessions = try await store.sessionsForSharing { done, total in
                continuation.yield(.listing(done, total))
            }
            let snapshot = try await Task.detached(priority: .userInitiated) {
                try MobileSnapshot.encode(sessions) { done, total in
                    continuation.yield(.reading(done, total))
                } beforeEncoding: {
                    continuation.yield(.encoding)
                }
            }.value
            continuation.yield(.preparingDrive)
            try await DriveSharing.shared.upload(snapshot.data) { fraction in
                continuation.yield(.sending(fraction))
            }
            if snapshot.unavailableCount > 0 {
                message = String(localized: "Uploaded \(sessions.count) sessions. \(snapshot.unavailableCount) have no available transcript.")
            } else {
                message = String(localized: "Uploaded \(sessions.count) sessions.")
            }
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do { try await action() }
            catch { message = error.localizedDescription }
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
