import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LiveLogsView: View {
    let container: ContainerInfo
    let socketPath: String

    @State private var lines: [LogLine] = []
    @State private var isFollowing = true
    @State private var showTimestamps = true
    @State private var filterText = ""
    @State private var isSearchPresented = false
    @State private var isWideLayout = true
    @FocusState private var isSearchFocused: Bool
    @State private var streamError: String?
    @State private var isStreaming = false
    @State private var streamGeneration = 0

    private let maxLines = 5_000

    private var filteredLines: [LogLine] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return lines }
        return lines.filter { $0.message.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            logsToolbar
            Divider()

            if isSearchPresented && !isWideLayout {
                findBar
                Divider()
            }

            if let streamError, lines.isEmpty {
                ContentUnavailableView {
                    Label("Logs Unavailable", systemImage: "doc.text.magnifyingglass")
                } description: {
                    Text(streamError)
                } actions: {
                    Button("Retry") {
                        streamGeneration += 1
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LogTextView(
                    lines: filteredLines,
                    showTimestamps: showTimestamps,
                    isFollowing: isFollowing
                )
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width >= 520
        } action: { _, isWide in
            isWideLayout = isWide
        }
        .task(id: "\(container.id)-\(container.isRunning)-\(showTimestamps)-\(streamGeneration)") {
            await startStreaming()
        }
        .background {
            Button("") {
                if !isWideLayout {
                    isSearchPresented = true
                }
                isSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .frame(width: 0, height: 0)
            .opacity(0)
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("Find in logs…", text: $filterText)
                .textFieldStyle(.plain)
                .font(.caption)
                .focused($isSearchFocused)
                .onExitCommand {
                    dismissSearch()
                }

            if !filterText.isEmpty {
                Text("\(filteredLines.count) matches")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                Button {
                    filterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 8))
    }

    private var findBar: some View {
        HStack(spacing: 8) {
            searchField

            Button("Done") {
                dismissSearch()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
    }

    private func dismissSearch() {
        isSearchPresented = false
        filterText = ""
        isSearchFocused = false
    }

    private var logsToolbar: some View {
        HStack(spacing: 10) {
            if isWideLayout {
                searchField
                    .frame(maxWidth: 240)
            }

            Spacer()

            Toggle(isOn: $showTimestamps) {
                Label("Timestamps", systemImage: "clock")
            }
            .toggleStyle(.button)
            .controlSize(.small)

            Toggle(isOn: $isFollowing) {
                Label("Follow", systemImage: "arrow.down.to.line")
            }
            .toggleStyle(.button)
            .controlSize(.small)

            Button {
                copyLogs()
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Copy Logs")

            Button {
                exportLogs()
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Export .log")

            Button {
                lines.removeAll()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Clear View")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private func startStreaming() async {
        lines.removeAll()
        streamError = nil
        isStreaming = true
        defer { isStreaming = false }

        let client = DockerSocketClient(socketPath: socketPath)
        do {
            for try await batch in client.streamLogs(
                containerID: container.id,
                tail: 300,
                timestamps: showTimestamps
            ) {
                if Task.isCancelled { break }
                lines.append(contentsOf: batch)
                if lines.count > maxLines {
                    lines.removeFirst(lines.count - maxLines)
                }
            }
        } catch {
            if !Task.isCancelled {
                streamError = error.localizedDescription
            }
        }
    }

    private func formattedPlainText() -> String {
        filteredLines.map { line in
            let clean = ANSILogParser.parse(line.message).map(\.text).joined()
            if showTimestamps, let ts = line.timestamp {
                return "[\(ts)] \(clean)"
            }
            return clean
        }.joined(separator: "\n")
    }

    private func copyLogs() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(formattedPlainText(), forType: .string)
    }

    private func exportLogs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.log, .plainText]
        panel.nameFieldStringValue = "\(container.displayName).log"
        if panel.runModal() == .OK, let url = panel.url {
            try? formattedPlainText().write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - High-Performance NSTextView Wrapper

private struct LogTextView: NSViewRepresentable {
    let lines: [LogLine]
    let showTimestamps: Bool
    let isFollowing: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = context.coordinator.textView,
              let textStorage = textView.textStorage else { return }

        let coord = context.coordinator
        let lastID = lines.last?.id
        if coord.lastCount == lines.count && coord.lastLineID == lastID && coord.lastShowTimestamps == showTimestamps {
            return
        }

        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let tsAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        let stdoutAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.labelColor
        ]

        // Fast incremental append if existing prefix is unchanged.
        let canAppendIncrementally = coord.lastShowTimestamps == showTimestamps
            && coord.lastCount > 0
            && lines.count > coord.lastCount
            && lines[coord.lastCount - 1].id == coord.lastLineID

        if canAppendIncrementally {
            let delta = NSMutableAttributedString()
            for line in lines[coord.lastCount...] {
                delta.append(NSAttributedString(string: "\n", attributes: stdoutAttrs))
                if showTimestamps, let ts = line.timestamp {
                    delta.append(NSAttributedString(string: "\(ts)  ", attributes: tsAttrs))
                }
                delta.append(ANSILogParser.attributedString(for: line.message, defaultColor: .labelColor, font: font))
            }
            textStorage.append(delta)
        } else {
            let attributed = NSMutableAttributedString()
            for (index, line) in lines.enumerated() {
                if showTimestamps, let ts = line.timestamp {
                    attributed.append(NSAttributedString(string: "\(ts)  ", attributes: tsAttrs))
                }
                attributed.append(ANSILogParser.attributedString(for: line.message, defaultColor: .labelColor, font: font))
                if index < lines.count - 1 {
                    attributed.append(NSAttributedString(string: "\n", attributes: stdoutAttrs))
                }
            }
            textStorage.setAttributedString(attributed)
        }

        coord.lastCount = lines.count
        coord.lastLineID = lastID
        coord.lastShowTimestamps = showTimestamps

        if isFollowing, !lines.isEmpty {
            DispatchQueue.main.async {
                textView.scrollToEndOfDocument(nil)
            }
        }
    }

    final class Coordinator {
        weak var textView: NSTextView?
        var lastCount: Int = 0
        var lastLineID: UUID?
        var lastShowTimestamps: Bool = true
    }
}
