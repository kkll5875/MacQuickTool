import AppKit
import CryptoKit
import Foundation

enum UtilityTools {

    // MARK: - Open Terminal (Terminal / iTerm2 / Warp / Tabby)

    static func tabbyAppURL() -> URL? {
        let fm = FileManager.default
        let candidates = [
            "/Applications/Tabby.app",
            ConfigStore.realUserHomeDirectory + "/Applications/Tabby.app"
        ]
        for path in candidates where fm.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    static func openInTabby(at directoryPath: String) {
        let dir = resolveDirectory(directoryPath)
        guard let tabbyURL = tabbyAppURL() else {
            showAlert(title: "未找到 Tabby", message: "未在 /Applications 或 ~/Applications 中检测到 Tabby.app。", style: .informational)
            return
        }
        let tabbyBin = tabbyURL.appendingPathComponent("Contents/MacOS/Tabby")
        DispatchQueue.global(qos: .userInitiated).async {
            if FileManager.default.isExecutableFile(atPath: tabbyBin.path) {
                let proc = Process()
                proc.executableURL = tabbyBin
                proc.arguments = ["open", dir]
                do {
                    try proc.run()
                    // Bring Tabby to front
                    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "org.tabby").first {
                        DispatchQueue.main.async {
                            app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
                        }
                    }
                    return
                } catch {
                    MacSVNLogger.shared.log("Tabby CLI open failed: \(error.localizedDescription), falling back to NSWorkspace", source: "UtilityTools", level: .warn)
                }
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open([URL(fileURLWithPath: dir)], withApplicationAt: tabbyURL, configuration: config) { _, err in
                if let err = err {
                    MacSVNLogger.shared.log("openInTabby fallback failed: \(err.localizedDescription)", source: "UtilityTools", level: .warn)
                }
            }
        }
    }

    static func openTerminal(at directoryPath: String) {
        let dir = resolveDirectory(directoryPath)
        let pref = ConfigStore.shared.load().preferredTerminal
        let fm = FileManager.default

        if pref == "tabby" {
            if tabbyAppURL() != nil {
                openInTabby(at: dir)
                return
            }
        }

        let iTermCandidates = [
            "/Applications/iTerm.app",
            ConfigStore.realUserHomeDirectory + "/Applications/iTerm.app"
        ]
        let iTermPath = iTermCandidates.first { fm.fileExists(atPath: $0) }

        let appPath: String
        switch pref {
        case "iterm":
            appPath = iTermPath ?? "/System/Applications/Utilities/Terminal.app"
        case "warp":
            appPath = fm.fileExists(atPath: "/Applications/Warp.app")
                ? "/Applications/Warp.app"
                : "/System/Applications/Utilities/Terminal.app"
        case "terminal":
            appPath = "/System/Applications/Utilities/Terminal.app"
        case "tabby":
            appPath = "/System/Applications/Utilities/Terminal.app"
        default:
            // auto: prefer iTerm2 first, then Warp / Tabby / macOS Terminal
            if let iTermPath = iTermPath {
                appPath = iTermPath
            } else if fm.fileExists(atPath: "/Applications/Warp.app") {
                appPath = "/Applications/Warp.app"
            } else if tabbyAppURL() != nil {
                openInTabby(at: dir)
                return
            } else {
                appPath = "/System/Applications/Utilities/Terminal.app"
            }
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([URL(fileURLWithPath: dir)], withApplicationAt: URL(fileURLWithPath: appPath), configuration: config) { _, err in
            if let err = err {
                MacSVNLogger.shared.log("openTerminal(\(appPath)) failed: \(err.localizedDescription)", source: "UtilityTools", level: .warn)
            }
        }
    }

    // MARK: - New File Creation

    static func createNewFile(in directoryPath: String, baseName: String, ext: String) {
        let dir = resolveDirectory(directoryPath)
        let targetURL = uniqueFileURL(in: dir, baseName: baseName, ext: ext)
        let ok = writeTemplateFile(at: targetURL, ext: ext)
        if ok {
            NSWorkspace.shared.activateFileViewerSelecting([targetURL])
            SVNService.shared.refreshBadgeCache()
        } else {
            showAlert(title: "新建文件失败", message: "无法在 \(dir) 中创建 \(targetURL.lastPathComponent)", style: .warning)
        }
    }

    static func promptCustomNewFile(in directoryPath: String) {
        let dir = resolveDirectory(directoryPath)
        let alert = NSAlert()
        alert.messageText = "新建文件"
        alert.informativeText = "目标目录: \(dir)"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        input.placeholderString = "例如：notes.md、script.py、report.docx、slides.pptx"
        input.stringValue = "新建文件.txt"
        alert.accessoryView = input
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")
        NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let rawName = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawName.isEmpty, !rawName.contains("/") else { return }

        let url = URL(fileURLWithPath: dir).appendingPathComponent(rawName)
        let finalURL: URL
        if FileManager.default.fileExists(atPath: url.path) {
            finalURL = uniqueFileURL(in: dir, baseName: url.deletingPathExtension().lastPathComponent, ext: url.pathExtension)
        } else {
            finalURL = url
        }

        if writeTemplateFile(at: finalURL, ext: finalURL.pathExtension) {
            NSWorkspace.shared.activateFileViewerSelecting([finalURL])
            SVNService.shared.refreshBadgeCache()
        } else {
            showAlert(title: "新建文件失败", message: "无法创建 \(finalURL.lastPathComponent)", style: .warning)
        }
    }

    private static func writeTemplateFile(at url: URL, ext: String) -> Bool {
        let lower = ext.lowercased()
        switch lower {
        case "docx":
            return createBlankDocx(at: url)
        case "xlsx":
            return createBlankXlsx(at: url)
        case "pptx":
            return createBlankPptx(at: url)
        case "md":
            let title = url.deletingPathExtension().lastPathComponent
            return (try? "# \(title)\n\n".write(to: url, atomically: true, encoding: .utf8)) != nil
        case "py":
            let tpl = "#!/usr/bin/env python3\n# -*- coding: utf-8 -*-\n\n\ndef main():\n    pass\n\n\nif __name__ == \"__main__\":\n    main()\n"
            return (try? tpl.write(to: url, atomically: true, encoding: .utf8)) != nil
        case "sh":
            let tpl = "#!/usr/bin/env bash\nset -euo pipefail\n\n"
            let ok = (try? tpl.write(to: url, atomically: true, encoding: .utf8)) != nil
            if ok {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
            return ok
        case "json":
            return (try? "{\n  \n}\n".write(to: url, atomically: true, encoding: .utf8)) != nil
        case "csv":
            // Include UTF-8 BOM so WPS Office & Microsoft Excel display Chinese headers cleanly
            let bom = Data([0xEF, 0xBB, 0xBF])
            let body = Data("列1,列2,列3\n".utf8)
            return (try? (bom + body).write(to: url, options: .atomic)) != nil
        default:
            return FileManager.default.createFile(atPath: url.path, contents: Data(), attributes: nil)
        }
    }

    /// Creates a valid minimal OOXML `.docx` so WPS Office and Microsoft Word open it cleanly.
    private static func createBlankDocx(at destURL: URL) -> Bool {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("macsvn_docx_\(UUID().uuidString)")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: tmpDir) }
        do {
            try fm.createDirectory(at: tmpDir.appendingPathComponent("_rels"), withIntermediateDirectories: true)
            try fm.createDirectory(at: tmpDir.appendingPathComponent("word"), withIntermediateDirectories: true)

            let contentTypes = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
              <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
              <Default Extension="xml" ContentType="application/xml"/>
              <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
            </Types>
            """
            let rels = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
            </Relationships>
            """
            let document = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
              <w:body><w:p/></w:body>
            </w:document>
            """

            try contentTypes.write(to: tmpDir.appendingPathComponent("[Content_Types].xml"), atomically: true, encoding: .utf8)
            try rels.write(to: tmpDir.appendingPathComponent("_rels/.rels"), atomically: true, encoding: .utf8)
            try document.write(to: tmpDir.appendingPathComponent("word/document.xml"), atomically: true, encoding: .utf8)
            return zipDirectory(tmpDir, to: destURL)
        } catch {
            return false
        }
    }

    /// Creates a valid minimal OOXML `.xlsx` so WPS Office and Microsoft Excel open it cleanly.
    private static func createBlankXlsx(at destURL: URL) -> Bool {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("macsvn_xlsx_\(UUID().uuidString)")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: tmpDir) }
        do {
            try fm.createDirectory(at: tmpDir.appendingPathComponent("_rels"), withIntermediateDirectories: true)
            try fm.createDirectory(at: tmpDir.appendingPathComponent("xl/_rels"), withIntermediateDirectories: true)
            try fm.createDirectory(at: tmpDir.appendingPathComponent("xl/worksheets"), withIntermediateDirectories: true)

            let contentTypes = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
              <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
              <Default Extension="xml" ContentType="application/xml"/>
              <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
              <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
            </Types>
            """
            let rels = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
            </Relationships>
            """
            let wbRels = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
            </Relationships>
            """
            let workbook = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
              <sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets>
            </workbook>
            """
            let sheet1 = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData/></worksheet>
            """

            try contentTypes.write(to: tmpDir.appendingPathComponent("[Content_Types].xml"), atomically: true, encoding: .utf8)
            try rels.write(to: tmpDir.appendingPathComponent("_rels/.rels"), atomically: true, encoding: .utf8)
            try wbRels.write(to: tmpDir.appendingPathComponent("xl/_rels/workbook.xml.rels"), atomically: true, encoding: .utf8)
            try workbook.write(to: tmpDir.appendingPathComponent("xl/workbook.xml"), atomically: true, encoding: .utf8)
            try sheet1.write(to: tmpDir.appendingPathComponent("xl/worksheets/sheet1.xml"), atomically: true, encoding: .utf8)
            return zipDirectory(tmpDir, to: destURL)
        } catch {
            return false
        }
    }

    /// Creates a valid minimal OOXML `.pptx` (16:9 blank slide) so WPS Office, PowerPoint, and Keynote open it cleanly.
    private static func createBlankPptx(at destURL: URL) -> Bool {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("macsvn_pptx_\(UUID().uuidString)")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: tmpDir) }
        do {
            try fm.createDirectory(at: tmpDir.appendingPathComponent("_rels"), withIntermediateDirectories: true)
            try fm.createDirectory(at: tmpDir.appendingPathComponent("ppt/_rels"), withIntermediateDirectories: true)
            try fm.createDirectory(at: tmpDir.appendingPathComponent("ppt/slides/_rels"), withIntermediateDirectories: true)
            try fm.createDirectory(at: tmpDir.appendingPathComponent("ppt/slideLayouts/_rels"), withIntermediateDirectories: true)
            try fm.createDirectory(at: tmpDir.appendingPathComponent("ppt/slideMasters/_rels"), withIntermediateDirectories: true)

            let contentTypes = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
              <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
              <Default Extension="xml" ContentType="application/xml"/>
              <Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>
              <Override PartName="/ppt/slides/slide1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>
              <Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/>
              <Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/>
            </Types>
            """
            let rels = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>
            </Relationships>
            """
            let pres = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
              <p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>
              <p:sldIdLst><p:sldId id="256" r:id="rId2"/></p:sldIdLst>
              <p:sldSz cx="12192000" cy="6858000"/>
              <p:notesSz cx="6858000" cy="9144000"/>
            </p:presentation>
            """
            let presRels = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>
              <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/>
            </Relationships>
            """
            let slide1 = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
              <p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld>
            </p:sld>
            """
            let slide1Rels = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>
            </Relationships>
            """
            let layout1 = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:sldLayout xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" type="blank">
              <p:cSld name="Blank"><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld>
            </p:sldLayout>
            """
            let layout1Rels = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/>
            </Relationships>
            """
            let master1 = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:sldMaster xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
              <p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld>
              <p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>
              <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>
            </p:sldMaster>
            """
            let master1Rels = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>
            </Relationships>
            """

            try contentTypes.write(to: tmpDir.appendingPathComponent("[Content_Types].xml"), atomically: true, encoding: .utf8)
            try rels.write(to: tmpDir.appendingPathComponent("_rels/.rels"), atomically: true, encoding: .utf8)
            try pres.write(to: tmpDir.appendingPathComponent("ppt/presentation.xml"), atomically: true, encoding: .utf8)
            try presRels.write(to: tmpDir.appendingPathComponent("ppt/_rels/presentation.xml.rels"), atomically: true, encoding: .utf8)
            try slide1.write(to: tmpDir.appendingPathComponent("ppt/slides/slide1.xml"), atomically: true, encoding: .utf8)
            try slide1Rels.write(to: tmpDir.appendingPathComponent("ppt/slides/_rels/slide1.xml.rels"), atomically: true, encoding: .utf8)
            try layout1.write(to: tmpDir.appendingPathComponent("ppt/slideLayouts/slideLayout1.xml"), atomically: true, encoding: .utf8)
            try layout1Rels.write(to: tmpDir.appendingPathComponent("ppt/slideLayouts/_rels/slideLayout1.xml.rels"), atomically: true, encoding: .utf8)
            try master1.write(to: tmpDir.appendingPathComponent("ppt/slideMasters/slideMaster1.xml"), atomically: true, encoding: .utf8)
            try master1Rels.write(to: tmpDir.appendingPathComponent("ppt/slideMasters/_rels/slideMaster1.xml.rels"), atomically: true, encoding: .utf8)
            return zipDirectory(tmpDir, to: destURL)
        } catch {
            return false
        }
    }

    private static func zipDirectory(_ sourceDir: URL, to destURL: URL) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        proc.currentDirectoryURL = sourceDir
        proc.arguments = ["-q", "-r", destURL.path, "."]
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Copy Path / Name / Numbered List

    static func copyPaths(_ paths: [String]) {
        let text = paths.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func copyFileNames(_ paths: [String]) {
        let names = paths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(names, forType: .string)
    }

    static func copyNumberedFileList(_ paths: [String]) {
        let fm = FileManager.default
        var names: [String] = []
        if paths.count == 1 {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: paths[0], isDirectory: &isDir), isDir.boolValue,
               let items = try? fm.contentsOfDirectory(atPath: paths[0]) {
                names = items
                    .filter { !$0.hasPrefix(".") }
                    .sorted()
            } else {
                names = [URL(fileURLWithPath: paths[0]).lastPathComponent]
            }
        } else {
            names = paths.map { URL(fileURLWithPath: $0).lastPathComponent }.sorted()
        }
        let numbered = names.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(numbered, forType: .string)
    }

    // MARK: - Favorite Folders (Jump / Copy / Move)

    static func openFavoriteFolder(_ folderPath: String) {
        guard FileManager.default.fileExists(atPath: folderPath) else {
            showAlert(title: "目录不存在", message: "常用目录已移动或删除：\(folderPath)", style: .warning)
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: folderPath))
    }

    static func transferToFavoriteFolder(sources: [String], destDir: String, move: Bool) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: destDir) else {
            showAlert(title: "目标目录不存在", message: destDir, style: .warning)
            return
        }
        var succeeded = 0
        var failed: [String] = []
        for src in sources {
            let srcURL = URL(fileURLWithPath: src)
            if SVNPathHelper.normalize(srcURL.deletingLastPathComponent().path) == SVNPathHelper.normalize(destDir) {
                continue
            }
            let base = srcURL.deletingPathExtension().lastPathComponent
            let ext = srcURL.pathExtension
            let destURL = uniqueFileURL(in: destDir, baseName: base, ext: ext)
            do {
                if move {
                    try fm.moveItem(at: srcURL, to: destURL)
                } else {
                    try fm.copyItem(at: srcURL, to: destURL)
                }
                succeeded += 1
            } catch {
                failed.append("\(srcURL.lastPathComponent): \(error.localizedDescription)")
            }
        }
        SVNService.shared.refreshBadgeCache()
        if !failed.isEmpty {
            showAlert(title: move ? "部分文件移动失败" : "部分文件复制失败", message: failed.joined(separator: "\n"), style: .warning)
        } else if succeeded > 0 {
            NSWorkspace.shared.open(URL(fileURLWithPath: destDir))
        }
    }

    // MARK: - Open in Code Editor / Keka

    static func openInCodeEditor(paths: [String]) {
        let candidates = [
            "/Applications/Cursor.app",
            "/Applications/Visual Studio Code.app",
            "/Applications/Zed.app",
            "/Applications/Sublime Text.app",
            "/System/Applications/TextEdit.app"
        ]
        guard let appPath = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            showAlert(title: "未找到代码编辑器", message: "未检测到 Cursor、VS Code、Zed 或 Sublime Text。", style: .informational)
            return
        }
        let urls = paths.map { URL(fileURLWithPath: $0) }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(urls, withApplicationAt: URL(fileURLWithPath: appPath), configuration: config)
    }

    static func openWithKeka(paths: [String]) {
        guard !paths.isEmpty else { return }
        let fm = FileManager.default
        let urls = paths.map { URL(fileURLWithPath: $0) }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true

        // 1. Prefer Keka, then other popular Mac archive apps
        let archiveApps = [
            "/Applications/Keka.app",
            "/Applications/The Unarchiver.app",
            "/Applications/Bandizip.app",
            "/Applications/BetterZip.app",
            "/Applications/eZip.app"
        ]
        if let appPath = archiveApps.first(where: { fm.fileExists(atPath: $0) }) {
            NSWorkspace.shared.open(urls, withApplicationAt: URL(fileURLWithPath: appPath), configuration: config)
            return
        }

        // 2. Fallback to macOS built-in extraction / zip compression (no third-party app required)
        let archiveExts: Set<String> = ["zip", "tar", "gz", "tgz", "bz2", "tbz2", "xz", "txz", "cpgz", "cpio", "aar"]
        let allArchives = urls.allSatisfy { archiveExts.contains($0.pathExtension.lowercased()) }
        if allArchives {
            let archiveUtility = "/System/Library/CoreServices/Applications/Archive Utility.app"
            if fm.fileExists(atPath: archiveUtility) {
                NSWorkspace.shared.open(urls, withApplicationAt: URL(fileURLWithPath: archiveUtility), configuration: config)
            } else {
                for u in urls { NSWorkspace.shared.open(u) }
            }
            return
        }

        // Compress selected files/folders into a .zip in the same directory using macOS ditto
        let parentDir = urls[0].deletingLastPathComponent().path
        let baseName = urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent : "归档"
        let zipURL = uniqueFileURL(in: parentDir, baseName: baseName, ext: "zip")

        DispatchQueue.global(qos: .userInitiated).async {
            var ok = false
            if urls.count == 1 {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                proc.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", urls[0].path, zipURL.path]
                if (try? proc.run()) != nil {
                    proc.waitUntilExit()
                    ok = (proc.terminationStatus == 0)
                }
            } else {
                let stage = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("macsvn_zip_\(UUID().uuidString)")
                let bgFM = FileManager.default
                defer { try? bgFM.removeItem(at: stage) }
                if (try? bgFM.createDirectory(at: stage, withIntermediateDirectories: true)) != nil {
                    for u in urls {
                        let dst = stage.appendingPathComponent(u.lastPathComponent)
                        try? bgFM.copyItem(at: u, to: dst)
                    }
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                    proc.arguments = ["-c", "-k", "--sequesterRsrc", stage.path, zipURL.path]
                    if (try? proc.run()) != nil {
                        proc.waitUntilExit()
                        ok = (proc.terminationStatus == 0)
                    }
                }
            }
            DispatchQueue.main.async {
                if ok {
                    NSWorkspace.shared.activateFileViewerSelecting([zipURL])
                    SVNService.shared.refreshBadgeCache()
                } else {
                    showAlert(title: "压缩失败", message: "无法创建压缩包：\(zipURL.lastPathComponent)", style: .warning)
                }
            }
        }
    }

    // MARK: - Toggle Hidden Files

    static func toggleHiddenFiles() {
        let defaults = UserDefaults(suiteName: "com.apple.finder")
        let currentlyShowing = defaults?.bool(forKey: "AppleShowAllFiles") ?? false
        let nextVal = !currentlyShowing

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        proc.arguments = ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", nextVal ? "TRUE" : "FALSE"]
        try? proc.run()
        proc.waitUntilExit()

        let kill = Process()
        kill.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        kill.arguments = ["Finder"]
        try? kill.run()
    }

    // MARK: - Streaming File Checksum (MD5 / SHA-1 / SHA-256)

    static func showFileChecksum(paths: [String]) {
        guard !paths.isEmpty else { return }
        let win = HashWindowController(paths: paths)
        WindowManager.shared.present(win)
    }

    // MARK: - Clean .DS_Store

    static func cleanDSStore(in directoryPath: String) {
        let dir = resolveDirectory(directoryPath)
        let fm = FileManager.default
        var removed = 0
        if let enumerator = fm.enumerator(atPath: dir) {
            while let rel = enumerator.nextObject() as? String {
                if rel.hasSuffix(".DS_Store") {
                    let full = (dir as NSString).appendingPathComponent(rel)
                    if (try? fm.removeItem(atPath: full)) != nil {
                        removed += 1
                    }
                }
            }
        }
        SVNService.shared.refreshBadgeCache()
        showAlert(
            title: "清理 .DS_Store 完成",
            message: removed > 0 ? "已从 \(dir) 递归清理 \(removed) 个 .DS_Store 文件。" : "当前目录下未发现 .DS_Store 文件。",
            style: .informational
        )
    }

    // MARK: - Permanent Delete

    static func promptPermanentDelete(paths: [String]) {
        guard !paths.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "确认彻底删除以下 \(paths.count) 个项目？"
        alert.informativeText = "此操作不会经过废纸篓，删除后无法恢复：\n" +
            paths.prefix(8).joined(separator: "\n") + (paths.count > 8 ? "\n…等共 \(paths.count) 项" : "")
        alert.alertStyle = .critical
        alert.addButton(withTitle: "彻底删除")
        alert.addButton(withTitle: "取消")
        NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        var failed: [String] = []
        for p in paths {
            do {
                try FileManager.default.removeItem(atPath: p)
            } catch {
                failed.append("\(URL(fileURLWithPath: p).lastPathComponent): \(error.localizedDescription)")
            }
        }
        SVNService.shared.refreshBadgeCache()
        if !failed.isEmpty {
            showAlert(title: "部分项目删除失败", message: failed.joined(separator: "\n"), style: .warning)
        }
    }

    // MARK: - Helpers

    private static func resolveDirectory(_ path: String) -> String {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            return path
        }
        return URL(fileURLWithPath: path).deletingLastPathComponent().path
    }

    private static func uniqueFileURL(in dir: String, baseName: String, ext: String) -> URL {
        let dirURL = URL(fileURLWithPath: dir)
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var candidate = dirURL.appendingPathComponent("\(baseName)\(suffix)")
        var idx = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dirURL.appendingPathComponent("\(baseName) \(idx)\(suffix)")
            idx += 1
        }
        return candidate
    }

    private static func showAlert(title: String, message: String, style: NSAlert.Style) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        alert.addButton(withTitle: "确定")
        NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        alert.runModal()
    }
}
