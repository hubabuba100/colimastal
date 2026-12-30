import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContainerFilesView: View {
    let container: ContainerInfo
    let socketPath: String

    @State private var currentPath: String = "/"
    @State private var rootNodes: [FileTreeNode] = []
    @State private var displayedNodes: [FileTreeNode] = []
    @State private var selectedItemID: String?
    @State private var isLoading = false
    @State private var isTransferring = false
    @State private var errorMessage: String?
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @FocusState private var isSearchFocused: Bool
    @State private var showHiddenFiles = true
    @State private var isDropTargeted = false
    @State private var isWideToolbar = true

    // Dialog / Sheet states
    @State private var showNewFolderAlert = false
    @State private var newFolderName = ""
    @State private var showNewFileAlert = false
    @State private var newFileName = ""
    @State private var showGoToPathAlert = false
    @State private var goToPathText = "/"
    @State private var itemToRename: ContainerFileItem?
    @State private var renameText = ""
    @State private var itemToDelete: ContainerFileItem?

    private let fileService = ContainerFileService()
    private let editCoordinator = ExternalEditCoordinator.shared

    private func recomputeFilteredTree() {
        displayedNodes = filterNodes(rootNodes)
    }

    private func filterNodes(_ nodes: [FileTreeNode]) -> [FileTreeNode] {
        var result: [FileTreeNode] = []
        for node in nodes {
            if node.isPlaceholder {
                result.append(node)
                continue
            }
            if !showHiddenFiles && node.item.name.hasPrefix(".") {
                continue
            }
            if node.isLoaded, let allKids = node.allChildren {
                let filteredKids = filterNodes(allKids)
                node.children = filteredKids
                if !searchText.isEmpty {
                    let selfMatches = node.item.name.localizedCaseInsensitiveContains(searchText)
                    if !selfMatches && filteredKids.isEmpty {
                        continue
                    }
                }
            } else if !searchText.isEmpty {
                if !node.item.name.localizedCaseInsensitiveContains(searchText) {
                    continue
                }
            }
            result.append(node)
        }
        return result
    }

    private func findNode(path: String, in nodes: [FileTreeNode]? = nil) -> FileTreeNode? {
        let searchList = nodes ?? rootNodes
        for node in searchList where !node.isPlaceholder {
            if node.id == path {
                return node
            }
            if node.isLoaded, let children = node.allChildren,
               let found = findNode(path: path, in: children) {
                return found
            }
        }
        return nil
    }

    private var pathComponents: [(name: String, path: String)] {
        let normalized = ContainerFileService.normalizePath(currentPath)
        var result: [(String, String)] = [("/", "/")]
        if normalized == "/" { return result }

        var accum = ""
        for part in normalized.split(separator: "/") {
            accum += "/\(part)"
            result.append((String(part), accum))
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            if !container.isRunning {
                ContentUnavailableView {
                    Label("Container is Stopped", systemImage: "folder.badge.questionmark")
                } description: {
                    Text("Start the container to browse, import, export, and edit its files.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                toolbarHeader
                Divider()
                if isSearchPresented && !isWideToolbar {
                    findBar
                    Divider()
                }
                breadcrumbBar
                Divider()
                fileListContent
                activeEditsBar
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width >= 560
        } action: { _, isWide in
            isWideToolbar = isWide
        }
        .background {
            Button("") {
                if !isWideToolbar {
                    isSearchPresented = true
                }
                isSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .frame(width: 0, height: 0)
            .opacity(0)
        }
        .task(id: "\(container.id)-\(container.isRunning)") {
            if container.isRunning {
                await loadDirectory(currentPath)
            } else {
                rootNodes = []
                displayedNodes = []
                selectedItemID = nil
                errorMessage = nil
                isLoading = false
                isTransferring = false
            }
        }
        .onChange(of: rootNodes) { _, _ in recomputeFilteredTree() }
        .onChange(of: searchText) { _, _ in recomputeFilteredTree() }
        .onChange(of: showHiddenFiles) { _, _ in recomputeFilteredTree() }
        .alert("New Folder", isPresented: $showNewFolderAlert) {
            TextField("Folder name", text: $newFolderName)
            Button("Create") {
                let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                newFolderName = ""
                guard !name.isEmpty else { return }
                Task { await createFolder(named: name) }
            }
            Button("Cancel", role: .cancel) { newFolderName = "" }
        }
        .alert("New File", isPresented: $showNewFileAlert) {
            TextField("File name", text: $newFileName)
            Button("Create") {
                let name = newFileName.trimmingCharacters(in: .whitespacesAndNewlines)
                newFileName = ""
                guard !name.isEmpty else { return }
                Task { await createFile(named: name) }
            }
            Button("Cancel", role: .cancel) { newFileName = "" }
        }
        .alert("Go to Path", isPresented: $showGoToPathAlert) {
            TextField("/path/to/directory", text: $goToPathText)
            Button("Go") {
                let target = goToPathText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !target.isEmpty else { return }
                Task { await navigate(to: target) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename Item", isPresented: Binding(
            get: { itemToRename != nil },
            set: { if !$0 { itemToRename = nil } }
        )) {
            TextField("New name", text: $renameText)
            Button("Rename") {
                guard let item = itemToRename else { return }
                let newName = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                itemToRename = nil
                guard !newName.isEmpty, newName != item.name else { return }
                Task { await renameItem(item, to: newName) }
            }
            Button("Cancel", role: .cancel) { itemToRename = nil }
        }
        .confirmationDialog(
            "Delete \"\(itemToDelete?.name ?? "")\"?",
            isPresented: Binding(
                get: { itemToDelete != nil },
                set: { if !$0 { itemToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                guard let item = itemToDelete else { return }
                itemToDelete = nil
                Task { await deleteItem(item) }
            }
            Button("Cancel", role: .cancel) { itemToDelete = nil }
        } message: {
            Text("This will permanently remove \(itemToDelete?.path ?? "") inside the container.")
        }
    }

    // MARK: - Subviews

    private var searchField: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.caption)
            TextField("Filter files…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.caption)
                .focused($isSearchFocused)
                .onExitCommand {
                    dismissSearch()
                }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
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
        searchText = ""
        isSearchFocused = false
    }

    private var toolbarHeader: some View {
        HStack(spacing: 8) {
            Button {
                let parent = ContainerFileService.parentDirectory(of: currentPath)
                Task { await navigate(to: parent) }
            } label: {
                toolbarIcon("chevron.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(currentPath == "/" || isLoading)
            .help("Parent Directory")

            if isWideToolbar {
                searchField
                    .frame(maxWidth: 220)
            } else if !isSearchPresented {
                Button {
                    isSearchPresented = true
                    isSearchFocused = true
                } label: {
                    toolbarIcon("magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Filter Files (⌘F)")
            }

            Spacer(minLength: 4)

            if isTransferring || isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            Toggle(isOn: $showHiddenFiles) {
                toolbarIcon("eye")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help(showHiddenFiles ? "Hide Hidden Files" : "Show Hidden Files")

            Button {
                goToPathText = currentPath
                showGoToPathAlert = true
            } label: {
                toolbarIcon("arrow.right.doc.on.clipboard")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Go to Path…")

            Button {
                newFolderName = ""
                showNewFolderAlert = true
            } label: {
                toolbarButtonLabel("New Folder", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("New Folder")

            Button {
                newFileName = ""
                showNewFileAlert = true
            } label: {
                toolbarButtonLabel("New File", systemImage: "doc.badge.plus")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("New File")

            Button {
                importFromLocal()
            } label: {
                toolbarButtonLabel("Import", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Import files or folders from Mac into \(currentPath)")

            Button {
                Task { await loadDirectory(currentPath) }
            } label: {
                toolbarIcon("arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Refresh")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func toolbarIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .frame(width: 14, height: 14)
    }

    @ViewBuilder
    private func toolbarButtonLabel(_ title: String, systemImage: String) -> some View {
        if isWideToolbar {
            Label(title, systemImage: systemImage)
        } else {
            toolbarIcon(systemImage)
        }
    }

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(pathComponents.enumerated()), id: \.element.path) { index, crumb in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Button {
                        Task { await navigate(to: crumb.path) }
                    } label: {
                        Text(crumb.name)
                            .font(.caption.monospaced())
                            .fontWeight(crumb.path == currentPath ? .semibold : .regular)
                            .foregroundStyle(crumb.path == currentPath ? .primary : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(.quaternary.opacity(0.25))
    }

    @ViewBuilder
    private var fileListContent: some View {
        ZStack {
            if let errorMessage {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                    Button("Retry") {
                        Task { await loadDirectory(currentPath) }
                    }
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if displayedNodes.isEmpty && !isLoading {
                ContentUnavailableView {
                    Label("Empty Directory", systemImage: "folder")
                } description: {
                    Text(searchText.isEmpty
                         ? "Drop files or folders here to import them into \(currentPath)."
                         : "No files match \"\(searchText)\".")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedItemID) {
                    OutlineGroup(displayedNodes, children: \.children) { node in
                        if node.isPlaceholder {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.mini)
                                Text("Loading…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .task {
                                await loadChildrenIfNeeded(for: node.parentPath)
                            }
                        } else {
                            FileRowView(item: node.item, showPermissions: isWideToolbar)
                                .equatable()
                                .tag(node.id)
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .contextMenu(forSelectionType: String.self) { selectedIDs in
                    if let id = selectedIDs.first,
                       let node = findNode(path: id) {
                        itemContextMenu(node.item)
                    }
                } primaryAction: { selectedIDs in
                    if let id = selectedIDs.first,
                       let node = findNode(path: id) {
                        handleDoubleClick(node.item)
                    }
                }
            }

            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .foregroundStyle(Color.accentColor)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        VStack(spacing: 6) {
                            Image(systemName: "square.and.arrow.down.fill")
                                .font(.title)
                            Text("Drop to import into \(currentPath)")
                                .font(.headline)
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .padding(10)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    @ViewBuilder
    private func itemContextMenu(_ item: ContainerFileItem) -> some View {
        if item.isDirectory || item.isSymlink {
            Button {
                Task { await navigate(to: item.path) }
            } label: {
                Label("Open Folder", systemImage: "folder")
            }
        }

        if item.isRegularFile || item.isSymlink {
            Button {
                openExternally(item: item)
            } label: {
                Label("Open in External Editor", systemImage: "square.and.pencil")
            }

            Button {
                openWithEditor(item: item)
            } label: {
                Label("Open With…", systemImage: "app.badge")
            }
        }

        Divider()

        Button {
            exportToLocal(item: item)
        } label: {
            Label(item.isDirectory ? "Export Archive (.tar)…" : "Export to Mac…", systemImage: "square.and.arrow.up")
        }

        Divider()

        Button {
            renameText = item.name
            itemToRename = item
        } label: {
            Label("Rename…", systemImage: "pencil")
        }

        Button(role: .destructive) {
            itemToDelete = item
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    @ViewBuilder
    private var activeEditsBar: some View {
        let errorSessions = editCoordinator.sessions(for: container.id).filter { $0.lastError != nil }
        if !errorSessions.isEmpty {
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Label("Sync Error:", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.red)

                    ForEach(errorSessions) { session in
                        HStack(spacing: 6) {
                            Text(session.fileName)
                                .font(.caption.monospaced().weight(.medium))

                            if let err = session.lastError {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([session.localURL])
                            } label: {
                                Image(systemName: "folder")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .help("Reveal temp file in Finder")

                            Button {
                                session.lastError = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .help("Dismiss error")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.red.opacity(0.12), in: Capsule())
                        .help(session.lastError ?? "")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .background(.ultraThinMaterial)
        }
    }

    // MARK: - Actions

    private func handleDoubleClick(_ item: ContainerFileItem) {
        if item.isDirectory || item.isSymlink {
            Task { await navigate(to: item.path) }
        } else if item.isRegularFile {
            openExternally(item: item)
        }
    }

    private func navigate(to path: String) async {
        let normalized = ContainerFileService.normalizePath(path)
        currentPath = normalized
        searchText = ""
        await loadDirectory(normalized)
    }

    private func loadDirectory(_ path: String) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let loaded = try await fileService.listDirectory(
                containerID: container.id,
                path: path,
                socketPath: socketPath
            )
            rootNodes = loaded.map { FileTreeNode.makeNode(from: $0) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadChildrenIfNeeded(for directoryPath: String) async {
        guard let node = findNode(path: directoryPath), !node.isLoaded else { return }
        do {
            let loaded = try await fileService.listDirectory(
                containerID: container.id,
                path: directoryPath,
                socketPath: socketPath
            )
            let childNodes = loaded.map { FileTreeNode.makeNode(from: $0) }
            node.allChildren = childNodes
            node.isLoaded = true
            node.children = filterNodes(childNodes)
        } catch {
            node.allChildren = []
            node.isLoaded = true
            node.children = []
            errorMessage = error.localizedDescription
        }
    }

    private func refreshDirectory(at directoryPath: String) async {
        let normalized = ContainerFileService.normalizePath(directoryPath)
        if normalized == ContainerFileService.normalizePath(currentPath) {
            await loadDirectory(currentPath)
            return
        }
        if let node = findNode(path: normalized), node.isLoaded {
            node.isLoaded = false
            await loadChildrenIfNeeded(for: normalized)
        } else {
            await loadDirectory(currentPath)
        }
    }

    private func createFolder(named name: String) async {
        let target = ContainerFileService.joinPath(currentPath, name: name)
        do {
            try await fileService.createDirectory(containerID: container.id, path: target, socketPath: socketPath)
            await loadDirectory(currentPath)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createFile(named name: String) async {
        let target = ContainerFileService.joinPath(currentPath, name: name)
        do {
            try await fileService.createEmptyFile(containerID: container.id, path: target, socketPath: socketPath)
            await loadDirectory(currentPath)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func renameItem(_ item: ContainerFileItem, to newName: String) async {
        let parent = ContainerFileService.parentDirectory(of: item.path)
        let target = ContainerFileService.joinPath(parent, name: newName)
        do {
            try await fileService.renameItem(containerID: container.id, from: item.path, to: target, socketPath: socketPath)
            await refreshDirectory(at: parent)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteItem(_ item: ContainerFileItem) async {
        let parent = ContainerFileService.parentDirectory(of: item.path)
        do {
            try await fileService.deleteItem(containerID: container.id, path: item.path, socketPath: socketPath)
            await refreshDirectory(at: parent)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openExternally(item: ContainerFileItem, applicationURL: URL? = nil) {
        isTransferring = true
        Task {
            defer { isTransferring = false }
            do {
                try await editCoordinator.openInExternalEditor(
                    container: container,
                    item: item,
                    socketPath: socketPath,
                    applicationURL: applicationURL
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func openWithEditor(item: ContainerFileItem) {
        let panel = NSOpenPanel()
        panel.title = "Choose Editor Application"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let appURL = panel.url else { return }
        openExternally(item: item, applicationURL: appURL)
    }

    private func exportToLocal(item: ContainerFileItem) {
        let panel = NSSavePanel()
        panel.title = "Export from Container"
        panel.nameFieldStringValue = item.isDirectory ? "\(item.name).tar" : item.name
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let destURL = panel.url else { return }
        isTransferring = true
        Task {
            defer { isTransferring = false }
            do {
                try await fileService.exportItemToLocal(
                    containerID: container.id,
                    item: item,
                    localURL: destURL,
                    socketPath: socketPath
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func importFromLocal() {
        let panel = NSOpenPanel()
        panel.title = "Import to \(currentPath)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        importURLs(panel.urls)
    }

    private func importURLs(_ urls: [URL]) {
        isTransferring = true
        Task {
            defer { isTransferring = false }
            do {
                try await fileService.importLocalURLs(
                    containerID: container.id,
                    localURLs: urls,
                    destinationDir: currentPath,
                    socketPath: socketPath
                )
                await loadDirectory(currentPath)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        Task { @MainActor in
            var droppedURLs: [URL] = []
            for provider in fileProviders {
                if let url = await loadFileURL(from: provider) {
                    droppedURLs.append(url)
                }
            }
            if !droppedURLs.isEmpty {
                importURLs(droppedURLs)
            }
        }
        return true
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

private struct FileRowView: View, Equatable {
    let item: ContainerFileItem
    let showPermissions: Bool

    nonisolated static func == (lhs: FileRowView, rhs: FileRowView) -> Bool {
        lhs.item == rhs.item && lhs.showPermissions == rhs.showPermissions
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: item.iconName)
                .foregroundStyle(item.isDirectory ? Color.accentColor : (item.isSymlink ? Color.purple : Color.secondary))
                .frame(width: 16)

            HStack(spacing: 4) {
                Text(item.name)
                    .font(.system(.body, design: .default))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let target = item.symlinkTarget {
                    Text("→ \(target)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(minWidth: 60, alignment: .leading)

            Spacer(minLength: 4)

            if showPermissions {
                Text(item.permissions)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .frame(width: 78, alignment: .leading)
            }

            Text(item.sizeFormatted)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .trailing)

            Text(item.modifiedText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: showPermissions ? 98 : 86, alignment: .trailing)
        }
        .padding(.vertical, 2)
    }
}

@MainActor
@Observable
final class FileTreeNode: Identifiable, Hashable {
    let id: String
    let item: ContainerFileItem
    let isPlaceholder: Bool
    let parentPath: String
    var allChildren: [FileTreeNode]?
    var children: [FileTreeNode]?
    var isLoaded: Bool = false

    init(item: ContainerFileItem, children: [FileTreeNode]? = nil, isPlaceholder: Bool = false, parentPath: String = "") {
        self.id = isPlaceholder ? "__loading__:\(parentPath)" : item.path
        self.item = item
        self.isPlaceholder = isPlaceholder
        self.parentPath = parentPath
        self.allChildren = children
        self.children = children
    }

    static func makeNode(from item: ContainerFileItem) -> FileTreeNode {
        if item.isDirectory {
            let placeholder = FileTreeNode(
                item: item,
                children: nil,
                isPlaceholder: true,
                parentPath: item.path
            )
            return FileTreeNode(item: item, children: [placeholder])
        } else {
            return FileTreeNode(item: item, children: nil)
        }
    }

    nonisolated static func == (lhs: FileTreeNode, rhs: FileTreeNode) -> Bool {
        lhs.id == rhs.id && lhs.item == rhs.item
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
