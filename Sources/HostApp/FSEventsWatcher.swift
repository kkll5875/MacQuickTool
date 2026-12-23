import Foundation
import CoreServices

/// Watches all registered SVN working copies using macOS FSEvents so Finder icon badges
/// refresh within ~300ms whenever a file is saved, added, renamed, or committed.
final class FSEventsWatcher {
    static let shared = FSEventsWatcher()

    private let queue = DispatchQueue(label: "com.macsvn.fsevents")
    private var streamRef: FSEventStreamRef?
    private var watchedPaths: [String] = []
    private var pendingRefreshWorkItem: DispatchWorkItem?

    private init() {}

    func updateWatchedPaths(_ paths: [String]) {
        let existing = paths
            .map { SVNPathHelper.normalize($0) }
            .filter { FileManager.default.fileExists(atPath: $0) }
            .sorted()

        queue.async {
            if existing == self.watchedPaths { return }
            self.stopStreamLocked()
            self.watchedPaths = existing
            guard !existing.isEmpty else { return }
            self.startStreamLocked(paths: existing)
        }
    }

    func stop() {
        queue.async {
            self.stopStreamLocked()
            self.watchedPaths = []
        }
    }

    private func startStreamLocked(paths: [String]) {
        let cfPaths = paths as CFArray
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagNoDefer
            | kFSEventStreamCreateFlagIgnoreSelf
        )

        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
            guard let info = info else { return }
            let watcher = Unmanaged<FSEventsWatcher>.fromOpaque(info).takeUnretainedValue()
            let cfArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
            var relevant = false
            for i in 0..<numEvents {
                if let rawPtr = CFArrayGetValueAtIndex(cfArray, i) {
                    let path = Unmanaged<CFString>.fromOpaque(rawPtr).takeUnretainedValue() as String
                    if path.contains("/.svn/tmp") || path.contains("/.svn/pristine") || path.hasSuffix(".DS_Store") {
                        continue
                    }
                    relevant = true
                    break
                }
            }
            if relevant {
                watcher.scheduleDebouncedRefresh()
            }
        }

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            cfPaths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.25,
            flags
        ) else {
            MacSVNLogger.shared.log("Failed to create FSEventStream for \(paths.count) roots", source: "FSEvents", level: .warn)
            return
        }

        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        streamRef = stream
        MacSVNLogger.shared.log("FSEvents started watching \(paths.count) working copies", source: "FSEvents")
    }

    private func stopStreamLocked() {
        guard let stream = streamRef else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        streamRef = nil
    }

    private func scheduleDebouncedRefresh() {
        pendingRefreshWorkItem?.cancel()
        let item = DispatchWorkItem {
            SVNService.shared.refreshBadgeCache()
        }
        pendingRefreshWorkItem = item
        queue.asyncAfter(deadline: .now() + 0.35, execute: item)
    }
}
