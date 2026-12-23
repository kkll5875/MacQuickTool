import Foundation
import Darwin

public struct MacSVNConfig: Codable {
    public var workingCopies: [String]
    public var svnExecutablePath: String
    public var enableBadges: Bool
    public var monitorAllLocalFolders: Bool
    public var lastCheckoutURL: String
    public var lastCheckoutParentDir: String
    public var accounts: [SVNAccount]
    public var recentCommitMessages: [String]
    public var trustServerCertByDefault: Bool
    public var preferredTerminal: String
    public var favoriteFolders: [String]

    public init(
        workingCopies: [String] = [],
        svnExecutablePath: String = SVNPathHelper.detectSVNExecutable(),
        enableBadges: Bool = true,
        monitorAllLocalFolders: Bool = true,
        lastCheckoutURL: String = "",
        lastCheckoutParentDir: String = ConfigStore.realUserHomeDirectory + "/Desktop",
        accounts: [SVNAccount] = [],
        recentCommitMessages: [String] = [],
        trustServerCertByDefault: Bool = true,
        preferredTerminal: String = "auto",
        favoriteFolders: [String] = []
    ) {
        self.workingCopies = workingCopies
        self.svnExecutablePath = svnExecutablePath
        self.enableBadges = enableBadges
        self.monitorAllLocalFolders = monitorAllLocalFolders
        self.lastCheckoutURL = lastCheckoutURL
        self.lastCheckoutParentDir = lastCheckoutParentDir
        self.accounts = accounts
        self.recentCommitMessages = recentCommitMessages
        self.trustServerCertByDefault = trustServerCertByDefault
        self.preferredTerminal = preferredTerminal
        self.favoriteFolders = favoriteFolders
    }

    enum CodingKeys: String, CodingKey {
        case workingCopies
        case svnExecutablePath
        case enableBadges
        case monitorAllLocalFolders
        case lastCheckoutURL
        case lastCheckoutParentDir
        case accounts
        case recentCommitMessages
        case trustServerCertByDefault
        case preferredTerminal
        case favoriteFolders
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workingCopies = try c.decodeIfPresent([String].self, forKey: .workingCopies) ?? []
        svnExecutablePath = try c.decodeIfPresent(String.self, forKey: .svnExecutablePath) ?? SVNPathHelper.detectSVNExecutable()
        enableBadges = try c.decodeIfPresent(Bool.self, forKey: .enableBadges) ?? true
        monitorAllLocalFolders = try c.decodeIfPresent(Bool.self, forKey: .monitorAllLocalFolders) ?? true
        lastCheckoutURL = try c.decodeIfPresent(String.self, forKey: .lastCheckoutURL) ?? ""
        lastCheckoutParentDir = try c.decodeIfPresent(String.self, forKey: .lastCheckoutParentDir) ?? (ConfigStore.realUserHomeDirectory + "/Desktop")
        accounts = try c.decodeIfPresent([SVNAccount].self, forKey: .accounts) ?? []
        recentCommitMessages = try c.decodeIfPresent([String].self, forKey: .recentCommitMessages) ?? []
        trustServerCertByDefault = try c.decodeIfPresent(Bool.self, forKey: .trustServerCertByDefault) ?? true
        preferredTerminal = try c.decodeIfPresent(String.self, forKey: .preferredTerminal) ?? "auto"
        favoriteFolders = try c.decodeIfPresent([String].self, forKey: .favoriteFolders) ?? []
    }
}

public final class ConfigStore {
    public static let shared = ConfigStore()
    public static let sharedStatusCachePath = "/tmp/macsvn-status-cache.json"
    public static let sharedBadgeScopePath = "/tmp/macsvn-badge-scope.json"

    public struct BadgeScope: Codable {
        public var workingCopies: [String]
        public var enableBadges: Bool
        public var monitorAllLocalFolders: Bool
        public var favoriteFolders: [String]

        public init(
            workingCopies: [String],
            enableBadges: Bool,
            monitorAllLocalFolders: Bool,
            favoriteFolders: [String] = []
        ) {
            self.workingCopies = workingCopies
            self.enableBadges = enableBadges
            self.monitorAllLocalFolders = monitorAllLocalFolders
            self.favoriteFolders = favoriteFolders
        }

        enum CodingKeys: String, CodingKey {
            case workingCopies, enableBadges, monitorAllLocalFolders, favoriteFolders
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            workingCopies = try c.decodeIfPresent([String].self, forKey: .workingCopies) ?? []
            enableBadges = try c.decodeIfPresent(Bool.self, forKey: .enableBadges) ?? true
            monitorAllLocalFolders = try c.decodeIfPresent(Bool.self, forKey: .monitorAllLocalFolders) ?? true
            favoriteFolders = try c.decodeIfPresent([String].self, forKey: .favoriteFolders) ?? []
        }
    }

    private let fm = FileManager.default
    private let queue = DispatchQueue(label: "com.macsvn.configstore")

    public static var realUserHomeDirectory: String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return String(cString: dir)
        }
        return NSHomeDirectory()
    }

    public var configDirectoryURL: URL {
        URL(fileURLWithPath: Self.realUserHomeDirectory)
            .appendingPathComponent("Library/Application Support/MacSVN", isDirectory: true)
    }

    public var configFileURL: URL {
        configDirectoryURL.appendingPathComponent("config.json")
    }

    public var statusCacheURL: URL {
        configDirectoryURL.appendingPathComponent("status_cache.json")
    }

    private init() {
        ensureDirectory()
    }

    private func ensureDirectory() {
        if !fm.fileExists(atPath: configDirectoryURL.path) {
            try? fm.createDirectory(at: configDirectoryURL, withIntermediateDirectories: true)
        }
    }

    public func load() -> MacSVNConfig {
        return queue.sync {
            guard let data = try? Data(contentsOf: configFileURL),
                  let config = try? JSONDecoder().decode(MacSVNConfig.self, from: data) else {
                return MacSVNConfig()
            }
            return config
        }
    }

    public func loadBadgeScope() -> BadgeScope {
        return queue.sync {
            let sharedURL = URL(fileURLWithPath: Self.sharedBadgeScopePath)
            if let data = try? Data(contentsOf: sharedURL),
               let scope = try? JSONDecoder().decode(BadgeScope.self, from: data) {
                return scope
            }
            if let data = try? Data(contentsOf: configFileURL),
               let config = try? JSONDecoder().decode(MacSVNConfig.self, from: data) {
                return BadgeScope(
                    workingCopies: config.workingCopies,
                    enableBadges: config.enableBadges,
                    monitorAllLocalFolders: config.monitorAllLocalFolders,
                    favoriteFolders: config.favoriteFolders
                )
            }
            return BadgeScope(workingCopies: [], enableBadges: true, monitorAllLocalFolders: true, favoriteFolders: [])
        }
    }

    public func save(_ config: MacSVNConfig) {
        queue.sync {
            ensureDirectory()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(config) {
                try? data.write(to: configFileURL, options: .atomic)
            }
            let scope = BadgeScope(
                workingCopies: config.workingCopies,
                enableBadges: config.enableBadges,
                monitorAllLocalFolders: config.monitorAllLocalFolders,
                favoriteFolders: config.favoriteFolders
            )
            if let scopeData = try? encoder.encode(scope) {
                try? scopeData.write(to: URL(fileURLWithPath: Self.sharedBadgeScopePath), options: .atomic)
            }
        }
        DistributedNotificationCenter.default().post(
            name: MacSVNIPC.configUpdatedNotification,
            object: nil,
            userInfo: nil
        )
    }

    public func addWorkingCopy(_ path: String) {
        let normalized = SVNPathHelper.normalize(path)
        var config = load()
        if !config.workingCopies.contains(normalized) {
            config.workingCopies.append(normalized)
            config.workingCopies.sort()
            save(config)
        }
    }

    public func removeWorkingCopy(_ path: String) {
        let normalized = SVNPathHelper.normalize(path)
        var config = load()
        config.workingCopies.removeAll { SVNPathHelper.normalize($0) == normalized }
        save(config)
    }

    public func addFavoriteFolder(_ path: String) {
        let normalized = SVNPathHelper.normalize(path)
        var config = load()
        if !config.favoriteFolders.contains(normalized) {
            config.favoriteFolders.append(normalized)
            save(config)
        }
    }

    public func removeFavoriteFolder(_ path: String) {
        let normalized = SVNPathHelper.normalize(path)
        var config = load()
        config.favoriteFolders.removeAll { SVNPathHelper.normalize($0) == normalized }
        save(config)
    }

    public func recordCommitMessage(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var config = load()
        config.recentCommitMessages.removeAll { $0 == trimmed }
        config.recentCommitMessages.insert(trimmed, at: 0)
        if config.recentCommitMessages.count > 20 {
            config.recentCommitMessages = Array(config.recentCommitMessages.prefix(20))
        }
        save(config)
    }

    public func saveStatusCache(_ badges: [String: String]) {
        queue.sync {
            ensureDirectory()
            if let data = try? JSONEncoder().encode(badges) {
                try? data.write(to: statusCacheURL, options: .atomic)
                try? data.write(to: URL(fileURLWithPath: Self.sharedStatusCachePath), options: .atomic)
            }
        }
        DistributedNotificationCenter.default().post(
            name: MacSVNIPC.statusUpdatedNotification,
            object: nil,
            userInfo: nil
        )
    }

    public func loadStatusCache() -> [String: String] {
        return queue.sync {
            let sharedURL = URL(fileURLWithPath: Self.sharedStatusCachePath)
            if let data = try? Data(contentsOf: sharedURL),
               let dict = try? JSONDecoder().decode([String: String].self, from: data) {
                return dict
            }
            guard let data = try? Data(contentsOf: statusCacheURL),
                  let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
                return [:]
            }
            return dict
        }
    }
}
