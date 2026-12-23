import Foundation

@main
struct MacSVNE2ETests {
    static var passed = 0
    static var failed = 0

    static func assert(_ condition: Bool, _ message: String) {
        if condition {
            passed += 1
            print("  ✅ \(message)")
        } else {
            failed += 1
            print("  ❌ FAILED: \(message)")
        }
    }

    static func main() {
        print("=== MacSVN 自动化端到端测试 (TortoiseSVN 全功能增强版) ===\n")

        // 1. Test IPC URL round-trip (including Chinese & space paths)
        print("[1/7] 测试 macsvn:// URL IPC 编解码...")
        let testPaths = ["/Users/test/我的项目/hello world.txt", "/Users/test/repo/file2.swift"]
        for action in SVNAction.allCases {
            let url = MacSVNIPC.makeActionURL(action: action, paths: testPaths, targetDir: "/Users/test/我的项目")
            assert(url != nil, "生成 URL: \(action.rawValue)")
            if let u = url, let parsed = MacSVNIPC.parseActionURL(u) {
                assert(parsed.action == action && parsed.paths == testPaths && parsed.targetDir == "/Users/test/我的项目",
                       "解析 URL 还原一致: \(action.rawValue)")
            } else {
                assert(false, "解析 URL 失败: \(action.rawValue)")
            }
        }

        // 2. Test APFS NFD/NFC path normalization & OpenSSL 3.5+ compat config
        print("\n[2/7] 测试 APFS NFD/NFC 中文路径归一化与 OpenSSL 兼容配置...")
        let nfcSample = "/Users/demo/Desktop/工作归档/测试é文件.txt".precomposedStringWithCanonicalMapping
        let nfdSample = "/Users/demo/Desktop/工作归档/测试é文件.txt".decomposedStringWithCanonicalMapping
        assert(SVNPathHelper.normalize(nfdSample) == SVNPathHelper.normalize(nfcSample),
               "APFS NFD 与 NFC 路径归一化后完全一致")

        let sanitized = AccountStore.sanitizedCommandString(arguments: [
            "commit", "--username", "alice", "--password", "SuperSecret123!", "-m", "init"
        ])
        assert(!sanitized.contains("SuperSecret123!") && sanitized.contains("********"),
               "命令日志已脱敏隐藏密码")

        let sslConfPath = SVNService.shared.ensureOpenSSLCompatConfig()
        let sslConfText = sslConfPath.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""
        assert(sslConfText.contains("Groups = X25519:P-256:P-384") && sslConfText.contains("IgnoreUnexpectedEOF") && sslConfText.contains("@SECLEVEL=0"),
               "OpenSSL 3.x/3.5+ 兼容配置包含 PQC Groups、IgnoreUnexpectedEOF 与 SECLEVEL=0")

        // 3. Test SVN CLI availability
        print("\n[3/7] 测试本机 SVN 命令行检测...")
        let avail = SVNService.shared.checkAvailability()
        assert(avail.available, "检测到 svn: \(avail.path) (v\(avail.version))")

        // 4. Real local SVN repository E2E workflow
        print("\n[4/7] 测试真实本地 SVN 仓库基础流程 (checkout -> status -> add -> commit -> diff -> log -> update)...")
        let tmpRoot = "/tmp/macsvn_e2e_\(Int(Date().timeIntervalSince1970))"
        let repoPath = "\(tmpRoot)/repo"
        let wc1Path = "\(tmpRoot)/wc1"
        let wc2Path = "\(tmpRoot)/wc2"
        let fm = FileManager.default

        defer {
            try? fm.removeItem(atPath: tmpRoot)
        }

        try? fm.createDirectory(atPath: tmpRoot, withIntermediateDirectories: true)

        let svnadminPath = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/svnadmin")
            ? "/opt/homebrew/bin/svnadmin"
            : "/usr/local/bin/svnadmin"
        let createProc = Process()
        createProc.executableURL = URL(fileURLWithPath: svnadminPath)
        createProc.arguments = ["create", repoPath]
        try? createProc.run()
        createProc.waitUntilExit()
        assert(createProc.terminationStatus == 0, "svnadmin create 本地测试仓库成功")

        let repoURL = "file://\(repoPath)"
        let trunkURL = "\(repoURL)/trunk"
        let branchesURL = "\(repoURL)/branches"
        let initDirs = SVNService.shared.runSync(arguments: ["mkdir", "--parents", "-m", "Init trunk/branches", trunkURL, branchesURL])
        assert(initDirs.isSuccess, "初始化仓库 trunk 与 branches 目录成功")

        // Checkout wc1 & wc2 from trunk
        let co1 = SVNService.shared.runSync(arguments: ["checkout", trunkURL, wc1Path])
        assert(co1.isSuccess, "检出工作副本 wc1 成功")
        assert(SVNPathHelper.isInsideWorkingCopy(wc1Path), "识别 wc1 为有效 SVN 工作副本")

        let co2 = SVNService.shared.runSync(arguments: ["checkout", trunkURL, wc2Path])
        assert(co2.isSuccess, "检出工作副本 wc2 成功")

        // Create unversioned file in wc1
        let fileA = "\(wc1Path)/hello.txt"
        try? "Line 1\nLine 2\n".write(toFile: fileA, atomically: true, encoding: .utf8)
        let st1 = SVNService.shared.fetchStatus(for: wc1Path, includeUnversioned: true)
        assert(st1.contains { $0.relativePath == "hello.txt" && $0.badge == .unversioned },
               "status XML 正确识别未跟踪文件 hello.txt")

        // Add & Commit
        let addRes = SVNService.shared.runSync(arguments: ["add", fileA], workingDirectory: wc1Path)
        assert(addRes.isSuccess, "svn add hello.txt 成功")
        let st2 = SVNService.shared.fetchStatus(for: wc1Path, includeUnversioned: true)
        assert(st2.contains { $0.relativePath == "hello.txt" && $0.badge == .added },
               "status XML 正确识别已添加文件 hello.txt")

        let ci1 = SVNService.shared.runSync(arguments: ["commit", "-m", "Initial commit from MacSVN test", fileA], workingDirectory: wc1Path)
        assert(ci1.isSuccess, "首次提交 r2 成功")

        // Verify clean badge (-v)
        let stClean = SVNService.shared.fetchStatus(for: wc1Path, includeUnversioned: true, includeNormal: true)
        assert(stClean.contains { $0.relativePath == "hello.txt" && $0.badge == .clean },
               "status -v 正确识别与服务器同步的文件为绿色对勾 (.clean)")

        // Modify fileA and check status + diff
        try? "Line 1\nLine 2 modified\nLine 3 added\n".write(toFile: fileA, atomically: true, encoding: .utf8)
        let st3 = SVNService.shared.fetchStatus(for: wc1Path, includeUnversioned: true)
        assert(st3.contains { $0.relativePath == "hello.txt" && $0.badge == .modified },
               "status XML 正确识别已修改文件 hello.txt")

        let diffText = SVNService.shared.fetchDiff(for: [fileA], workingDirectory: wc1Path)
        assert(diffText.contains("-Line 2") && diffText.contains("+Line 2 modified") && diffText.contains("+Line 3 added"),
               "fetchDiff 正确返回统一差异内容")

        let ci2 = SVNService.shared.runSync(arguments: ["commit", "-m", "Update hello.txt", fileA], workingDirectory: wc1Path)
        assert(ci2.isSuccess, "第二次提交 r3 成功")

        // Update wc2 and verify file synced
        let up2 = SVNService.shared.runSync(arguments: ["update", wc2Path], workingDirectory: wc2Path)
        assert(up2.isSuccess, "wc2 执行 update 成功")
        let syncedContent = (try? String(contentsOfFile: "\(wc2Path)/hello.txt", encoding: .utf8)) ?? ""
        assert(syncedContent.contains("Line 3 added"), "wc2 已同步最新文件内容")

        // 5. Info / Log / Revision Diff
        print("\n[5/7] 测试 Info / Log / 单版本 Diff XML 解析...")
        let repoInfo = SVNService.shared.fetchRepoInfo(for: wc2Path)
        assert(repoInfo.url == trunkURL && repoInfo.revision == "3",
               "fetchRepoInfo 正确解析 URL 与版本号 (r\(repoInfo.revision))")

        let logRes = SVNService.shared.fetchLog(for: wc2Path, limit: 10)
        assert(logRes.error == nil && logRes.entries.count == 3,
               "fetchLog 正确解析 3 条提交日志")
        assert(logRes.entries.first?.revision == "3" && logRes.entries.first?.message == "Update hello.txt",
               "最新日志内容准确 (r3)")

        let revDiff = SVNService.shared.fetchRevisionDiff(for: wc2Path, revision: "3")
        assert(revDiff.contains("+Line 3 added"), "fetchRevisionDiff 正确获取 r3 差异")

        // 6. Repo-Browser (`fetchRepoList`, `fetchFileContent`), Blame (`fetchBlame`), Ignore (`addIgnorePattern`)
        print("\n[6/7] 测试版本库浏览器 (list/cat)、逐行追溯 (blame) 与忽略规则 (svn:ignore)...")
        let listRes = SVNService.shared.fetchRepoList(url: trunkURL)
        assert(listRes.error == nil && listRes.entries.contains { $0.name == "hello.txt" && !$0.isDirectory },
               "fetchRepoList 正确解析 trunk 下文件列表")

        let catRes = SVNService.shared.fetchFileContent(url: "\(trunkURL)/hello.txt")
        assert(catRes.error == nil && catRes.content.contains("Line 3 added"),
               "fetchFileContent 正确预览远程文件内容")

        let blameRes = SVNService.shared.fetchBlame(for: "\(wc2Path)/hello.txt")
        assert(blameRes.error == nil && blameRes.lines.count == 3 && blameRes.lines[0].revision == "2" && blameRes.lines[2].revision == "3",
               "fetchBlame 正确解析逐行版本号 (r2 / r3)")

        let ignRes = SVNService.shared.addIgnorePattern("*.log", inDirectory: wc1Path)
        assert(ignRes.isSuccess, "addIgnorePattern 成功写入 svn:ignore (*.log)")
        let ignoredFile = "\(wc1Path)/debug.log"
        try? "temp".write(toFile: ignoredFile, atomically: true, encoding: .utf8)
        let stAfterIgnore = SVNService.shared.fetchStatus(for: wc1Path, includeUnversioned: true)
        assert(!stAfterIgnore.contains { $0.relativePath == "debug.log" },
               "被忽略的 debug.log 不再出现在未跟踪文件列表中")

        // 7. Branch/Tag (`svn copy`), Switch (`svn switch`), Merge (`svn merge --dry-run`)
        print("\n[7/7] 测试分支创建 (copy)、切换 (switch) 与预演合并 (merge --dry-run)...")
        let featBranchURL = "\(branchesURL)/feature-1"
        let copyRes = SVNService.shared.runSync(arguments: ["copy", "-m", "Create feature-1 branch", trunkURL, featBranchURL])
        assert(copyRes.isSuccess, "svn copy 创建分支 feature-1 成功")

        let switchRes = SVNService.shared.runSync(arguments: ["switch", featBranchURL, wc2Path], workingDirectory: wc2Path)
        assert(switchRes.isSuccess, "svn switch 切换 wc2 到 feature-1 成功")
        let switchedInfo = SVNService.shared.fetchRepoInfo(for: wc2Path)
        assert(switchedInfo.url == featBranchURL, "切换后 wc2 仓库 URL 已更新为 feature-1")

        let branchFile = "\(wc2Path)/feature.txt"
        try? "new feature\n".write(toFile: branchFile, atomically: true, encoding: .utf8)
        _ = SVNService.shared.runSync(arguments: ["add", branchFile], workingDirectory: wc2Path)
        let ciBranch = SVNService.shared.runSync(arguments: ["commit", "-m", "Add feature.txt on branch", branchFile], workingDirectory: wc2Path)
        assert(ciBranch.isSuccess, "分支提交 feature.txt 成功")

        _ = SVNService.shared.runSync(arguments: ["update", wc1Path], workingDirectory: wc1Path)
        let dryMerge = SVNService.shared.runSync(arguments: ["merge", "--dry-run", featBranchURL, wc1Path], workingDirectory: wc1Path)
        assert(dryMerge.isSuccess && dryMerge.stdout.contains("feature.txt"),
               "svn merge --dry-run 预演合并正确检测到分支新增文件 feature.txt")

        print("\n=== 测试结果: \(passed) 通过, \(failed) 失败 ===")
        if failed > 0 { exit(1) }
    }
}
