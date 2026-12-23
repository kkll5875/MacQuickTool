import Foundation

public enum SVNAction: String, CaseIterable, Codable {
    case checkout = "checkout"
    case update = "update"
    case commit = "commit"
    case status = "status"
    case diff = "diff"
    case log = "log"
    case blame = "blame"
    case repoBrowser = "repoBrowser"
    case branchTag = "branchTag"
    case switchBranch = "switchBranch"
    case merge = "merge"
    case relocate = "relocate"
    case add = "add"
    case delete = "delete"
    case revert = "revert"
    case ignore = "ignore"
    case cleanup = "cleanup"
    case lock = "lock"
    case unlock = "unlock"
    case resolve = "resolve"
    case export = "export"
    case info = "info"
    case sslDiagnostics = "sslDiagnostics"
    case accounts = "accounts"
    case preferences = "preferences"

    // Integrated Right-Click Utility Actions (SVN + 右键助手合体)
    case openTerminal = "openTerminal"
    case newFileTxt = "newFileTxt"
    case newFileMd = "newFileMd"
    case newFileDocx = "newFileDocx"
    case newFileXlsx = "newFileXlsx"
    case newFilePptx = "newFilePptx"
    case newFilePy = "newFilePy"
    case newFileSh = "newFileSh"
    case newFileJson = "newFileJson"
    case newFileCsv = "newFileCsv"
    case newFileCustom = "newFileCustom"
    case copyPath = "copyPath"
    case copyFileName = "copyFileName"
    case copyFileList = "copyFileList"
    case openInEditor = "openInEditor"
    case openInTabby = "openInTabby"
    case openWithKeka = "openWithKeka"
    case toggleHiddenFiles = "toggleHiddenFiles"
    case fileChecksum = "fileChecksum"
    case cleanDSStore = "cleanDSStore"
    case permanentDelete = "permanentDelete"
    case openFavoriteFolder = "openFavoriteFolder"
    case copyToFavoriteFolder = "copyToFavoriteFolder"
    case moveToFavoriteFolder = "moveToFavoriteFolder"

    public var displayName: String {
        switch self {
        case .checkout: return "检出 (Checkout)…"
        case .update: return "更新 (Update)…"
        case .commit: return "提交 (Commit)…"
        case .status: return "检查修改 (Status)"
        case .diff: return "查看差异 (Diff)"
        case .log: return "显示日志 (Show Log)"
        case .blame: return "逐行追溯 (Blame)"
        case .repoBrowser: return "版本库浏览器 (Repo-Browser)…"
        case .branchTag: return "分支 / 标签 (Branch/Tag)…"
        case .switchBranch: return "切换分支 (Switch)…"
        case .merge: return "合并 (Merge)…"
        case .relocate: return "重定位 (Relocate)…"
        case .add: return "添加 (Add)"
        case .delete: return "删除 (Delete)"
        case .revert: return "还原 (Revert)…"
        case .ignore: return "添加到忽略列表 (Ignore)…"
        case .cleanup: return "清理 (Cleanup)"
        case .lock: return "锁定 (Lock)…"
        case .unlock: return "解锁 (Unlock)"
        case .resolve: return "解决冲突 (Resolve)"
        case .export: return "导出 (Export)…"
        case .info: return "属性信息 (Info)"
        case .sslDiagnostics: return "SSL / 连接诊断…"
        case .accounts: return "统一账号管理…"
        case .preferences: return "偏好设置…"
        case .openTerminal: return "在此打开终端"
        case .newFileTxt: return "文本文档 (.txt)"
        case .newFileMd: return "Markdown 文档 (.md)"
        case .newFileDocx: return "Word 文档 (.docx)"
        case .newFileXlsx: return "Excel 表格 (.xlsx)"
        case .newFilePptx: return "PPT 演示文稿 (.pptx)"
        case .newFilePy: return "Python 脚本 (.py)"
        case .newFileSh: return "Shell 脚本 (.sh)"
        case .newFileJson: return "JSON 文件 (.json)"
        case .newFileCsv: return "CSV 表格 (.csv)"
        case .newFileCustom: return "自定义文件名…"
        case .copyPath: return "复制完整路径"
        case .copyFileName: return "复制文件名"
        case .copyFileList: return "复制文件清单（带编号）"
        case .openInEditor: return "在代码编辑器中打开"
        case .openInTabby: return "在 Tabby 中打开"
        case .openWithKeka: return "使用 Keka 压缩 / 解压"
        case .toggleHiddenFiles: return "显示 / 隐藏隐藏文件"
        case .fileChecksum: return "计算 Hash (MD5 / SHA-1 / SHA-256)"
        case .cleanDSStore: return "清理当前目录 .DS_Store"
        case .permanentDelete: return "彻底删除（不经废纸篓）…"
        case .openFavoriteFolder: return "打开常用目录"
        case .copyToFavoriteFolder: return "复制到常用目录"
        case .moveToFavoriteFolder: return "移动到常用目录"
        }
    }
}

public struct SVNAccount: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var repositoryPrefix: String
    public var username: String
    public var isDefault: Bool
    public var trustServerCert: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        repositoryPrefix: String = "",
        username: String,
        isDefault: Bool = false,
        trustServerCert: Bool = true
    ) {
        self.id = id
        self.name = name
        self.repositoryPrefix = repositoryPrefix
        self.username = username
        self.isDefault = isDefault
        self.trustServerCert = trustServerCert
    }

    public var displayTitle: String {
        let label = name.isEmpty ? username : name
        let star = isDefault ? "★ " : ""
        return "\(star)\(label) (\(username))"
    }
}

public struct SVNRepoInfo: Codable {
    public let url: String
    public let repositoryRoot: String
    public let revision: String
    public let lastChangedAuthor: String
    public let lastChangedRev: String
    public let lastChangedDate: String

    public init(
        url: String = "",
        repositoryRoot: String = "",
        revision: String = "",
        lastChangedAuthor: String = "",
        lastChangedRev: String = "",
        lastChangedDate: String = ""
    ) {
        self.url = url
        self.repositoryRoot = repositoryRoot
        self.revision = revision
        self.lastChangedAuthor = lastChangedAuthor
        self.lastChangedRev = lastChangedRev
        self.lastChangedDate = lastChangedDate
    }
}

public struct SVNListEntry: Codable, Identifiable {
    public var id: String { fullURL }
    public let name: String
    public let fullURL: String
    public let kind: String // "dir" or "file"
    public let size: Int64?
    public let revision: String
    public let author: String
    public let date: String

    public var isDirectory: Bool { kind == "dir" }

    public init(
        name: String,
        fullURL: String,
        kind: String,
        size: Int64? = nil,
        revision: String = "",
        author: String = "",
        date: String = ""
    ) {
        self.name = name
        self.fullURL = fullURL
        self.kind = kind
        self.size = size
        self.revision = revision
        self.author = author
        self.date = date
    }
}

public struct SVNBlameLine: Codable, Identifiable {
    public var id: Int { lineNumber }
    public let lineNumber: Int
    public let revision: String
    public let author: String
    public let date: String
    public let content: String

    public init(lineNumber: Int, revision: String, author: String, date: String, content: String) {
        self.lineNumber = lineNumber
        self.revision = revision
        self.author = author
        self.date = date
        self.content = content
    }
}

public enum SVNFileBadge: String, Codable {
    case clean = "clean"
    case modified = "modified"
    case added = "added"
    case deleted = "deleted"
    case conflicted = "conflicted"
    case unversioned = "unversioned"
    case missing = "missing"
    case locked = "locked"
    case replaced = "replaced"
    case ignored = "ignored"
    case normal = "normal"

    public var badgeIdentifier: String {
        "com.macsvn.badge.\(rawValue)"
    }

    public var label: String {
        switch self {
        case .clean, .normal: return "最新"
        case .modified: return "已修改"
        case .added: return "已添加"
        case .deleted: return "已删除"
        case .conflicted: return "冲突"
        case .unversioned: return "未纳入版本控制"
        case .missing: return "已丢失"
        case .locked: return "已锁定"
        case .replaced: return "已替换"
        case .ignored: return "已忽略"
        }
    }

    public static func from(itemStatus: String, propsStatus: String = "normal") -> SVNFileBadge {
        switch itemStatus {
        case "conflicted": return .conflicted
        case "modified": return .modified
        case "added": return .added
        case "deleted": return .deleted
        case "missing": return .missing
        case "replaced": return .replaced
        case "unversioned": return .unversioned
        case "ignored": return .ignored
        case "normal":
            if propsStatus == "modified" { return .modified }
            if propsStatus == "conflicted" { return .conflicted }
            return .clean
        default:
            return .normal
        }
    }
}

public enum MacSVNIPC {
    public static let urlScheme = "macsvn"
    public static let hostAppBundleID = "com.macsvn.app"
    public static let extensionBundleID = "com.macsvn.app.FinderSync"

    public static let configUpdatedNotification = Notification.Name("com.macsvn.configUpdated")
    public static let statusUpdatedNotification = Notification.Name("com.macsvn.statusUpdated")
    public static let requestStatusRefreshNotification = Notification.Name("com.macsvn.requestStatusRefresh")
    public static let performActionNotification = Notification.Name("com.macsvn.performAction")
    public static let accountsUpdatedNotification = Notification.Name("com.macsvn.accountsUpdated")

    public static func makeActionURL(action: SVNAction, paths: [String], targetDir: String? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = "action"
        var items: [URLQueryItem] = [
            URLQueryItem(name: "op", value: action.rawValue)
        ]
        if let targetDir = targetDir, !targetDir.isEmpty {
            items.append(URLQueryItem(name: "dir", value: targetDir))
        }
        for path in paths {
            items.append(URLQueryItem(name: "path", value: path))
        }
        components.queryItems = items
        return components.url
    }

    public static func parseActionURL(_ url: URL) -> (action: SVNAction, paths: [String], targetDir: String?)? {
        guard url.scheme == urlScheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let queryItems = components.queryItems,
              let opValue = queryItems.first(where: { $0.name == "op" })?.value,
              let action = SVNAction(rawValue: opValue) else {
            return nil
        }
        let paths = queryItems.filter { $0.name == "path" }.compactMap { $0.value }
        let targetDir = queryItems.first(where: { $0.name == "dir" })?.value
        return (action, paths, targetDir)
    }
}

public struct SVNStatusItem: Codable, Identifiable {
    public var id: String { path }
    public let path: String
    public let relativePath: String
    public let itemStatus: String
    public let propsStatus: String
    public let remoteStatus: String?
    public let isLocked: Bool
    public let lockOwner: String?
    public let revision: String?
    public let commitAuthor: String?
    public let commitRevision: String?

    public var badge: SVNFileBadge {
        if itemStatus == "normal" && propsStatus == "normal" && isLocked {
            return .locked
        }
        return SVNFileBadge.from(itemStatus: itemStatus, propsStatus: propsStatus)
    }

    public init(
        path: String,
        relativePath: String,
        itemStatus: String,
        propsStatus: String = "normal",
        remoteStatus: String? = nil,
        isLocked: Bool = false,
        lockOwner: String? = nil,
        revision: String? = nil,
        commitAuthor: String? = nil,
        commitRevision: String? = nil
    ) {
        self.path = path
        self.relativePath = relativePath
        self.itemStatus = itemStatus
        self.propsStatus = propsStatus
        self.remoteStatus = remoteStatus
        self.isLocked = isLocked
        self.lockOwner = lockOwner
        self.revision = revision
        self.commitAuthor = commitAuthor
        self.commitRevision = commitRevision
    }
}

public struct SVNLogChangedPath: Codable {
    public let action: String
    public let path: String
    public let copyFromPath: String?
    public let copyFromRev: String?

    public init(action: String, path: String, copyFromPath: String? = nil, copyFromRev: String? = nil) {
        self.action = action
        self.path = path
        self.copyFromPath = copyFromPath
        self.copyFromRev = copyFromRev
    }
}

public struct SVNLogEntry: Codable, Identifiable {
    public var id: String { revision }
    public let revision: String
    public let author: String
    public let date: String
    public let message: String
    public let changedPaths: [SVNLogChangedPath]

    public init(revision: String, author: String, date: String, message: String, changedPaths: [SVNLogChangedPath] = []) {
        self.revision = revision
        self.author = author
        self.date = date
        self.message = message
        self.changedPaths = changedPaths
    }
}

public enum SVNPathHelper {
    /// Normalizes a filesystem path to standardized NFC form so APFS NFD paths from FinderSync
    /// always match NFC paths from `svn status` (critical for Chinese/non-ASCII folder names).
    public static func normalize(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path.precomposedStringWithCanonicalMapping
    }

    /// Appends trailing `@` for local paths containing `@` so SVN CLI does not misparse them as peg revisions (E200009).
    public static func svnArg(_ path: String) -> String {
        if path.contains("@") && !path.hasSuffix("@") {
            return path + "@"
        }
        return path
    }

    public static func svnArgs(_ paths: [String]) -> [String] {
        paths.map { svnArg($0) }
    }

    public static func findWorkingCopyRoot(for path: String) -> String? {
        let fm = FileManager.default
        var current = URL(fileURLWithPath: normalize(path)).standardizedFileURL
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: current.path, isDirectory: &isDir), !isDir.boolValue {
            current.deleteLastPathComponent()
        }

        while current.path != "/" {
            let svnDir = current.appendingPathComponent(".svn").path
            if fm.fileExists(atPath: svnDir) {
                return normalize(current.path)
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                break
            }
            current = parent
        }
        return nil
    }

    public static func isInsideWorkingCopy(_ path: String) -> Bool {
        return findWorkingCopyRoot(for: path) != nil
    }

    /// Returns the isolated SVN binary bundled inside `Mac快捷助手.app/Contents/Resources/svn/bin/svn` if present.
    public static func bundledSVNExecutablePath() -> String? {
        let fm = FileManager.default
        let bundleURL = Bundle.main.bundleURL
        var candidates: [URL] = [
            bundleURL.appendingPathComponent("Contents/Resources/svn/bin/svn")
        ]
        // If invoked from inside PlugIns/MacSVNFinderSync.appex
        if bundleURL.pathExtension == "appex" {
            let hostApp = bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            candidates.append(hostApp.appendingPathComponent("Contents/Resources/svn/bin/svn"))
        }
        for url in candidates where fm.isExecutableFile(atPath: url.path) {
            return url.path
        }
        return nil
    }

    public static func detectSVNExecutable() -> String {
        if let bundled = bundledSVNExecutablePath() {
            return bundled
        }
        let candidates = [
            "/opt/homebrew/bin/svn",
            "/usr/local/bin/svn",
            "/usr/bin/svn"
        ]
        let fm = FileManager.default
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return "/opt/homebrew/bin/svn"
    }
}
