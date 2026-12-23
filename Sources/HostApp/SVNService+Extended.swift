import Foundation

extension SVNService {
    // MARK: - Repo-Browser (`svn list --xml --depth immediates`)

    public func fetchRepoList(
        url: String,
        revision: String = "HEAD",
        account: SVNAccount? = nil
    ) -> (entries: [SVNListEntry], error: String?) {
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let acc = account ?? AccountStore.shared.bestAccount(forRepoURL: trimmedURL)
        var args = ["list", "--xml", "--depth", "immediates"]
        let rev = revision.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rev.isEmpty && rev.uppercased() != "HEAD" {
            args.append(contentsOf: ["-r", rev])
        }
        args.append(contentsOf: AccountStore.shared.authArguments(for: acc))
        args.append(trimmedURL)

        let res = runSync(arguments: args)
        guard res.isSuccess, let data = res.stdout.data(using: .utf8) else {
            return ([], res.stderr.isEmpty ? "读取版本库目录失败 (退出码 \(res.exitCode))" : res.stderr)
        }
        let entries = SVNListXMLParser(parentURL: trimmedURL).parse(data: data)
        return (entries, nil)
    }

    // MARK: - Cat (`svn cat`)

    public func fetchFileContent(
        url: String,
        revision: String = "HEAD",
        account: SVNAccount? = nil
    ) -> (content: String, error: String?) {
        let acc = account ?? AccountStore.shared.bestAccount(forRepoURL: url)
        var args = ["cat"]
        let rev = revision.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rev.isEmpty && rev.uppercased() != "HEAD" {
            args.append(contentsOf: ["-r", rev])
        }
        args.append(contentsOf: AccountStore.shared.authArguments(for: acc))
        args.append(url)
        let res = runSync(arguments: args)
        if res.isSuccess {
            return (res.stdout, nil)
        }
        return ("", res.stderr.isEmpty ? "读取文件内容失败 (退出码 \(res.exitCode))" : res.stderr)
    }

    // MARK: - Blame (`svn blame --xml`)

    public func fetchBlame(
        for targetPath: String,
        account: SVNAccount? = nil
    ) -> (lines: [SVNBlameLine], error: String?) {
        let acc = account ?? resolveAccount(for: targetPath).account
        var args = ["blame", "--xml"]
        args.append(contentsOf: AccountStore.shared.authArguments(for: acc))
        args.append(targetPath)

        let res = runSync(arguments: args)
        guard res.isSuccess, let data = res.stdout.data(using: .utf8) else {
            return ([], res.stderr.isEmpty ? "Blame 执行失败 (退出码 \(res.exitCode))" : res.stderr)
        }

        let rawFile = (try? String(contentsOfFile: targetPath, encoding: .utf8)) ?? ""
        let fileLines = rawFile.components(separatedBy: "\n")
        let parsed = SVNBlameXMLParser(fileLines: fileLines).parse(data: data)
        return (parsed, nil)
    }

    // MARK: - Ignore (`svn:ignore`)

    public func addIgnorePattern(_ pattern: String, inDirectory directory: String) -> SVNCommandResult {
        let existingRes = runSync(arguments: ["propget", "svn:ignore", directory], workingDirectory: directory)
        var lines = existingRes.stdout
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if !lines.contains(pattern) {
            lines.append(pattern)
        }
        let tempFile = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("macsvn_ignore_\(UUID().uuidString).txt")
        let payload = lines.joined(separator: "\n") + "\n"
        try? payload.write(to: tempFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        return runSync(arguments: ["propset", "svn:ignore", "-F", tempFile.path, directory], workingDirectory: directory)
    }
}

// MARK: - XML Parsers for List & Blame

private final class SVNListXMLParser: NSObject, XMLParserDelegate {
    private let parentURL: String
    private var entries: [SVNListEntry] = []

    private var kind = ""
    private var name = ""
    private var size: Int64?
    private var revision = ""
    private var author = ""
    private var date = ""
    private var buffer = ""

    init(parentURL: String) {
        self.parentURL = parentURL.hasSuffix("/") ? String(parentURL.dropLast()) : parentURL
    }

    func parse(data: Data) -> [SVNListEntry] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return entries.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        buffer = ""
        if elementName == "entry" {
            kind = attributeDict["kind"] ?? "file"
            name = ""
            size = nil
            revision = ""
            author = ""
            date = ""
        } else if elementName == "commit" {
            revision = attributeDict["revision"] ?? ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer.append(string)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "name": name = trimmed
        case "size": size = Int64(trimmed)
        case "author": author = trimmed
        case "date": date = formatDate(trimmed)
        case "entry":
            if !name.isEmpty {
                let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
                let full = "\(parentURL)/\(encoded)"
                entries.append(SVNListEntry(
                    name: name,
                    fullURL: full,
                    kind: kind,
                    size: size,
                    revision: revision,
                    author: author,
                    date: date
                ))
            }
        default: break
        }
        buffer = ""
    }

    private func formatDate(_ iso: String) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) {
            let out = DateFormatter()
            out.dateFormat = "yyyy-MM-dd HH:mm"
            return out.string(from: d)
        }
        return iso
    }
}

private final class SVNBlameXMLParser: NSObject, XMLParserDelegate {
    private let fileLines: [String]
    private var results: [SVNBlameLine] = []

    private var lineNumber = 0
    private var revision = ""
    private var author = ""
    private var date = ""
    private var buffer = ""

    init(fileLines: [String]) {
        self.fileLines = fileLines
    }

    func parse(data: Data) -> [SVNBlameLine] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return results
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        buffer = ""
        if elementName == "entry" {
            lineNumber = Int(attributeDict["line-number"] ?? "0") ?? 0
            revision = ""
            author = ""
            date = ""
        } else if elementName == "commit" {
            revision = attributeDict["revision"] ?? ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer.append(string)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "author": author = trimmed
        case "date": date = String(trimmed.prefix(10))
        case "entry":
            let content = (lineNumber > 0 && lineNumber - 1 < fileLines.count) ? fileLines[lineNumber - 1] : ""
            results.append(SVNBlameLine(
                lineNumber: lineNumber,
                revision: revision.isEmpty ? "-" : revision,
                author: author.isEmpty ? "-" : author,
                date: date.isEmpty ? "-" : date,
                content: content
            ))
        default: break
        }
        buffer = ""
    }
}
