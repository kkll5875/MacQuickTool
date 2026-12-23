import Foundation

public struct SVNCommandResult {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public var isSuccess: Bool { exitCode == 0 }

    public var isAuthFailure: Bool {
        let combined = (stdout + "\n" + stderr).lowercased()
        return combined.contains("e170001")
            || combined.contains("e215004")
            || combined.contains("authentication failed")
            || combined.contains("no more credentials")
            || combined.contains("authorization failed")
    }
}

public final class SVNService {
    public static let shared = SVNService()

    private init() {}

    /// Ensures an OpenSSL 3.x/3.5+ legacy-compatible config exists so internal VisualSVN / Apache SVN
    /// servers using older TLS versions, weak certs, legacy renegotiation, unexpected EOF, or
    /// firewall-broken OpenSSL 3.5+ PQC ClientHello (X25519MLKEM768) do not fail with `E120171`.
    public func ensureOpenSSLCompatConfig() -> String? {
        let content = """
        openssl_conf = openssl_init

        [openssl_init]
        ssl_conf = ssl_sect

        [ssl_sect]
        system_default = system_default_sect

        [system_default_sect]
        MinProtocol = TLSv1
        CipherString = DEFAULT:@SECLEVEL=0
        Groups = X25519:P-256:P-384
        Options = UnsafeLegacyServerConnect,UnsafeLegacyRenegotiation,IgnoreUnexpectedEOF
        """
        let candidates = [
            ConfigStore.shared.configDirectoryURL.appendingPathComponent("openssl-legacy.cnf"),
            URL(fileURLWithPath: "/tmp/macsvn-openssl-legacy.cnf")
        ]
        for confURL in candidates {
            try? FileManager.default.createDirectory(at: confURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? String(contentsOf: confURL, encoding: .utf8)) == content {
                return confURL.path
            }
            if (try? content.write(to: confURL, atomically: true, encoding: .utf8)) != nil,
               FileManager.default.fileExists(atPath: confURL.path) {
                return confURL.path
            }
        }
        return nil
    }

    private func makeSVNEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "en_US.UTF-8"
        env["LANG"] = "en_US.UTF-8"
        if ConfigStore.shared.load().trustServerCertByDefault,
           let confPath = ensureOpenSSLCompatConfig() {
            env["OPENSSL_CONF"] = confPath
        }
        return env
    }

    public var executablePath: String {
        if let bundled = SVNPathHelper.bundledSVNExecutablePath() {
            let configured = ConfigStore.shared.load().svnExecutablePath
            if !configured.isEmpty && configured != "/opt/homebrew/bin/svn" && configured != "/usr/local/bin/svn" && FileManager.default.isExecutableFile(atPath: configured) {
                return configured
            }
            return bundled
        }
        let configured = ConfigStore.shared.load().svnExecutablePath
        if FileManager.default.isExecutableFile(atPath: configured) {
            return configured
        }
        return SVNPathHelper.detectSVNExecutable()
    }

    public func checkAvailability() -> (available: Bool, version: String, path: String) {
        let path = executablePath
        guard FileManager.default.isExecutableFile(atPath: path) else {
            return (false, "未找到 svn 可执行文件", path)
        }
        let result = runSync(arguments: ["--version", "--quiet"])
        if result.isSuccess {
            return (true, result.stdout.trimmingCharacters(in: .whitespacesAndNewlines), path)
        }
        return (false, result.stderr.trimmingCharacters(in: .whitespacesAndNewlines), path)
    }

    public func runSync(arguments: [String], workingDirectory: String? = nil) -> SVNCommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let dir = workingDirectory, FileManager.default.fileExists(atPath: dir) {
            process.currentDirectoryURL = URL(fileURLWithPath: dir)
        }
        process.environment = makeSVNEnvironment()

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let res = SVNCommandResult(
                exitCode: process.terminationStatus,
                stdout: String(data: outData, encoding: .utf8) ?? "",
                stderr: String(data: errData, encoding: .utf8) ?? ""
            )
            if !res.isSuccess {
                MacSVNLogger.shared.log("svn sync failed (code=\(res.exitCode)): svn \(MacSVNLogger.sanitize(arguments: arguments)) | stderr=\(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))", source: "SVNService", level: .warn)
            }
            return res
        } catch {
            MacSVNLogger.shared.log("svn sync launch error: \(error.localizedDescription)", source: "SVNService", level: .error)
            return SVNCommandResult(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }
    }

    @discardableResult
    public func runStreaming(
        arguments: [String],
        workingDirectory: String? = nil,
        onOutput: @escaping (String, Bool) -> Void,
        onComplete: @escaping (SVNCommandResult) -> Void
    ) -> Process? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let dir = workingDirectory, FileManager.default.fileExists(atPath: dir) {
            process.currentDirectoryURL = URL(fileURLWithPath: dir)
        }
        process.environment = makeSVNEnvironment()

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        var fullStdout = ""
        var fullStderr = ""
        let bufferQueue = DispatchQueue(label: "com.macsvn.streamBuffer")

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            bufferQueue.async { fullStdout.append(text) }
            DispatchQueue.main.async { onOutput(text, false) }
        }

        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            bufferQueue.async { fullStderr.append(text) }
            DispatchQueue.main.async { onOutput(text, true) }
        }

        process.terminationHandler = { proc in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil

            let trailingOut = outPipe.fileHandleForReading.readDataToEndOfFile()
            let trailingErr = errPipe.fileHandleForReading.readDataToEndOfFile()
            let trailingOutStr = String(data: trailingOut, encoding: .utf8) ?? ""
            let trailingErrStr = String(data: trailingErr, encoding: .utf8) ?? ""

            bufferQueue.sync {
                if !trailingOutStr.isEmpty { fullStdout.append(trailingOutStr) }
                if !trailingErrStr.isEmpty { fullStderr.append(trailingErrStr) }
            }

            DispatchQueue.main.async {
                if !trailingOutStr.isEmpty { onOutput(trailingOutStr, false) }
                if !trailingErrStr.isEmpty { onOutput(trailingErrStr, true) }
                onComplete(SVNCommandResult(
                    exitCode: proc.terminationStatus,
                    stdout: fullStdout,
                    stderr: fullStderr
                ))
            }
        }

        MacSVNLogger.shared.log("svn streaming start: svn \(MacSVNLogger.sanitize(arguments: arguments)) (cwd=\(workingDirectory ?? "nil"))", source: "SVNService")
        do {
            try process.run()
            return process
        } catch {
            DispatchQueue.main.async {
                onOutput("启动 svn 失败: \(error.localizedDescription)\n", true)
                onComplete(SVNCommandResult(exitCode: -1, stdout: "", stderr: error.localizedDescription))
            }
            return nil
        }
    }

    // MARK: - Repo Info & Account Matching

    public func fetchRepoInfo(for targetPath: String) -> SVNRepoInfo {
        let result = runSync(arguments: ["info", "--xml", SVNPathHelper.svnArg(targetPath)])
        guard result.isSuccess, let data = result.stdout.data(using: .utf8) else {
            return SVNRepoInfo()
        }
        return SVNInfoXMLParser().parse(data: data)
    }

    public func resolveAccount(for targetPath: String) -> (account: SVNAccount?, repoInfo: SVNRepoInfo) {
        let info = fetchRepoInfo(for: targetPath)
        let account = AccountStore.shared.bestAccount(forRepoURL: info.url.isEmpty ? info.repositoryRoot : info.url)
        return (account, info)
    }

    public func testConnection(url: String, username: String, password: String, trustCert: Bool) -> SVNCommandResult {
        var args = ["info", url]
        args.append(contentsOf: AccountStore.shared.authArguments(
            for: nil,
            explicitUsername: username,
            explicitPassword: password,
            trustCert: trustCert
        ))
        return runSync(arguments: args)
    }

    // MARK: - Status Parsing

    public func fetchStatus(
        for targetPath: String,
        includeUnversioned: Bool = true,
        includeNormal: Bool = false,
        checkRemote: Bool = false,
        account: SVNAccount? = nil,
        expandUnversionedDirs: Bool = false
    ) -> [SVNStatusItem] {
        var args = ["status", "--xml"]
        if includeNormal {
            args.append("-v")
        }
        if !includeUnversioned {
            args.append("-q")
        }
        if checkRemote {
            args.append("-u")
            let acc = account ?? resolveAccount(for: targetPath).account
            args.append(contentsOf: AccountStore.shared.authArguments(for: acc))
        }
        args.append(SVNPathHelper.svnArg(targetPath))

        let result = runSync(arguments: args)
        guard result.isSuccess, let data = result.stdout.data(using: .utf8) else {
            return []
        }
        let root = SVNPathHelper.findWorkingCopyRoot(for: targetPath) ?? targetPath
        let parser = SVNStatusXMLParser(basePath: root)
        let parsed = parser.parse(data: data)

        guard expandUnversionedDirs else { return parsed }

        let fm = FileManager.default
        let normRoot = URL(fileURLWithPath: root).standardizedFileURL.path
        var expanded: [SVNStatusItem] = []

        for item in parsed {
            guard item.itemStatus == "unversioned" else {
                expanded.append(item)
                continue
            }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue else {
                expanded.append(item)
                continue
            }

            let dirURL = URL(fileURLWithPath: item.path)
            var innerFiles: [SVNStatusItem] = []
            if let enumerator = fm.enumerator(
                at: dirURL,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
                options: [.skipsPackageDescendants]
            ) {
                for case let childURL as URL in enumerator {
                    let name = childURL.lastPathComponent
                    if name == ".svn" {
                        enumerator.skipDescendants()
                        continue
                    }
                    if name == ".DS_Store" || name.hasPrefix("._") {
                        continue
                    }
                    let vals = try? childURL.resourceValues(forKeys: [.isDirectoryKey])
                    if vals?.isDirectory == true { continue }

                    let childPath = childURL.standardizedFileURL.path
                    let rel: String
                    if childPath.hasPrefix(normRoot + "/") {
                        rel = String(childPath.dropFirst(normRoot.count + 1))
                    } else {
                        rel = childPath
                    }
                    innerFiles.append(SVNStatusItem(
                        path: childPath,
                        relativePath: rel,
                        itemStatus: "unversioned",
                        propsStatus: "normal",
                        remoteStatus: nil,
                        isLocked: false,
                        lockOwner: nil,
                        revision: nil,
                        commitAuthor: nil,
                        commitRevision: nil
                    ))
                }
            }

            if innerFiles.isEmpty {
                expanded.append(item)
            } else {
                expanded.append(contentsOf: innerFiles)
            }
        }
        return expanded
    }

    public static let observedRootsFilePath = "/tmp/macsvn-observed-roots.txt"

    private let badgeRefreshQueue = DispatchQueue(label: "com.macsvn.badgeRefresh")
    private var isRefreshingBadges = false
    private var pendingBadgeRefresh = false
    private var lastBadgeRefreshTime: Date = .distantPast
    private var lastPublishedBadges: [String: String]?

    public func refreshBadgeCache(force: Bool = false) {
        badgeRefreshQueue.async {
            if self.isRefreshingBadges {
                self.pendingBadgeRefresh = true
                return
            }
            let elapsed = Date().timeIntervalSince(self.lastBadgeRefreshTime)
            if !force && elapsed < 2.0 {
                // Coalesce rapid bursts into a single delayed refresh
                self.pendingBadgeRefresh = true
                self.badgeRefreshQueue.asyncAfter(deadline: .now() + max(0.5, 2.0 - elapsed)) {
                    if !self.isRefreshingBadges && self.pendingBadgeRefresh {
                        self.pendingBadgeRefresh = false
                        self.runBadgeRefreshLocked()
                    }
                }
                return
            }
            self.runBadgeRefreshLocked()
        }
    }

    private func runBadgeRefreshLocked() {
        isRefreshingBadges = true
        lastBadgeRefreshTime = Date()
        defer {
            isRefreshingBadges = false
            if pendingBadgeRefresh {
                pendingBadgeRefresh = false
                badgeRefreshQueue.asyncAfter(deadline: .now() + 2.0) {
                    if !self.isRefreshingBadges {
                        self.runBadgeRefreshLocked()
                    }
                }
            }
        }

        var config = ConfigStore.shared.load()
        guard config.enableBadges else {
            if lastPublishedBadges != [:] {
                lastPublishedBadges = [:]
                ConfigStore.shared.saveStatusCache([:])
            }
            return
        }

        // Auto-ingest any working copy roots discovered by FinderSync when browsing in Finder
        let fm = FileManager.default
        if let raw = try? String(contentsOfFile: Self.observedRootsFilePath, encoding: .utf8) {
            var addedAny = false
            for line in raw.components(separatedBy: .newlines) {
                let p = SVNPathHelper.normalize(line.trimmingCharacters(in: .whitespacesAndNewlines))
                if !p.isEmpty && fm.fileExists(atPath: p + "/.svn") && !config.workingCopies.contains(p) {
                    config.workingCopies.append(p)
                    addedAny = true
                }
            }
            if addedAny {
                config.workingCopies.sort()
                ConfigStore.shared.save(config)
                MacSVNLogger.shared.log("Auto-discovered working copies for badges: \(config.workingCopies)", source: "SVNService")
            }
        }

        FSEventsWatcher.shared.updateWatchedPaths(config.workingCopies)

        var badges: [String: String] = [:]
        for rawWC in config.workingCopies where fm.fileExists(atPath: rawWC) {
            let wc = SVNPathHelper.normalize(rawWC)
            // Use includeNormal: true (-v) so clean/up-to-date files also get green checkmarks like TortoiseSVN!
            let items = self.fetchStatus(for: wc, includeUnversioned: true, includeNormal: true)
            badges[wc] = SVNFileBadge.clean.rawValue

            var dirtyAncestors: [String: SVNFileBadge] = [:]

            for item in items {
                let normPath = SVNPathHelper.normalize(item.path)
                let badge = item.badge
                badges[normPath] = badge.rawValue

                if badge == .conflicted || badge == .modified || badge == .added || badge == .deleted || badge == .missing || badge == .replaced {
                    var parent = SVNPathHelper.normalize(URL(fileURLWithPath: normPath).deletingLastPathComponent().path)
                    while parent.hasPrefix(wc) && parent.count >= wc.count {
                        let existing = dirtyAncestors[parent]
                        if badge == .conflicted {
                            dirtyAncestors[parent] = .conflicted
                        } else if existing != .conflicted {
                            dirtyAncestors[parent] = .modified
                        }
                        if parent == wc { break }
                        parent = SVNPathHelper.normalize(URL(fileURLWithPath: parent).deletingLastPathComponent().path)
                    }
                }
            }

            for (dirPath, dirBadge) in dirtyAncestors {
                badges[dirPath] = dirBadge.rawValue
            }
        }

        if let prev = lastPublishedBadges, prev == badges {
            return
        }
        lastPublishedBadges = badges
        ConfigStore.shared.saveStatusCache(badges)
        MacSVNLogger.shared.log("Refreshed badge cache: \(badges.count) entries across \(config.workingCopies.count) working copies", source: "SVNService")
    }

    // MARK: - Log Parsing

    public func fetchLog(for targetPath: String, limit: Int = 50, account: SVNAccount? = nil) -> (entries: [SVNLogEntry], error: String?) {
        let acc = account ?? resolveAccount(for: targetPath).account
        var args = ["log", "--xml", "-v", "-l", "\(limit)"]
        args.append(contentsOf: AccountStore.shared.authArguments(for: acc))
        args.append(SVNPathHelper.svnArg(targetPath))

        let result = runSync(arguments: args)
        guard result.isSuccess, let data = result.stdout.data(using: .utf8) else {
            return ([], result.stderr.isEmpty ? "获取日志失败 (退出码 \(result.exitCode))" : result.stderr)
        }
        return (SVNLogXMLParser().parse(data: data), nil)
    }

    // MARK: - Info

    public func fetchInfo(for targetPath: String) -> String {
        let result = runSync(arguments: ["info", SVNPathHelper.svnArg(targetPath)])
        if result.isSuccess {
            return result.stdout
        }
        return result.stderr.isEmpty ? "无法获取 SVN 属性信息。" : result.stderr
    }

    // MARK: - Diff

    public func fetchDiff(for paths: [String], workingDirectory: String? = nil) -> String {
        let args = ["diff"] + SVNPathHelper.svnArgs(paths)
        let result = runSync(arguments: args, workingDirectory: workingDirectory)
        if !result.stdout.isEmpty {
            return result.stdout
        }
        if !result.stderr.isEmpty {
            return result.stderr
        }
        return ""
    }

    public func fetchRevisionDiff(for targetPath: String, revision: String, account: SVNAccount? = nil) -> String {
        let acc = account ?? resolveAccount(for: targetPath).account
        var args = ["diff", "-c", revision]
        args.append(contentsOf: AccountStore.shared.authArguments(for: acc))
        args.append(SVNPathHelper.svnArg(targetPath))
        let result = runSync(arguments: args)
        if !result.stdout.isEmpty { return result.stdout }
        return result.stderr
    }
}

// MARK: - XML Parsers

private final class SVNInfoXMLParser: NSObject, XMLParserDelegate {
    private var url = ""
    private var root = ""
    private var revision = ""
    private var lastAuthor = ""
    private var lastRev = ""
    private var lastDate = ""
    private var inCommit = false
    private var buffer = ""

    func parse(data: Data) -> SVNRepoInfo {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return SVNRepoInfo(
            url: url,
            repositoryRoot: root,
            revision: revision,
            lastChangedAuthor: lastAuthor,
            lastChangedRev: lastRev,
            lastChangedDate: lastDate
        )
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        buffer = ""
        if elementName == "entry" {
            revision = attributeDict["revision"] ?? ""
        } else if elementName == "commit" {
            inCommit = true
            lastRev = attributeDict["revision"] ?? ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer.append(string)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "url": url = trimmed
        case "root": root = trimmed
        case "author": if inCommit { lastAuthor = trimmed }
        case "date": if inCommit { lastDate = trimmed }
        case "commit": inCommit = false
        default: break
        }
        buffer = ""
    }
}

private final class SVNStatusXMLParser: NSObject, XMLParserDelegate {
    private let basePath: String
    private var items: [SVNStatusItem] = []

    private var currentPath: String?
    private var currentItemStatus: String = "normal"
    private var currentPropsStatus: String = "normal"
    private var currentRemoteStatus: String?
    private var currentRevision: String?
    private var currentCommitRev: String?
    private var currentCommitAuthor: String?
    private var currentIsLocked: Bool = false
    private var currentLockOwner: String?
    private var textBuffer: String = ""
    private var inLock: Bool = false

    init(basePath: String) {
        self.basePath = basePath
    }

    func parse(data: Data) -> [SVNStatusItem] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return items
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        textBuffer = ""
        switch elementName {
        case "entry":
            currentPath = attributeDict["path"]
            currentItemStatus = "normal"
            currentPropsStatus = "normal"
            currentRemoteStatus = nil
            currentRevision = nil
            currentCommitRev = nil
            currentCommitAuthor = nil
            currentIsLocked = false
            currentLockOwner = nil
        case "wc-status":
            currentItemStatus = attributeDict["item"] ?? "normal"
            currentPropsStatus = attributeDict["props"] ?? "normal"
            currentRevision = attributeDict["revision"]
        case "repos-status":
            currentRemoteStatus = attributeDict["item"]
        case "commit":
            currentCommitRev = attributeDict["revision"]
        case "lock":
            inLock = true
            currentIsLocked = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer.append(string)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "author":
            if !inLock && !trimmed.isEmpty { currentCommitAuthor = trimmed }
        case "owner":
            if inLock && !trimmed.isEmpty { currentLockOwner = trimmed }
        case "lock":
            inLock = false
        case "entry":
            if let path = currentPath {
                let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
                let rel: String
                if normalized == basePath {
                    rel = "."
                } else if normalized.hasPrefix(basePath + "/") {
                    rel = String(normalized.dropFirst(basePath.count + 1))
                } else {
                    rel = normalized
                }
                items.append(SVNStatusItem(
                    path: normalized,
                    relativePath: rel,
                    itemStatus: currentItemStatus,
                    propsStatus: currentPropsStatus,
                    remoteStatus: currentRemoteStatus,
                    isLocked: currentIsLocked,
                    lockOwner: currentLockOwner,
                    revision: currentRevision,
                    commitAuthor: currentCommitAuthor,
                    commitRevision: currentCommitRev
                ))
            }
            currentPath = nil
        default:
            break
        }
        textBuffer = ""
    }
}

private final class SVNLogXMLParser: NSObject, XMLParserDelegate {
    private var entries: [SVNLogEntry] = []

    private var currentRevision: String = ""
    private var currentAuthor: String = ""
    private var currentDate: String = ""
    private var currentMessage: String = ""
    private var currentPaths: [SVNLogChangedPath] = []
    private var currentAction: String = ""
    private var currentCopyFromPath: String?
    private var currentCopyFromRev: String?
    private var textBuffer: String = ""

    func parse(data: Data) -> [SVNLogEntry] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return entries
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        textBuffer = ""
        switch elementName {
        case "logentry":
            currentRevision = attributeDict["revision"] ?? ""
            currentAuthor = ""
            currentDate = ""
            currentMessage = ""
            currentPaths = []
        case "path":
            currentAction = attributeDict["action"] ?? ""
            currentCopyFromPath = attributeDict["copyfrom-path"]
            currentCopyFromRev = attributeDict["copyfrom-rev"]
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer.append(string)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "author":
            currentAuthor = trimmed
        case "date":
            currentDate = formatISODate(trimmed)
        case "msg":
            currentMessage = trimmed
        case "path":
            if !trimmed.isEmpty {
                currentPaths.append(SVNLogChangedPath(
                    action: currentAction,
                    path: trimmed,
                    copyFromPath: currentCopyFromPath,
                    copyFromRev: currentCopyFromRev
                ))
            }
        case "logentry":
            entries.append(SVNLogEntry(
                revision: currentRevision,
                author: currentAuthor,
                date: currentDate,
                message: currentMessage,
                changedPaths: currentPaths
            ))
        default:
            break
        }
        textBuffer = ""
    }

    private func formatISODate(_ iso: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: iso) {
            let out = DateFormatter()
            out.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return out.string(from: date)
        }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: iso) {
            let out = DateFormatter()
            out.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return out.string(from: date)
        }
        return iso
    }
}
