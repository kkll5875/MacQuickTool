import Cocoa
import FinderSync

@objc(FinderSync)
final class FinderSync: FIFinderSync {
    private var badgeCache: [String: String] = [:]
    private var requestedURLs: Set<URL> = []
    private var reportedRoots: Set<String> = []
    private var lastCacheModDate: Date?
    private var lastRefreshPostTime: Date = .distantPast
    private let cacheQueue = DispatchQueue(label: "com.macsvn.findersync.cache")
    private static let observedRootsFilePath = "/tmp/macsvn-observed-roots.txt"

    // Cached from the most recent menu(for:) call as fallback when Finder invokes the action
    private var lastMenuPaths: [String] = []
    private var lastMenuTargetDir: String = ""
    private var lastMenuKind: FIMenuKind = .contextualMenuForItems

    private static let actionTagBase = 1000
    private static let openFavoriteTagBase = 2000
    private static let copyFavoriteTagBase = 3000
    private static let moveFavoriteTagBase = 4000

    override init() {
        super.init()
        MacSVNLogger.shared.log("FinderSync initialized, bundle=\(Bundle.main.bundlePath)", source: "FinderSync")
        registerBadges()
        reloadConfiguration()
        reloadBadgeCache()

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(
            self,
            selector: #selector(handleConfigUpdated),
            name: MacSVNIPC.configUpdatedNotification,
            object: nil
        )
        dnc.addObserver(
            self,
            selector: #selector(handleStatusUpdated),
            name: MacSVNIPC.statusUpdatedNotification,
            object: nil
        )
    }

    // MARK: - Setup

    private func registerBadges() {
        let controller = FIFinderSyncController.default()
        // TortoiseSVN-inspired icon overlay palette rendered via offscreen CGContext
        // (avoids nested lockFocus() corruption in headless FinderSync XPC processes).
        let allBadges: [SVNFileBadge] = [.clean, .modified, .added, .deleted, .missing, .conflicted, .unversioned, .locked, .replaced]
        for badge in allBadges {
            if let img = makeVectorBadgeImage(for: badge) {
                controller.setBadgeImage(img, label: badge.label, forBadgeIdentifier: badge.badgeIdentifier)
            }
        }
        MacSVNLogger.shared.log("Registered \(allBadges.count) vector TortoiseSVN badge images", source: "FinderSync")
    }

    private func makeVectorBadgeImage(for badge: SVNFileBadge) -> NSImage? {
        let px = 128
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: 64, height: 64)

        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        defer { NSGraphicsContext.restoreGraphicsState() }

        let cg = ctx.cgContext
        cg.setAllowsAntialiasing(true)
        cg.setShouldAntialias(true)

        let fillColor: NSColor
        switch badge {
        case .clean, .normal: fillColor = NSColor(srgbRed: 0.14, green: 0.72, blue: 0.28, alpha: 1.0)
        case .modified:       fillColor = NSColor(srgbRed: 0.90, green: 0.20, blue: 0.18, alpha: 1.0)
        case .added:          fillColor = NSColor(srgbRed: 0.12, green: 0.48, blue: 0.95, alpha: 1.0)
        case .deleted, .missing: fillColor = NSColor(srgbRed: 0.85, green: 0.16, blue: 0.16, alpha: 1.0)
        case .conflicted:     fillColor = NSColor(srgbRed: 0.96, green: 0.62, blue: 0.08, alpha: 1.0)
        case .unversioned:    fillColor = NSColor(srgbRed: 0.48, green: 0.52, blue: 0.58, alpha: 1.0)
        case .locked:         fillColor = NSColor(srgbRed: 0.88, green: 0.66, blue: 0.08, alpha: 1.0)
        case .replaced:       fillColor = NSColor(srgbRed: 0.08, green: 0.66, blue: 0.70, alpha: 1.0)
        case .ignored:        fillColor = NSColor.gray
        }

        // Draw outer white halo + solid colored circle (or warning triangle for conflict)
        if badge == .conflicted {
            let outer = NSBezierPath()
            outer.move(to: NSPoint(x: 32, y: 60))
            outer.line(to: NSPoint(x: 60, y: 6))
            outer.line(to: NSPoint(x: 4, y: 6))
            outer.close()
            outer.lineJoinStyle = .round
            NSColor.white.setFill()
            outer.fill()
            NSColor.white.setStroke()
            outer.lineWidth = 4
            outer.stroke()

            let inner = NSBezierPath()
            inner.move(to: NSPoint(x: 32, y: 55))
            inner.line(to: NSPoint(x: 56, y: 9))
            inner.line(to: NSPoint(x: 8, y: 9))
            inner.close()
            inner.lineJoinStyle = .round
            fillColor.setFill()
            inner.fill()
        } else {
            NSColor.white.setFill()
            NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 60, height: 60)).fill()
            fillColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: 6, y: 6, width: 52, height: 52)).fill()
        }

        // Draw crisp white TortoiseSVN glyph
        NSColor.white.setStroke()
        NSColor.white.setFill()
        let glyph = NSBezierPath()
        glyph.lineCapStyle = .round
        glyph.lineJoinStyle = .round
        glyph.lineWidth = 7.0

        switch badge {
        case .clean, .normal:
            glyph.move(to: NSPoint(x: 18, y: 31))
            glyph.line(to: NSPoint(x: 28, y: 21))
            glyph.line(to: NSPoint(x: 47, y: 42))
            glyph.stroke()
        case .modified:
            glyph.move(to: NSPoint(x: 32, y: 47))
            glyph.line(to: NSPoint(x: 32, y: 28))
            glyph.stroke()
            NSBezierPath(ovalIn: NSRect(x: 28, y: 14, width: 8, height: 8)).fill()
        case .conflicted:
            glyph.lineWidth = 6.0
            glyph.move(to: NSPoint(x: 32, y: 41))
            glyph.line(to: NSPoint(x: 32, y: 24))
            glyph.stroke()
            NSBezierPath(ovalIn: NSRect(x: 28.5, y: 13, width: 7, height: 7)).fill()
        case .added:
            glyph.move(to: NSPoint(x: 32, y: 18))
            glyph.line(to: NSPoint(x: 32, y: 46))
            glyph.move(to: NSPoint(x: 18, y: 32))
            glyph.line(to: NSPoint(x: 46, y: 32))
            glyph.stroke()
        case .deleted, .missing:
            glyph.move(to: NSPoint(x: 20, y: 20))
            glyph.line(to: NSPoint(x: 44, y: 44))
            glyph.move(to: NSPoint(x: 44, y: 20))
            glyph.line(to: NSPoint(x: 20, y: 44))
            glyph.stroke()
        case .unversioned:
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 38, weight: .heavy),
                .foregroundColor: NSColor.white
            ]
            let str = NSAttributedString(string: "?", attributes: attrs)
            let sz = str.size()
            str.draw(at: NSPoint(x: (64 - sz.width) / 2, y: (64 - sz.height) / 2 - 1))
        case .locked:
            let shackle = NSBezierPath()
            shackle.lineWidth = 5.0
            shackle.appendArc(withCenter: NSPoint(x: 32, y: 37), radius: 8, startAngle: 0, endAngle: 180)
            shackle.stroke()
            NSBezierPath(roundedRect: NSRect(x: 20, y: 17, width: 24, height: 19), xRadius: 3, yRadius: 3).fill()
        case .replaced:
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 34, weight: .heavy),
                .foregroundColor: NSColor.white
            ]
            let str = NSAttributedString(string: "R", attributes: attrs)
            let sz = str.size()
            str.draw(at: NSPoint(x: (64 - sz.width) / 2, y: (64 - sz.height) / 2 - 1))
        case .ignored:
            break
        }

        let img = NSImage(size: NSSize(width: 64, height: 64))
        img.addRepresentation(rep)
        img.isTemplate = false
        return img
    }

    @objc private func handleConfigUpdated() {
        reloadConfiguration()
    }

    @objc private func handleStatusUpdated() {
        reloadBadgeCache()
    }

    private func reloadConfiguration() {
        let scope = ConfigStore.shared.loadBadgeScope()
        let controller = FIFinderSyncController.default()
        let validWCs = scope.workingCopies
            .map { SVNPathHelper.normalize($0) }
            .filter { FileManager.default.fileExists(atPath: $0) }

        if !scope.monitorAllLocalFolders && !validWCs.isEmpty {
            // Plan A: claim only exact SVN working copies so MacSVN's more-specific paths
            // win badge precedence over broad "/" Finder extensions (e.g. 右键助手专业版).
            controller.directoryURLs = Set(validWCs.map { URL(fileURLWithPath: $0) })
            MacSVNLogger.shared.log("FinderSync directoryURLs (Plan A - \(validWCs.count) working copies): \(validWCs)", source: "FinderSync")
        } else {
            controller.directoryURLs = [URL(fileURLWithPath: "/")]
            MacSVNLogger.shared.log("FinderSync directoryURLs (All local folders: /)", source: "FinderSync")
        }
    }

    private func reloadBadgeCache() {
        cacheQueue.async { [weak self] in
            guard let self = self else { return }
            let cachePath = ConfigStore.sharedStatusCachePath
            if let attrs = try? FileManager.default.attributesOfItem(atPath: cachePath),
               let modDate = attrs[.modificationDate] as? Date {
                if let last = self.lastCacheModDate, modDate == last {
                    return
                }
                self.lastCacheModDate = modDate
            }

            let loaded = ConfigStore.shared.loadStatusCache()
            let previous = self.badgeCache
            self.badgeCache = loaded
            let urlsToRefresh = Array(self.requestedURLs)

            // Only push badge updates for URLs Finder actually requested from this XPC process
            // (prevents pushing 5,000+ IPC calls per notification in idle Open/Save panel instances).
            guard !urlsToRefresh.isEmpty else { return }

            let changedURLs = urlsToRefresh.filter { url in
                let path = SVNPathHelper.normalize(url.path)
                return previous[path] != loaded[path]
            }
            guard !changedURLs.isEmpty else { return }

            DispatchQueue.main.async {
                let controller = FIFinderSyncController.default()
                var hits = 0
                for url in changedURLs {
                    if self.applyBadge(for: url, controller: controller) { hits += 1 }
                }
                MacSVNLogger.shared.log("FinderSync reloadBadgeCache: entries=\(loaded.count), updated=\(changedURLs.count)/\(urlsToRefresh.count), hits=\(hits)", source: "FinderSync")
            }
        }
    }

    private func recordDiscoveredWorkingCopy(for path: String) {
        let norm = SVNPathHelper.normalize(path)
        guard let rawRoot = SVNPathHelper.findWorkingCopyRoot(for: norm) else { return }
        let root = SVNPathHelper.normalize(rawRoot)
        let isNew: Bool = cacheQueue.sync {
            if reportedRoots.contains(root) { return false }
            reportedRoots.insert(root)
            return true
        }
        guard isNew else { return }

        let line = root + "\n"
        let url = URL(fileURLWithPath: Self.observedRootsFilePath)
        if FileManager.default.fileExists(atPath: Self.observedRootsFilePath),
           let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url, options: .atomic)
        }
        DistributedNotificationCenter.default().post(
            name: MacSVNIPC.requestStatusRefreshNotification,
            object: nil,
            userInfo: nil
        )
    }

    @discardableResult
    private func applyBadge(for url: URL, controller: FIFinderSyncController) -> Bool {
        let path = SVNPathHelper.normalize(url.path)
        let rawBadge: String? = cacheQueue.sync {
            badgeCache[path]
        }
        if let raw = rawBadge, let badge = SVNFileBadge(rawValue: raw), badge != .ignored, badge != .normal {
            controller.setBadgeIdentifier(badge.badgeIdentifier, for: url)
            return true
        } else {
            controller.setBadgeIdentifier("", for: url)
            return false
        }
    }

    // MARK: - Badges

    override func requestBadgeIdentifier(for url: URL) {
        cacheQueue.sync {
            if requestedURLs.count > 4000 { requestedURLs.removeAll() }
            requestedURLs.insert(url)
        }
        recordDiscoveredWorkingCopy(for: url.standardizedFileURL.path)
        applyBadge(for: url, controller: FIFinderSyncController.default())
    }

    override func beginObservingDirectory(at url: URL) {
        recordDiscoveredWorkingCopy(for: url.standardizedFileURL.path)
        let shouldPost: Bool = cacheQueue.sync {
            let now = Date()
            if now.timeIntervalSince(lastRefreshPostTime) < 10.0 {
                return false
            }
            lastRefreshPostTime = now
            return true
        }
        if shouldPost {
            DistributedNotificationCenter.default().post(
                name: MacSVNIPC.requestStatusRefreshNotification,
                object: nil,
                userInfo: nil
            )
        }
    }

    // MARK: - Toolbar Button

    override var toolbarItemName: String {
        return "Mac快捷助手"
    }

    override var toolbarItemToolTip: String {
        return "Mac快捷助手：SVN 版本控制与右键效率工具"
    }

    override var toolbarItemImage: NSImage {
        if let img = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Mac快捷助手") {
            img.isTemplate = true
            return img
        }
        return NSImage()
    }

    // MARK: - Context Menu

    override func menu(for menuKind: FIMenuKind) -> NSMenu {
        let rootMenu = NSMenu(title: "Mac快捷助手")
        let targetURL = FIFinderSyncController.default().targetedURL()
        let selectedURLs = FIFinderSyncController.default().selectedItemURLs() ?? []

        let activePaths: [String]
        if !selectedURLs.isEmpty && menuKind != .contextualMenuForContainer {
            activePaths = selectedURLs.map { $0.path }
        } else if let target = targetURL {
            activePaths = [target.path]
        } else {
            activePaths = [ConfigStore.realUserHomeDirectory + "/Desktop"]
        }

        let checkPath = activePaths.first ?? targetURL?.path ?? ""
        let payloadDir = targetURL?.path ?? checkPath
        let isWorkingCopy = SVNPathHelper.isInsideWorkingCopy(checkPath)

        lastMenuKind = menuKind
        lastMenuPaths = activePaths
        lastMenuTargetDir = payloadDir

        MacSVNLogger.shared.log("menu(for: \(menuKind.rawValue)) target=\(targetURL?.path ?? "nil") selected=\(selectedURLs.map { $0.path }) isWC=\(isWorkingCopy)", source: "FinderSync")

        let targetMenu: NSMenu
        if menuKind == .toolbarItemMenu {
            targetMenu = rootMenu
        } else {
            // Top-level promotion: TortoiseSVN Update/Commit (when inside WC) + everyday Right-Click Utilities
            if isWorkingCopy {
                rootMenu.addItem(makeMenuItem(.update, symbol: "arrow.down.circle"))
                rootMenu.addItem(makeMenuItem(.commit, symbol: "arrow.up.circle"))
            }

            // Open Terminal directly from Finder top-level menu
            rootMenu.addItem(makeMenuItem(.openTerminal, symbol: "terminal"))

            // New File submenu directly in Finder top-level menu
            let newFileSubmenu = makeNewFileSubmenu()
            let newFileParent = NSMenuItem(title: "新建文件", action: nil, keyEquivalent: "")
            if let img = NSImage(systemSymbolName: "doc.badge.plus", accessibilityDescription: nil) {
                img.isTemplate = true
                newFileParent.image = img
            }
            newFileParent.submenu = newFileSubmenu
            rootMenu.addItem(newFileParent)

            // Top-level submenu 1: MacSVN
            let macSVNSubmenu = NSMenu(title: "MacSVN")
            let parentItem = NSMenuItem(title: "MacSVN", action: nil, keyEquivalent: "")
            if let img = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: nil) {
                img.isTemplate = true
                parentItem.image = img
            }
            parentItem.submenu = macSVNSubmenu
            rootMenu.addItem(parentItem)

            // Top-level submenu 2: 右键助手
            let toolsSubmenu = makeUtilityToolsSubmenu(includeTopLevelShortcuts: false)
            let toolsParent = NSMenuItem(title: "右键助手", action: nil, keyEquivalent: "")
            if let img = NSImage(systemSymbolName: "wrench.and.screwdriver", accessibilityDescription: nil) {
                img.isTemplate = true
                toolsParent.image = img
            }
            toolsParent.submenu = toolsSubmenu
            rootMenu.addItem(toolsParent)

            targetMenu = macSVNSubmenu
        }

        if isWorkingCopy {
            if menuKind == .toolbarItemMenu {
                targetMenu.addItem(makeMenuItem(.update, symbol: "arrow.down.circle"))
                targetMenu.addItem(makeMenuItem(.commit, symbol: "arrow.up.circle"))
            }
            targetMenu.addItem(makeMenuItem(.status, symbol: "checklist"))
            targetMenu.addItem(makeMenuItem(.diff, symbol: "doc.text.magnifyingglass"))
            targetMenu.addItem(makeMenuItem(.log, symbol: "clock.arrow.circlepath"))
            targetMenu.addItem(makeMenuItem(.blame, symbol: "person.text.rectangle"))
            targetMenu.addItem(makeMenuItem(.repoBrowser, symbol: "folder.badge.gearshape"))

            targetMenu.addItem(NSMenuItem.separator())

            targetMenu.addItem(makeMenuItem(.add, symbol: "plus.circle"))
            targetMenu.addItem(makeMenuItem(.delete, symbol: "trash"))
            targetMenu.addItem(makeMenuItem(.revert, symbol: "arrow.uturn.backward.circle"))
            targetMenu.addItem(makeMenuItem(.resolve, symbol: "checkmark.shield"))
            targetMenu.addItem(makeMenuItem(.ignore, symbol: "eye.slash"))

            targetMenu.addItem(NSMenuItem.separator())

            targetMenu.addItem(makeMenuItem(.branchTag, symbol: "arrow.triangle.branch"))
            targetMenu.addItem(makeMenuItem(.switchBranch, symbol: "arrow.left.arrow.right.circle"))
            targetMenu.addItem(makeMenuItem(.merge, symbol: "arrow.triangle.merge"))
            targetMenu.addItem(makeMenuItem(.relocate, symbol: "link.badge.plus"))

            targetMenu.addItem(NSMenuItem.separator())

            targetMenu.addItem(makeMenuItem(.lock, symbol: "lock"))
            targetMenu.addItem(makeMenuItem(.unlock, symbol: "lock.open"))
            targetMenu.addItem(makeMenuItem(.cleanup, symbol: "sparkles"))
            targetMenu.addItem(makeMenuItem(.export, symbol: "square.and.arrow.up"))
            targetMenu.addItem(makeMenuItem(.info, symbol: "info.circle"))

            targetMenu.addItem(NSMenuItem.separator())
        } else {
            targetMenu.addItem(makeMenuItem(.repoBrowser, symbol: "folder.badge.gearshape"))
        }

        targetMenu.addItem(makeMenuItem(.checkout, symbol: "arrow.down.doc"))

        if menuKind == .toolbarItemMenu {
            targetMenu.addItem(NSMenuItem.separator())
            let toolsSubmenu = makeUtilityToolsSubmenu(includeTopLevelShortcuts: true)
            let toolsParent = NSMenuItem(title: "右键助手", action: nil, keyEquivalent: "")
            if let img = NSImage(systemSymbolName: "wrench.and.screwdriver", accessibilityDescription: nil) {
                img.isTemplate = true
                toolsParent.image = img
            }
            toolsParent.submenu = toolsSubmenu
            targetMenu.addItem(toolsParent)
        }

        targetMenu.addItem(NSMenuItem.separator())

        let refreshItem = NSMenuItem(title: "刷新状态角标", action: #selector(handleRefreshBadges), keyEquivalent: "")
        refreshItem.target = self
        if let img = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil) {
            img.isTemplate = true
            refreshItem.image = img
        }
        targetMenu.addItem(refreshItem)

        targetMenu.addItem(makeMenuItem(.sslDiagnostics, symbol: "stethoscope"))
        targetMenu.addItem(makeMenuItem(.accounts, symbol: "person.badge.key"))
        targetMenu.addItem(makeMenuItem(.preferences, symbol: "gearshape"))

        return rootMenu
    }

    private func makeNewFileSubmenu() -> NSMenu {
        let menu = NSMenu(title: "新建文件")
        menu.addItem(makeMenuItem(.newFileTxt, symbol: "doc.plaintext"))
        menu.addItem(makeMenuItem(.newFileMd, symbol: "doc.richtext"))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(makeMenuItem(.newFileDocx, symbol: "doc.text"))
        menu.addItem(makeMenuItem(.newFileXlsx, symbol: "tablecells"))
        menu.addItem(makeMenuItem(.newFilePptx, symbol: "play.rectangle"))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(makeMenuItem(.newFileJson, symbol: "curlybraces.square"))
        menu.addItem(makeMenuItem(.newFileCsv, symbol: "tablecells.badge.ellipsis"))
        menu.addItem(makeMenuItem(.newFilePy, symbol: "chevron.left.forwardslash.chevron.right"))
        menu.addItem(makeMenuItem(.newFileSh, symbol: "terminal"))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(makeMenuItem(.newFileCustom, symbol: "square.and.pencil"))
        return menu
    }

    private func makeUtilityToolsSubmenu(includeTopLevelShortcuts: Bool) -> NSMenu {
        let menu = NSMenu(title: "右键助手")
        if includeTopLevelShortcuts {
            menu.addItem(makeMenuItem(.openTerminal, symbol: "terminal"))
            let newFileParent = NSMenuItem(title: "新建文件", action: nil, keyEquivalent: "")
            if let img = NSImage(systemSymbolName: "doc.badge.plus", accessibilityDescription: nil) {
                img.isTemplate = true
                newFileParent.image = img
            }
            newFileParent.submenu = makeNewFileSubmenu()
            menu.addItem(newFileParent)
            menu.addItem(NSMenuItem.separator())
        }
        menu.addItem(makeMenuItem(.copyPath, symbol: "doc.on.clipboard"))
        menu.addItem(makeMenuItem(.copyFileName, symbol: "textformat"))
        menu.addItem(makeMenuItem(.copyFileList, symbol: "list.number"))
        menu.addItem(NSMenuItem.separator())

        let favParent = NSMenuItem(title: "常用目录", action: nil, keyEquivalent: "")
        if let img = NSImage(systemSymbolName: "star.square.on.square", accessibilityDescription: nil) {
            img.isTemplate = true
            favParent.image = img
        }
        favParent.submenu = makeFavoritesSubmenu()
        menu.addItem(favParent)
        menu.addItem(NSMenuItem.separator())

        menu.addItem(makeMenuItem(.openInEditor, symbol: "curlybraces"))
        if FileManager.default.fileExists(atPath: "/Applications/Tabby.app") ||
           FileManager.default.fileExists(atPath: ConfigStore.realUserHomeDirectory + "/Applications/Tabby.app") {
            menu.addItem(makeMenuItem(.openInTabby, symbol: "terminal.fill"))
        }
        let archiveItem = makeMenuItem(.openWithKeka, symbol: "archivebox")
        if !FileManager.default.fileExists(atPath: "/Applications/Keka.app") {
            archiveItem.title = "压缩 / 解压"
        }
        menu.addItem(archiveItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(makeMenuItem(.toggleHiddenFiles, symbol: "eye"))
        menu.addItem(makeMenuItem(.fileChecksum, symbol: "number.square"))
        menu.addItem(makeMenuItem(.cleanDSStore, symbol: "paintbrush"))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(makeMenuItem(.permanentDelete, symbol: "trash.slash"))
        return menu
    }

    private func makeFavoritesSubmenu() -> NSMenu {
        let menu = NSMenu(title: "常用目录")
        let favorites = ConfigStore.shared.loadBadgeScope().favoriteFolders
        if favorites.isEmpty {
            let emptyItem = makeMenuItem(.preferences, symbol: "plus.circle")
            emptyItem.title = "暂无常用目录（前往偏好设置添加）…"
            menu.addItem(emptyItem)
            return menu
        }

        for (idx, path) in favorites.prefix(50).enumerated() {
            let name = URL(fileURLWithPath: path).lastPathComponent
            let title = name.isEmpty ? path : name
            let item = NSMenuItem(title: "打开：\(title)", action: #selector(handleMenuAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Self.openFavoriteTagBase + idx
            if let img = NSImage(systemSymbolName: "folder", accessibilityDescription: nil) {
                img.isTemplate = true
                item.image = img
            }
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())

        let copySub = NSMenu(title: "复制到")
        let moveSub = NSMenu(title: "移动到")
        for (idx, path) in favorites.prefix(50).enumerated() {
            let name = URL(fileURLWithPath: path).lastPathComponent
            let title = name.isEmpty ? path : name
            let copyItem = NSMenuItem(title: title, action: #selector(handleMenuAction(_:)), keyEquivalent: "")
            copyItem.target = self
            copyItem.tag = Self.copyFavoriteTagBase + idx
            if let img = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil) {
                img.isTemplate = true
                copyItem.image = img
            }
            copySub.addItem(copyItem)

            let moveItem = NSMenuItem(title: title, action: #selector(handleMenuAction(_:)), keyEquivalent: "")
            moveItem.target = self
            moveItem.tag = Self.moveFavoriteTagBase + idx
            if let img = NSImage(systemSymbolName: "folder.badge.arrow.right", accessibilityDescription: nil) {
                img.isTemplate = true
                moveItem.image = img
            }
            moveSub.addItem(moveItem)
        }

        let copyParent = NSMenuItem(title: "复制到", action: nil, keyEquivalent: "")
        if let img = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil) {
            img.isTemplate = true
            copyParent.image = img
        }
        copyParent.submenu = copySub
        menu.addItem(copyParent)

        let moveParent = NSMenuItem(title: "移动到", action: nil, keyEquivalent: "")
        if let img = NSImage(systemSymbolName: "arrow.right.doc.on.clipboard", accessibilityDescription: nil) {
            img.isTemplate = true
            moveParent.image = img
        }
        moveParent.submenu = moveSub
        menu.addItem(moveParent)

        menu.addItem(NSMenuItem.separator())
        let manageItem = makeMenuItem(.preferences, symbol: "gearshape")
        manageItem.title = "管理常用目录…"
        menu.addItem(manageItem)
        return menu
    }

    private func makeMenuItem(_ action: SVNAction, symbol: String) -> NSMenuItem {
        // Note: FinderSync serializes menu items across XPC and drops representedObject,
        // so we identify actions via `tag` and read paths from FIFinderSyncController when invoked.
        let item = NSMenuItem(title: action.displayName, action: #selector(handleMenuAction(_:)), keyEquivalent: "")
        item.target = self
        if let idx = SVNAction.allCases.firstIndex(of: action) {
            item.tag = Self.actionTagBase + idx
        }
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            img.isTemplate = true
            item.image = img
        }
        return item
    }

    private func resolveHostAppURL() -> URL? {
        // .../MacSVN.app/Contents/PlugIns/MacSVNFinderSync.appex -> .../MacSVN.app
        let url = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        if url.pathExtension == "app" {
            return url
        }
        return nil
    }

    @objc private func handleMenuAction(_ sender: NSMenuItem) {
        let tag = sender.tag
        MacSVNLogger.shared.log("handleMenuAction fired: title=\(sender.title), tag=\(tag)", source: "FinderSync")

        let controller = FIFinderSyncController.default()
        let liveTarget = controller.targetedURL()
        let liveSelected = controller.selectedItemURLs() ?? []

        let selectedPaths: [String]
        if !liveSelected.isEmpty && lastMenuKind != .contextualMenuForContainer {
            selectedPaths = liveSelected.map { $0.path }
        } else if let target = liveTarget {
            selectedPaths = [target.path]
        } else if !lastMenuPaths.isEmpty {
            selectedPaths = lastMenuPaths
        } else {
            selectedPaths = [ConfigStore.realUserHomeDirectory + "/Desktop"]
        }

        let action: SVNAction
        let paths: [String]
        let dir: String?

        if tag >= Self.moveFavoriteTagBase && tag < Self.moveFavoriteTagBase + 1000 {
            let favIdx = tag - Self.moveFavoriteTagBase
            let favorites = ConfigStore.shared.loadBadgeScope().favoriteFolders
            guard favIdx >= 0 && favIdx < favorites.count else { return }
            action = .moveToFavoriteFolder
            paths = selectedPaths
            dir = favorites[favIdx]
        } else if tag >= Self.copyFavoriteTagBase && tag < Self.moveFavoriteTagBase {
            let favIdx = tag - Self.copyFavoriteTagBase
            let favorites = ConfigStore.shared.loadBadgeScope().favoriteFolders
            guard favIdx >= 0 && favIdx < favorites.count else { return }
            action = .copyToFavoriteFolder
            paths = selectedPaths
            dir = favorites[favIdx]
        } else if tag >= Self.openFavoriteTagBase && tag < Self.copyFavoriteTagBase {
            let favIdx = tag - Self.openFavoriteTagBase
            let favorites = ConfigStore.shared.loadBadgeScope().favoriteFolders
            guard favIdx >= 0 && favIdx < favorites.count else { return }
            action = .openFavoriteFolder
            paths = [favorites[favIdx]]
            dir = favorites[favIdx]
        } else {
            let idx = tag - Self.actionTagBase
            guard idx >= 0 && idx < SVNAction.allCases.count else {
                MacSVNLogger.shared.log("invalid menu item tag \(tag)", source: "FinderSync", level: .error)
                return
            }
            action = SVNAction.allCases[idx]
            paths = selectedPaths
            dir = liveTarget?.path ?? (lastMenuTargetDir.isEmpty ? paths.first : lastMenuTargetDir)
        }

        guard let url = MacSVNIPC.makeActionURL(action: action, paths: paths, targetDir: dir) else {
            MacSVNLogger.shared.log("failed to build action URL for \(action.rawValue)", source: "FinderSync", level: .error)
            return
        }

        let hostAppURL = resolveHostAppURL()
        MacSVNLogger.shared.log(
            "triggering action=\(action.rawValue), paths=\(paths), dir=\(dir ?? "nil"), hostApp=\(hostAppURL?.path ?? "nil"), url=\(url.absoluteString)",
            source: "FinderSync"
        )

        if let hostAppURL = hostAppURL {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open([url], withApplicationAt: hostAppURL, configuration: config) { app, error in
                if let error = error {
                    MacSVNLogger.shared.log("open([url], withApplicationAt:) failed: \(error.localizedDescription), falling back to open(url)", source: "FinderSync", level: .warn)
                    DispatchQueue.main.async {
                        let ok = NSWorkspace.shared.open(url)
                        MacSVNLogger.shared.log("fallback NSWorkspace.shared.open(url) returned \(ok)", source: "FinderSync")
                    }
                } else {
                    MacSVNLogger.shared.log("open([url], withApplicationAt:) succeeded: app=\(app?.bundleIdentifier ?? "unknown") pid=\(app?.processIdentifier ?? -1)", source: "FinderSync")
                }
            }
        } else {
            let ok = NSWorkspace.shared.open(url)
            MacSVNLogger.shared.log("NSWorkspace.shared.open(url) returned \(ok)", source: "FinderSync")
        }
    }

    @objc private func handleRefreshBadges() {
        DistributedNotificationCenter.default().post(
            name: MacSVNIPC.requestStatusRefreshNotification,
            object: nil,
            userInfo: nil
        )
    }
}
