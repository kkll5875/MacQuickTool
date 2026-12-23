import Foundation

public enum MacSVNLogLevel: String {
    case info = "INFO"
    case warn = "WARN"
    case error = "ERROR"
}

public final class MacSVNLogger {
    public static let shared = MacSVNLogger()

    public static let logFilePath = "/tmp/macsvn-debug.log"

    private let queue = DispatchQueue(label: "com.macsvn.logger")
    private let formatter: DateFormatter

    private init() {
        formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    }

    public func log(
        _ message: String,
        source: String,
        level: MacSVNLogLevel = .info
    ) {
        let timestamp = formatter.string(from: Date())
        let pid = ProcessInfo.processInfo.processIdentifier
        let line = "[\(timestamp)] [\(source):\(pid)] [\(level.rawValue)] \(message)\n"

        NSLog("%@", "[\(source)] [\(level.rawValue)] \(message)")

        queue.async {
            let url = URL(fileURLWithPath: Self.logFilePath)
            let data = Data(line.utf8)
            if FileManager.default.fileExists(atPath: Self.logFilePath) {
                if let handle = try? FileHandle(forWritingTo: url) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                    try? handle.close()
                }
            } else {
                try? data.write(to: url, options: .atomic)
                // Make world-writable so both sandboxed extension and unsandboxed host app can append
                try? FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: Self.logFilePath)
            }
        }
    }

    public static func sanitize(arguments: [String]) -> String {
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
        return masked.joined(separator: " ")
    }
}
