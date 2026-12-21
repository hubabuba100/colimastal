import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LiveLogsView: View {
    @Environment(AppState.self) private var appState
    let container: ContainerInfo
    let socketPath: String

    @State private var isFollowing = true
    @State private var showTimestamps = true
    @State private var filterText = ""
    @State private var isSearchPresented = false
    @State private var isWideLayout = true
    @FocusState private var isSearchFocused: Bool
    @State private var streamError: String?
    @State private var isStreaming = false
    @State private var streamGeneration = 0

    private var lines: [LogLine] {
        appState.logStore.lines(for: container.id)
    }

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
        .task(id: "\(container.id)-\(container.isRunning)-\(streamGeneration)") {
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
        HStack(spacing: 8) {
            if isWideLayout {
                searchField
                    .frame(maxWidth: 240)
            } else if !isSearchPresented {
                Button {
                    isSearchPresented = true
                    isSearchFocused = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Find in Logs (⌘F)")
            }

            Spacer(minLength: 4)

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
                appState.logStore.clear(containerID: container.id)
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
        streamError = nil
        isStreaming = true
        defer { isStreaming = false }

        let since = appState.logStore.resumeSince(for: container.id)
        let client = DockerSocketClient(socketPath: socketPath)
        do {
            for try await batch in client.streamLogs(
                containerID: container.id,
                tail: since == nil ? 300 : nil,
                since: since,
                timestamps: true
            ) {
                if Task.isCancelled { break }
                appState.logStore.append(batch, for: container.id)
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
        let scrollView = LogScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.usesRuler = false
        textView.usesInspectorBar = false
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = false
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.layerContentsRedrawPolicy = .onSetNeedsDisplay

        scrollView.documentView = textView
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = context.coordinator.textView,
              let textStorage = textView.textStorage else { return }

        let coord = context.coordinator
        if coord.renderedIDs.count == lines.count,
           coord.renderedIDs.last == lines.last?.id,
           coord.renderedIDs.first == lines.first?.id,
           coord.lastShowTimestamps == showTimestamps {
            if isFollowing && !coord.lastIsFollowing && !lines.isEmpty {
                coord.lastIsFollowing = isFollowing
                scrollToBottom(textView: textView, textStorage: textStorage)
            } else {
                coord.lastIsFollowing = isFollowing
            }
            return
        }

        if lines.isEmpty {
            textStorage.setAttributedString(NSAttributedString())
            coord.renderedIDs.removeAll(keepingCapacity: true)
            coord.renderedCharLengths.removeAll(keepingCapacity: true)
            coord.lastShowTimestamps = showTimestamps
            coord.lastIsFollowing = isFollowing
            return
        }

        let font = coord.font
        let boldFont = coord.boldFont
        let tsAttrs = coord.tsAttrs
        let stdoutAttrs = coord.stdoutAttrs

        // Fast incremental path: handles pure appends and ring-buffer front-trims + appends.
        if coord.lastShowTimestamps == showTimestamps,
           !coord.renderedIDs.isEmpty,
           let firstID = lines.first?.id,
           let trimCount = coord.renderedIDs.firstIndex(of: firstID) {
            let keptCount = coord.renderedIDs.count - trimCount
            if lines.count >= keptCount,
               lines[keptCount - 1].id == coord.renderedIDs.last {
                let newLines = lines[keptCount...]
                if trimCount > 0 || !newLines.isEmpty {
                    textStorage.beginEditing()
                    if trimCount > 0 {
                        let deleteLength = coord.renderedCharLengths[..<trimCount].reduce(0, +)
                        if deleteLength > 0, deleteLength <= textStorage.length {
                            textStorage.deleteCharacters(in: NSRange(location: 0, length: deleteLength))
                        }
                        coord.renderedIDs.removeFirst(trimCount)
                        coord.renderedCharLengths.removeFirst(trimCount)
                    }
                    if !newLines.isEmpty {
                        let (delta, newLengths) = buildAttributedLines(
                            newLines,
                            showTimestamps: showTimestamps,
                            font: font,
                            boldFont: boldFont,
                            tsAttrs: tsAttrs,
                            stdoutAttrs: stdoutAttrs
                        )
                        textStorage.append(delta)
                        coord.renderedIDs.append(contentsOf: newLines.map(\.id))
                        coord.renderedCharLengths.append(contentsOf: newLengths)
                    }
                    textStorage.endEditing()
                }
                coord.lastIsFollowing = isFollowing
                if isFollowing {
                    scrollToBottom(textView: textView, textStorage: textStorage)
                }
                return
            }
        }

        // Full rebuild (initial load, filter change, or timestamp visibility toggle).
        let (attributed, lengths) = buildAttributedLines(
            lines,
            showTimestamps: showTimestamps,
            font: font,
            boldFont: boldFont,
            tsAttrs: tsAttrs,
            stdoutAttrs: stdoutAttrs
        )
        textStorage.setAttributedString(attributed)
        coord.renderedIDs = lines.map(\.id)
        coord.renderedCharLengths = lengths
        coord.lastShowTimestamps = showTimestamps
        coord.lastIsFollowing = isFollowing

        if isFollowing {
            scrollToBottom(textView: textView, textStorage: textStorage)
        }
    }

    private func buildAttributedLines<S: Sequence>(
        _ sequence: S,
        showTimestamps: Bool,
        font: NSFont,
        boldFont: NSFont,
        tsAttrs: [NSAttributedString.Key: Any],
        stdoutAttrs: [NSAttributedString.Key: Any]
    ) -> (NSMutableAttributedString, [Int]) where S.Element == LogLine {
        let result = NSMutableAttributedString()
        var lengths: [Int] = []
        let newline = NSAttributedString(string: "\n", attributes: stdoutAttrs)

        for line in sequence {
            let startLength = result.length
            if showTimestamps, let ts = line.timestamp {
                result.append(NSAttributedString(string: "\(ts)  ", attributes: tsAttrs))
            }
            result.append(ANSILogParser.attributedString(
                for: line.message,
                defaultColor: .labelColor,
                font: font,
                boldFont: boldFont,
                defaultAttributes: stdoutAttrs
            ))
            result.append(newline)
            lengths.append(result.length - startLength)
        }
        return (result, lengths)
    }

    private func scrollToBottom(textView: NSTextView, textStorage: NSTextStorage) {
        let endRange = NSRange(location: textStorage.length, length: 0)
        DispatchQueue.main.async {
            textView.scrollRangeToVisible(endRange)
        }
    }

    final class Coordinator {
        weak var textView: NSTextView?
        var renderedIDs: [UUID] = []
        var renderedCharLengths: [Int] = []
        var lastShowTimestamps: Bool = true
        var lastIsFollowing: Bool = true

        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let boldFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        lazy var tsAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        lazy var stdoutAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.labelColor
        ]
    }
}

/// Defers `NSTextContainer` width re-wrapping during animated resizes (e.g. sidebar toggle)
/// so AppKit does not re-layout thousands of lines on every animation frame.
private final class LogScrollView: NSScrollView {
    private var lastAppliedWidth: CGFloat = 0
    private var pendingWidthUpdate: DispatchWorkItem?

    override func layout() {
        super.layout()
        syncTextContainerWidth()
    }

    private func syncTextContainerWidth() {
        guard let textView = documentView as? NSTextView,
              let textContainer = textView.textContainer else { return }

        let targetWidth = contentView.bounds.width
        guard targetWidth > 0 else { return }

        if lastAppliedWidth == 0 {
            lastAppliedWidth = targetWidth
            textContainer.containerSize = NSSize(width: targetWidth, height: .greatestFiniteMagnitude)
            return
        }

        guard abs(targetWidth - lastAppliedWidth) > 0.5 else { return }

        pendingWidthUpdate?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self,
                  let textView = self.documentView as? NSTextView,
                  let textContainer = textView.textContainer else { return }
            let settledWidth = self.contentView.bounds.width
            guard settledWidth > 0, abs(settledWidth - self.lastAppliedWidth) > 0.5 else { return }
            self.lastAppliedWidth = settledWidth
            textContainer.containerSize = NSSize(width: settledWidth, height: .greatestFiniteMagnitude)
        }
        pendingWidthUpdate = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(60), execute: item)
    }
}
