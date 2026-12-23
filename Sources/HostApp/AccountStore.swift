import Foundation
import CryptoKit

final class AccountStore {
    static let shared = AccountStore()

    private let queue = DispatchQueue(label: "com.macsvn.accountstore.credentials")
    private var credentialsFileURL: URL {
        ConfigStore.shared.configDirectoryURL.appendingPathComponent("credentials.bin")
    }
    private var keyFileURL: URL {
        ConfigStore.shared.configDirectoryURL.appendingPathComponent(".credkey")
    }

    private init() {}

    // MARK: - Accounts CRUD

    func listAccounts() -> [SVNAccount] {
        ConfigStore.shared.load().accounts
    }

    func saveAccount(_ account: SVNAccount, password: String?) {
        var config = ConfigStore.shared.load()
        var updated = account

        if updated.isDefault {
            for i in config.accounts.indices {
                config.accounts[i].isDefault = false
            }
        }

        if let idx = config.accounts.firstIndex(where: { $0.id == updated.id }) {
            config.accounts[idx] = updated
        } else {
            if config.accounts.isEmpty {
                updated.isDefault = true
            }
            config.accounts.append(updated)
        }

        ConfigStore.shared.save(config)

        if let pwd = password {
            savePassword(pwd, forAccountID: updated.id)
        }

        NotificationCenter.default.post(name: MacSVNIPC.accountsUpdatedNotification, object: nil)
    }

    func deleteAccount(id: String) {
        var config = ConfigStore.shared.load()
        config.accounts.removeAll { $0.id == id }
        if !config.accounts.contains(where: { $0.isDefault }), !config.accounts.isEmpty {
            config.accounts[0].isDefault = true
        }
        ConfigStore.shared.save(config)
        deletePassword(forAccountID: id)
        NotificationCenter.default.post(name: MacSVNIPC.accountsUpdatedNotification, object: nil)
    }

    func setDefaultAccount(id: String) {
        var config = ConfigStore.shared.load()
        for i in config.accounts.indices {
            config.accounts[i].isDefault = (config.accounts[i].id == id)
        }
        ConfigStore.shared.save(config)
        NotificationCenter.default.post(name: MacSVNIPC.accountsUpdatedNotification, object: nil)
    }

    // MARK: - Default Account Selection

    func bestAccount(forRepoURL urlString: String?) -> SVNAccount? {
        let accounts = listAccounts()
        guard !accounts.isEmpty else { return nil }
        return accounts.first(where: { $0.isDefault }) ?? accounts.first
    }

    // MARK: - Auth CLI Arguments

    func authArguments(
        for account: SVNAccount?,
        explicitUsername: String? = nil,
        explicitPassword: String? = nil,
        trustCert: Bool? = nil
    ) -> [String] {
        var args: [String] = ["--non-interactive"]

        let shouldTrust = trustCert ?? account?.trustServerCert ?? ConfigStore.shared.load().trustServerCertByDefault
        if shouldTrust {
            args.append("--trust-server-cert-failures=unknown-ca,cn-mismatch,expired,not-yet-valid,other")
            args.append(contentsOf: ["--config-option", "servers:global:http-chunked-requests=no"])
            args.append(contentsOf: ["--config-option", "servers:global:http-bulk-updates=yes"])
        }

        if let user = explicitUsername?.trimmingCharacters(in: .whitespacesAndNewlines), !user.isEmpty {
            args.append(contentsOf: ["--username", user])
            if let pass = explicitPassword, !pass.isEmpty {
                args.append(contentsOf: ["--password", pass])
            }
            return args
        }

        if let acc = account {
            if !acc.username.isEmpty {
                args.append(contentsOf: ["--username", acc.username])
            }
            if let pwd = loadPassword(forAccountID: acc.id), !pwd.isEmpty {
                args.append(contentsOf: ["--password", pwd])
            }
        }
        return args
    }

    static func sanitizedCommandString(arguments: [String]) -> String {
        var masked: [String] = []
        var maskNext = false
        for arg in arguments {
            if maskNext {
                masked.append("********")
                maskNext = false
                continue
            }
            masked.append(arg)
            if arg == "--password" {
                maskNext = true
            }
        }
        return "$ svn " + masked.joined(separator: " ")
    }

    // MARK: - Local Encrypted Credential Storage (No macOS Keychain prompts)

    private func loadOrCreateSymmetricKey() -> SymmetricKey {
        let fm = FileManager.default
        let dir = ConfigStore.shared.configDirectoryURL
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if let keyData = try? Data(contentsOf: keyFileURL), keyData.count == 32 {
            return SymmetricKey(data: keyData)
        }
        let newKey = SymmetricKey(size: .bits256)
        let rawData = newKey.withUnsafeBytes { Data($0) }
        try? rawData.write(to: keyFileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFileURL.path)
        return newKey
    }

    private func loadCredentialsMapLocked() -> [String: String] {
        guard let sealedData = try? Data(contentsOf: credentialsFileURL) else {
            return [:]
        }
        let key = loadOrCreateSymmetricKey()
        guard let box = try? AES.GCM.SealedBox(combined: sealedData),
              let plainData = try? AES.GCM.open(box, using: key),
              let dict = try? JSONDecoder().decode([String: String].self, from: plainData) else {
            return [:]
        }
        return dict
    }

    private func saveCredentialsMapLocked(_ map: [String: String]) {
        let fm = FileManager.default
        let dir = ConfigStore.shared.configDirectoryURL
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let key = loadOrCreateSymmetricKey()
        guard let plainData = try? JSONEncoder().encode(map),
              let sealedBox = try? AES.GCM.seal(plainData, using: key),
              let combined = sealedBox.combined else {
            return
        }
        try? combined.write(to: credentialsFileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: credentialsFileURL.path)
    }

    func savePassword(_ password: String, forAccountID accountID: String) {
        queue.sync {
            var map = loadCredentialsMapLocked()
            map[accountID] = password
            saveCredentialsMapLocked(map)
        }
    }

    func loadPassword(forAccountID accountID: String) -> String? {
        queue.sync {
            loadCredentialsMapLocked()[accountID]
        }
    }

    func deletePassword(forAccountID accountID: String) {
        queue.sync {
            var map = loadCredentialsMapLocked()
            map.removeValue(forKey: accountID)
            saveCredentialsMapLocked(map)
        }
    }
}
