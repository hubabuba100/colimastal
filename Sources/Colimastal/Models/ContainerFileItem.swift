import Foundation

/// Represents a file, directory, or symlink inside a container filesystem.
struct ContainerFileItem: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case directory
        case file
        case symlink
        case other
    }

    let id: String
    let name: String
    let path: String
    let kind: Kind
    let permissions: String
    let size: Int64
    let modifiedText: String
    let symlinkTarget: String?

    var isDirectory: Bool { kind == .directory }
    var isSymlink: Bool { kind == .symlink }
    var isRegularFile: Bool { kind == .file }

    var sizeFormatted: String {
        if isDirectory { return "—" }
        return size.formatted(.byteCount(style: .file))
    }

    var iconName: String {
        switch kind {
        case .directory:
            return "folder.fill"
        case .symlink:
            return "arrow.triangle.turn.up.right.diamond.fill"
        case .other:
            return "gearshape"
        case .file:
            let ext = (name as NSString).pathExtension.lowercased()
            switch ext {
            case "json", "yaml", "yml", "toml", "xml", "plist", "conf", "cfg", "ini", "env":
                return "doc.text.fill"
            case "sh", "bash", "zsh", "py", "js", "ts", "swift", "go", "rs", "rb", "php", "c", "cpp", "h":
                return "chevron.left.forwardslash.chevron.right"
            case "md", "txt", "log":
                return "doc.plaintext.fill"
            case "png", "jpg", "jpeg", "gif", "webp", "svg", "ico":
                return "photo.fill"
            case "zip", "tar", "gz", "tgz", "bz2", "xz":
                return "doc.zipper"
            default:
                return "doc.fill"
            }
        }
    }
}
