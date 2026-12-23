import AppKit

final class WindowManager {
    static let shared = WindowManager()

    private var openControllers: [NSWindowController] = []
    private var preferencesController: PreferencesWindowController?
    private var accountsController: AccountsWindowController?
    private var permissionGuideController: PermissionGuideWindowController?

    private init() {}

    private func activateAppAndFront(_ window: NSWindow?) {
        NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    func register(_ controller: NSWindowController) {
        openControllers.append(controller)
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: controller.window,
            queue: .main
        ) { [weak self, weak controller] _ in
            guard let self = self, let controller = controller else { return }
            self.openControllers.removeAll { $0 === controller }
        }
    }

    func handleAction(_ action: SVNAction, paths: [String], targetDir: String?) {
        MacSVNLogger.shared.log("WindowManager.handleAction op=\(action.rawValue) paths=\(paths) targetDir=\(targetDir ?? "nil")", source: "HostApp")

        let primaryPath = paths.first ?? targetDir ?? ConfigStore.realUserHomeDirectory + "/Desktop"
        let effectiveDir = targetDir ?? primaryPath
        let activeTargets = paths.isEmpty ? [effectiveDir] : paths

        // Fast utility actions that should not steal focus into MacSVN
        switch action {
        case .openTerminal:
            UtilityTools.openTerminal(at: effectiveDir)
            return
        case .newFileTxt:
            UtilityTools.createNewFile(in: effectiveDir, baseName: "新建文本文档", ext: "txt")
            return
        case .newFileMd:
            UtilityTools.createNewFile(in: effectiveDir, baseName: "新建文档", ext: "md")
            return
        case .newFileDocx:
            UtilityTools.createNewFile(in: effectiveDir, baseName: "新建文档", ext: "docx")
            return
        case .newFileXlsx:
            UtilityTools.createNewFile(in: effectiveDir, baseName: "新建表格", ext: "xlsx")
            return
        case .newFilePptx:
            UtilityTools.createNewFile(in: effectiveDir, baseName: "新建演示文稿", ext: "pptx")
            return
        case .newFileJson:
            UtilityTools.createNewFile(in: effectiveDir, baseName: "data", ext: "json")
            return
        case .newFileCsv:
            UtilityTools.createNewFile(in: effectiveDir, baseName: "新建数据", ext: "csv")
            return
        case .newFilePy:
            UtilityTools.createNewFile(in: effectiveDir, baseName: "script", ext: "py")
            return
        case .newFileSh:
            UtilityTools.createNewFile(in: effectiveDir, baseName: "script", ext: "sh")
            return
        case .copyPath:
            UtilityTools.copyPaths(activeTargets)
            return
        case .copyFileName:
            UtilityTools.copyFileNames(activeTargets)
            return
        case .copyFileList:
            UtilityTools.copyNumberedFileList(activeTargets)
            return
        case .openFavoriteFolder:
            UtilityTools.openFavoriteFolder(effectiveDir)
            return
        case .copyToFavoriteFolder:
            UtilityTools.transferToFavoriteFolder(sources: activeTargets, destDir: effectiveDir, move: false)
            return
        case .moveToFavoriteFolder:
            UtilityTools.transferToFavoriteFolder(sources: activeTargets, destDir: effectiveDir, move: true)
            return
        case .openInEditor:
            UtilityTools.openInCodeEditor(paths: activeTargets)
            return
        case .openInTabby:
            UtilityTools.openInTabby(at: effectiveDir)
            return
        case .openWithKeka:
            UtilityTools.openWithKeka(paths: activeTargets)
            return
        case .toggleHiddenFiles:
            UtilityTools.toggleHiddenFiles()
            return
        default:
            break
        }

        NSRunningApplication.current.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        NSApp.activate(ignoringOtherApps: true)

        switch action {
        case .checkout:
            showCheckout(defaultParentDir: effectiveDir)

        case .update:
            let targets = activeTargets
            let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: targets[0])
            let controller = UpdateWindowController(targetPaths: targets, workingCopyRoot: wcRoot)
            present(controller)

        case .commit:
            let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: primaryPath) ?? primaryPath
            let controller = CommitWindowController(targetPaths: paths.isEmpty ? [wcRoot] : paths, workingCopyRoot: wcRoot)
            present(controller)

        case .status:
            let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: primaryPath) ?? primaryPath
            let controller = StatusWindowController(targetPath: primaryPath, workingCopyRoot: wcRoot)
            present(controller)

        case .diff:
            let targets = activeTargets
            let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: targets[0])
            let controller = DiffWindowController(paths: targets, workingDirectory: wcRoot)
            present(controller)

        case .log:
            let controller = LogWindowController(targetPath: primaryPath)
            present(controller)

        case .add:
            let targets = activeTargets
            let controller = OperationLogWindowController(
                title: "SVN 添加 (Add)",
                subtitle: targets.joined(separator: "\n"),
                arguments: ["add", "--parents"] + SVNPathHelper.svnArgs(targets),
                workingDirectory: SVNPathHelper.findWorkingCopyRoot(for: targets[0]),
                refreshBadgesAfter: true,
                includeAuth: false,
                revealPath: targets.first
            )
            present(controller)

        case .delete:
            confirmDelete(targets: activeTargets)

        case .revert:
            confirmRevert(targets: activeTargets)

        case .cleanup:
            let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: primaryPath) ?? primaryPath
            let controller = OperationLogWindowController(
                title: "SVN 清理 (Cleanup)",
                subtitle: wcRoot,
                arguments: ["cleanup", SVNPathHelper.svnArg(wcRoot)],
                workingDirectory: wcRoot,
                refreshBadgesAfter: true,
                includeAuth: false,
                revealPath: wcRoot
            )
            present(controller)

        case .lock:
            promptLock(targets: activeTargets)

        case .unlock:
            let targets = activeTargets
            let controller = OperationLogWindowController(
                title: "SVN 解锁 (Unlock)",
                subtitle: targets.joined(separator: "\n"),
                arguments: ["unlock"] + SVNPathHelper.svnArgs(targets),
                workingDirectory: SVNPathHelper.findWorkingCopyRoot(for: targets[0]),
                refreshBadgesAfter: true,
                includeAuth: true,
                revealPath: targets.first
            )
            present(controller)

        case .resolve:
            promptResolve(targets: activeTargets)

        case .export:
            promptExport(sourcePath: primaryPath)

        case .info:
            let infoText = SVNService.shared.fetchInfo(for: primaryPath)
            let controller = InfoTextWindowController(
                title: "SVN 属性信息 - \(URL(fileURLWithPath: primaryPath).lastPathComponent)",
                content: infoText
            )
            present(controller)

        case .blame:
            let controller = BlameWindowController(targetPath: primaryPath)
            present(controller)

        case .repoBrowser:
            let info = SVNService.shared.fetchRepoInfo(for: primaryPath)
            let initialURL = info.url.isEmpty ? ConfigStore.shared.load().lastCheckoutURL : info.url
            let controller = RepoBrowserWindowController(initialURL: initialURL)
            present(controller)

        case .branchTag:
            let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: primaryPath) ?? primaryPath
            let controller = BranchTagWindowController(workingCopyRoot: wcRoot)
            present(controller)

        case .switchBranch:
            let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: primaryPath) ?? primaryPath
            let controller = SwitchWindowController(workingCopyRoot: wcRoot)
            present(controller)

        case .merge:
            let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: primaryPath) ?? primaryPath
            let controller = MergeWindowController(workingCopyRoot: wcRoot)
            present(controller)

        case .relocate:
            let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: primaryPath) ?? primaryPath
            promptRelocate(workingCopyRoot: wcRoot)

        case .ignore:
            promptIgnore(targets: activeTargets)

        case .sslDiagnostics:
            let info = SVNService.shared.fetchRepoInfo(for: primaryPath)
            let initialURL = info.url.isEmpty ? ConfigStore.shared.load().lastCheckoutURL : info.url
            let controller = SSLDiagnosticsWindowController(initialURL: initialURL.isEmpty ? nil : initialURL)
            present(controller)

        case .accounts:
            showAccounts()

        case .preferences:
            showPreferences()

        case .newFileCustom:
            UtilityTools.promptCustomNewFile(in: effectiveDir)

        case .fileChecksum:
            UtilityTools.showFileChecksum(paths: activeTargets)

        case .cleanDSStore:
            UtilityTools.cleanDSStore(in: effectiveDir)

        case .permanentDelete:
            UtilityTools.promptPermanentDelete(paths: activeTargets)

        case .openTerminal, .newFileTxt, .newFileMd, .newFileDocx, .newFileXlsx, .newFilePptx, .newFileJson, .newFileCsv, .newFilePy, .newFileSh,
             .copyPath, .copyFileName, .copyFileList, .openFavoriteFolder, .copyToFavoriteFolder, .moveToFavoriteFolder,
             .openInEditor, .openInTabby, .openWithKeka, .toggleHiddenFiles:
            break
        }
    }

    func showCheckout(defaultParentDir: String) {
        let controller = CheckoutWindowController(defaultParentDir: defaultParentDir)
        present(controller)
    }

    func showAccounts() {
        if let existing = accountsController {
            existing.reloadAccounts(selectID: nil)
            existing.showWindow(nil)
            activateAppAndFront(existing.window)
            return
        }
        let controller = AccountsWindowController()
        accountsController = controller
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: controller.window,
            queue: .main
        ) { [weak self] _ in
            self?.accountsController = nil
        }
        controller.showWindow(nil)
        activateAppAndFront(controller.window)
    }

    func showPreferences() {
        if let existing = preferencesController {
            existing.reload()
            existing.showWindow(nil)
            activateAppAndFront(existing.window)
            return
        }
        let controller = PreferencesWindowController()
        preferencesController = controller
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: controller.window,
            queue: .main
        ) { [weak self] _ in
            self?.preferencesController = nil
        }
        controller.showWindow(nil)
        activateAppAndFront(controller.window)
    }

    func showPermissionGuide() {
        if let existing = permissionGuideController {
            existing.refreshStatus()
            existing.showWindow(nil)
            activateAppAndFront(existing.window)
            return
        }
        let controller = PermissionGuideWindowController()
        permissionGuideController = controller
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: controller.window,
            queue: .main
        ) { [weak self] _ in
            self?.permissionGuideController = nil
        }
        controller.showWindow(nil)
        activateAppAndFront(controller.window)
    }

    func present(_ controller: NSWindowController) {
        register(controller)
        controller.showWindow(nil)
        activateAppAndFront(controller.window)
        MacSVNLogger.shared.log("Presented window title=\(controller.window?.title ?? "nil") visible=\(controller.window?.isVisible ?? false) isKey=\(controller.window?.isKeyWindow ?? false)", source: "HostApp")
    }

    private func confirmDelete(targets: [String]) {
        let alert = NSAlert()
        alert.messageText = "确认从 SVN 删除以下项目？"
        alert.informativeText = targets.prefix(8).joined(separator: "\n") + (targets.count > 8 ? "\n…等共 \(targets.count) 项" : "")
        alert.alertStyle = .warning
        alert.addButton(withTitle: "删除 (svn delete)")
        alert.addButton(withTitle: "取消")

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let controller = OperationLogWindowController(
            title: "SVN 删除 (Delete)",
            subtitle: targets.joined(separator: "\n"),
            arguments: ["delete"] + SVNPathHelper.svnArgs(targets),
            workingDirectory: SVNPathHelper.findWorkingCopyRoot(for: targets[0]),
            refreshBadgesAfter: true,
            includeAuth: false,
            revealPath: targets.first
        )
        present(controller)
    }

    private func confirmRevert(targets: [String]) {
        let alert = NSAlert()
        alert.messageText = "确认还原本地修改？"
        alert.informativeText = "此操作将丢弃以下项目的所有未提交修改（递归）：\n" +
            targets.prefix(8).joined(separator: "\n") + (targets.count > 8 ? "\n…等共 \(targets.count) 项" : "")
        alert.alertStyle = .warning
        alert.addButton(withTitle: "还原 (svn revert -R)")
        alert.addButton(withTitle: "取消")

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let controller = OperationLogWindowController(
            title: "SVN 还原 (Revert)",
            subtitle: targets.joined(separator: "\n"),
            arguments: ["revert", "-R"] + SVNPathHelper.svnArgs(targets),
            workingDirectory: SVNPathHelper.findWorkingCopyRoot(for: targets[0]),
            refreshBadgesAfter: true,
            includeAuth: false,
            revealPath: targets.first
        )
        present(controller)
    }

    private func promptLock(targets: [String]) {
        let alert = NSAlert()
        alert.messageText = "SVN 锁定 (Lock)"
        alert.informativeText = "可选输入锁定说明："
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        input.placeholderString = "例如：正在修改此文件"
        alert.accessoryView = input
        alert.addButton(withTitle: "锁定")
        alert.addButton(withTitle: "取消")

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var args = ["lock"]
        let msg = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !msg.isEmpty {
            args.append(contentsOf: ["-m", msg])
        }
        args.append(contentsOf: SVNPathHelper.svnArgs(targets))

        let controller = OperationLogWindowController(
            title: "SVN 锁定 (Lock)",
            subtitle: targets.joined(separator: "\n"),
            arguments: args,
            workingDirectory: SVNPathHelper.findWorkingCopyRoot(for: targets[0]),
            refreshBadgesAfter: true,
            includeAuth: true,
            revealPath: targets.first
        )
        present(controller)
    }

    private func promptResolve(targets: [String]) {
        let alert = NSAlert()
        alert.messageText = "SVN 解决冲突 (Resolve)"
        alert.informativeText = "请选择冲突解决策略："
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26))
        popup.addItems(withTitles: [
            "working (保留本地工作副本)",
            "mine-full (全部采用本地版本)",
            "theirs-full (全部采用服务器版本)",
            "base (恢复到基准版本)"
        ])
        alert.accessoryView = popup
        alert.addButton(withTitle: "解决冲突")
        alert.addButton(withTitle: "取消")

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let strategy: String
        switch popup.indexOfSelectedItem {
        case 1: strategy = "mine-full"
        case 2: strategy = "theirs-full"
        case 3: strategy = "base"
        default: strategy = "working"
        }

        let controller = OperationLogWindowController(
            title: "SVN 解决冲突 (\(strategy))",
            subtitle: targets.joined(separator: "\n"),
            arguments: ["resolve", "-R", "--accept", strategy] + SVNPathHelper.svnArgs(targets),
            workingDirectory: SVNPathHelper.findWorkingCopyRoot(for: targets[0]),
            refreshBadgesAfter: true,
            includeAuth: false,
            revealPath: targets.first
        )
        present(controller)
    }

    private func promptExport(sourcePath: String) {
        let panel = NSOpenPanel()
        panel.title = "选择导出目标目录"
        panel.prompt = "导出到此处"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        let targetName = URL(fileURLWithPath: sourcePath).lastPathComponent
        let destPath = dest.appendingPathComponent(targetName).path

        let controller = OperationLogWindowController(
            title: "SVN 导出 (Export)",
            subtitle: "\(sourcePath) → \(destPath)",
            arguments: ["export", SVNPathHelper.svnArg(sourcePath), destPath],
            workingDirectory: nil,
            refreshBadgesAfter: false,
            includeAuth: false,
            revealPath: destPath
        )
        present(controller)
    }

    private func promptRelocate(workingCopyRoot: String) {
        let info = SVNService.shared.fetchRepoInfo(for: workingCopyRoot)
        let currentURL = info.url
        let alert = NSAlert()
        alert.messageText = "SVN 重新定位仓库地址 (Relocate)"
        alert.informativeText = "仅当同一 SVN 仓库迁移了域名/IP/协议时使用。"

        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 174))
        let curTitle = NSTextField(labelWithString: "当前仓库 URL:")
        curTitle.font = .systemFont(ofSize: 12, weight: .medium)
        curTitle.frame = NSRect(x: 0, y: 156, width: 460, height: 16)
        let curBox = SVNURLTextBox(frame: NSRect(x: 0, y: 88, width: 460, height: 66), editable: false)
        curBox.displayText = UIHelpers.prettyURL(currentURL)

        let newTitle = NSTextField(labelWithString: "新的仓库 URL:")
        newTitle.font = .systemFont(ofSize: 12, weight: .medium)
        newTitle.frame = NSRect(x: 0, y: 68, width: 460, height: 16)
        let newBox = SVNURLTextBox(frame: NSRect(x: 0, y: 0, width: 460, height: 66), editable: true)
        newBox.urlString = currentURL

        accessory.addSubview(curTitle)
        accessory.addSubview(curBox)
        accessory.addSubview(newTitle)
        accessory.addSubview(newBox)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "重新定位 (Relocate)")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let newURL = newBox.urlString
        guard !newURL.isEmpty, newURL != currentURL else { return }

        let controller = OperationLogWindowController(
            title: "SVN 重新定位 (Relocate)",
            subtitle: "\(UIHelpers.prettyURL(currentURL)) → \(UIHelpers.prettyURL(newURL))",
            arguments: ["relocate", newURL, workingCopyRoot],
            workingDirectory: workingCopyRoot,
            refreshBadgesAfter: true,
            includeAuth: true,
            revealPath: workingCopyRoot
        )
        present(controller)
    }

    private func promptIgnore(targets: [String]) {
        guard let first = targets.first else { return }
        let url = URL(fileURLWithPath: first)
        let fileName = url.lastPathComponent
        let ext = url.pathExtension
        let parentDir = url.deletingLastPathComponent().path

        let alert = NSAlert()
        alert.messageText = "添加到忽略列表 (svn:ignore)"
        alert.informativeText = "将在父目录 \(parentDir) 的 svn:ignore 属性中追加规则："
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        popup.addItem(withTitle: "按文件名忽略：\(fileName)")
        if !ext.isEmpty {
            popup.addItem(withTitle: "按扩展名忽略所有：*.\(ext)")
        }
        alert.accessoryView = popup
        alert.addButton(withTitle: "添加到忽略列表")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let pattern = (popup.indexOfSelectedItem == 1 && !ext.isEmpty) ? "*.\(ext)" : fileName
        let res = SVNService.shared.addIgnorePattern(pattern, inDirectory: parentDir)
        let msgAlert = NSAlert()
        if res.isSuccess {
            msgAlert.messageText = "已添加忽略规则：\(pattern)"
            msgAlert.informativeText = "父目录 \(parentDir) 的 svn:ignore 属性已更新，请提交父目录以同步到仓库。"
            SVNService.shared.refreshBadgeCache()
        } else {
            msgAlert.messageText = "设置忽略规则失败"
            msgAlert.informativeText = res.stderr
            msgAlert.alertStyle = .warning
        }
        msgAlert.runModal()
    }
}
