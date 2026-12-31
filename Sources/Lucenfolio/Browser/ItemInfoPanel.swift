import AppKit
import ImageIO
import Observation
import SwiftUI

/// 「情報を見る」（⌘I）のパネルを管理する。同じ項目なら既存のウインドウを前面に出す
@MainActor
final class ItemInfoPanel {
    static let shared = ItemInfoPanel()

    private var entries: [String: Entry] = [:]
    private var nextCascadePoint = NSPoint.zero

    @MainActor
    private final class Entry: NSObject, NSWindowDelegate {
        let key: String
        let window: NSWindow
        let model: ItemInfoModel
        let onClose: (String) -> Void

        init(key: String, window: NSWindow, model: ItemInfoModel, onClose: @escaping (String) -> Void) {
            self.key = key
            self.window = window
            self.model = model
            self.onClose = onClose
            super.init()
            window.delegate = self
        }

        func windowWillClose(_ notification: Notification) {
            model.cancelSizeCalculation()
            onClose(key)
        }
    }

    func show(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let key = urls.count == 1 ? urls[0].standardizedFileURL.path : "multi:\(UUID().uuidString)"
        if let existing = entries[key] {
            existing.model.refresh()
            existing.window.makeKeyAndOrderFront(nil)
            return
        }

        let model = ItemInfoModel(urls: urls)
        let rootView = ItemInfoView(model: model)
        let hosting = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hosting)
        window.title = urls.count == 1
            ? localized("info.title", model.title)
            : localized("info.multiTitle", urls.count)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 340, height: urls.count == 1 ? 470 : 280))
        window.minSize = NSSize(width: 320, height: 240)
        window.maxSize = NSSize(width: 480, height: 700)

        if nextCascadePoint == .zero {
            window.center()
            nextCascadePoint = window.cascadeTopLeft(from: .zero)
        } else {
            nextCascadePoint = window.cascadeTopLeft(from: nextCascadePoint)
        }

        let entry = Entry(key: key, window: window, model: model) { [weak self] closedKey in
            self?.entries.removeValue(forKey: closedKey)
            if self?.entries.isEmpty == true {
                self?.nextCascadePoint = .zero
            }
        }
        entries[key] = entry
        window.makeKeyAndOrderFront(nil)
    }
}

@MainActor
@Observable
final class ItemInfoModel {
    let urls: [URL]
    var isSingle: Bool { urls.count == 1 }

    private(set) var title = ""
    private(set) var subtitle = ""
    private(set) var icon = NSImage()
    private(set) var kind = ""
    private(set) var location = ""
    private(set) var fullPath: String?
    private(set) var createdText = ""
    private(set) var modifiedText = ""
    private(set) var symlinkTarget: String?
    private(set) var dimensionsText: String?
    private(set) var defaultApp: (name: String, icon: NSImage)?
    private(set) var ownerText: String?
    private(set) var permissionsText: String?
    private(set) var accessText: String?
    private(set) var canToggleLock = false
    var isLocked = false

    private(set) var sizeSummary = "--"
    private(set) var sizeDetail = localized("info.calculating")
    private(set) var isCalculatingSize = false
    private(set) var lockError: String?

    private var sizeTask: Task<Void, Never>?

    init(urls: [URL]) {
        self.urls = urls
        refresh()
    }

    func refresh() {
        cancelSizeCalculation()
        lockError = nil
        if urls.count == 1 {
            loadSingle(urls[0])
        } else {
            loadMultiple(urls)
        }
    }

    func cancelSizeCalculation() {
        sizeTask?.cancel()
        sizeTask = nil
    }

    func setLocked(_ locked: Bool) {
        guard urls.count == 1 else { return }
        let path = urls[0].path
        do {
            try FileManager.default.setAttributes([.immutable: locked], ofItemAtPath: path)
            isLocked = locked
            lockError = nil
        } catch {
            lockError = error.localizedDescription
            isLocked = !locked
        }
    }

    private func loadSingle(_ url: URL) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [
            .localizedNameKey, .localizedTypeDescriptionKey,
            .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
            .fileSizeKey, .totalFileSizeKey, .fileAllocatedSizeKey, .totalFileAllocatedSizeKey,
            .creationDateKey, .contentModificationDateKey,
            .isUserImmutableKey, .isReadableKey, .isWritableKey,
        ]
        let v = try? url.resourceValues(forKeys: keys)
        title = v?.localizedName ?? fm.displayName(atPath: url.path)
        icon = NSWorkspace.shared.icon(forFile: url.path)
        kind = v?.localizedTypeDescription ?? localized("info.document")

        let parent = url.deletingLastPathComponent()
        location = parent.path == url.path ? "/" : parent.path
        fullPath = url.path

        createdText = Self.formatDate(v?.creationDate)
        modifiedText = Self.formatDate(v?.contentModificationDate)
        subtitle = v?.contentModificationDate.map { localized("info.subtitle", Self.formatDate($0)) } ?? ""

        if v?.isSymbolicLink == true {
            symlinkTarget = try? fm.destinationOfSymbolicLink(atPath: url.path)
        } else {
            symlinkTarget = nil
        }

        isLocked = v?.isUserImmutable ?? false
        canToggleLock = (v?.isSymbolicLink != true) && fm.fileExists(atPath: url.path)

        let isDirectory = v?.isDirectory ?? false
        let isPackage = v?.isPackage ?? false
        let isSymlink = v?.isSymbolicLink ?? false

        if !isDirectory || isSymlink {
            dimensionsText = Self.imageDimensions(of: url)
        } else {
            dimensionsText = nil
        }

        if (!isDirectory || isPackage), !isSymlink,
           let appURL = NSWorkspace.shared.urlForApplication(toOpen: url) {
            let appName = fm.displayName(atPath: appURL.path)
            let appIcon = NSWorkspace.shared.icon(forFile: appURL.path)
            defaultApp = (appName, appIcon)
        } else {
            defaultApp = nil
        }

        if let attrs = try? fm.attributesOfItem(atPath: url.path) {
            let owner = attrs[.ownerAccountName] as? String
            let group = attrs[.groupOwnerAccountName] as? String
            if let owner, let group {
                ownerText = "\(owner) (\(group))"
            } else {
                ownerText = owner ?? group
            }
            if let posix = attrs[.posixPermissions] as? Int {
                permissionsText = "\(Self.formatPosix(posix)) (\(String(posix, radix: 8)))"
            } else {
                permissionsText = nil
            }
        } else {
            ownerText = nil
            permissionsText = nil
        }

        let readable = v?.isReadable ?? fm.isReadableFile(atPath: url.path)
        let writable = v?.isWritable ?? fm.isWritableFile(atPath: url.path)
        accessText = switch (readable, writable) {
        case (true, true): localized("info.readWrite")
        case (true, false): localized("info.read")
        case (false, true): localized("info.write")
        case (false, false): localized("info.inaccessible")
        }

        if isDirectory && !isSymlink {
            startSizeCalculation(for: [url])
        } else {
            isCalculatingSize = false
            let logical = Int64(v?.totalFileSize ?? v?.fileSize ?? 0)
            let allocated = v?.totalFileAllocatedSize ?? v?.fileAllocatedSize
            sizeSummary = Self.formatByteCount(logical)
            sizeDetail = Self.formatDetailedSize(logical: logical, allocated: allocated.map(Int64.init), itemCount: nil)
        }
    }

    private func loadMultiple(_ urls: [URL]) {
        title = localized("info.count", urls.count)
        icon = NSWorkspace.shared.icon(forFile: urls[0].path)
        fullPath = nil
        symlinkTarget = nil
        dimensionsText = nil
        defaultApp = nil
        ownerText = nil
        permissionsText = nil
        accessText = nil
        canToggleLock = false
        isLocked = false

        var kinds = Set<String>()
        var parents = Set<String>()
        var createdDates: [Date] = []
        var modifiedDates: [Date] = []

        for url in urls {
            let v = try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey, .creationDateKey, .contentModificationDateKey])
            if let k = v?.localizedTypeDescription { kinds.insert(k) }
            parents.insert(url.deletingLastPathComponent().path)
            if let c = v?.creationDate { createdDates.append(c) }
            if let m = v?.contentModificationDate { modifiedDates.append(m) }
        }

        kind = kinds.count == 1 ? (kinds.first ?? "") : localized("info.kinds")
        location = parents.count == 1 ? (parents.first ?? "") : localized("info.locations")
        createdText = Self.formatDateRange(createdDates)
        modifiedText = Self.formatDateRange(modifiedDates)
        subtitle = localized("info.selected", urls.count)

        startSizeCalculation(for: urls)
    }

    private func startSizeCalculation(for targetURLs: [URL]) {
        isCalculatingSize = true
        sizeSummary = localized("info.calculating")
        sizeDetail = localized("info.calculating")

        sizeTask = Task { [weak self] in
            let stream = AsyncStream<(logical: Int64, allocated: Int64, items: Int, done: Bool)> { continuation in
                let worker = Task.detached(priority: .utility) {
                    let fm = FileManager.default
                    let keys: [URLResourceKey] = [
                        .isDirectoryKey, .isSymbolicLinkKey,
                        .fileSizeKey, .totalFileSizeKey, .fileAllocatedSizeKey, .totalFileAllocatedSizeKey,
                    ]
                    var logical: Int64 = 0
                    var allocated: Int64 = 0
                    var count = 0
                    var lastReport = ContinuousClock.now

                    func report(done: Bool) {
                        continuation.yield((logical, allocated, count, done))
                    }

                    for url in targetURLs {
                        if Task.isCancelled { break }
                        let v = try? url.resourceValues(forKeys: Set(keys))
                        let isDir = v?.isDirectory == true
                        let isSymlink = v?.isSymbolicLink == true
                        if !isDir || isSymlink {
                            logical += Int64(v?.totalFileSize ?? v?.fileSize ?? 0)
                            allocated += Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
                            count += 1
                            continue
                        }
                        if let enumerator = fm.enumerator(
                            at: url,
                            includingPropertiesForKeys: keys,
                            options: [],
                            errorHandler: { _, _ in true }
                        ) {
                            while let child = enumerator.nextObject() as? URL {
                                if Task.isCancelled { break }
                                count += 1
                                let cv = try? child.resourceValues(forKeys: Set(keys))
                                if cv?.isDirectory != true || cv?.isSymbolicLink == true {
                                    logical += Int64(cv?.totalFileSize ?? cv?.fileSize ?? 0)
                                    allocated += Int64(cv?.totalFileAllocatedSize ?? cv?.fileAllocatedSize ?? 0)
                                }
                                let now = ContinuousClock.now
                                if now - lastReport >= .milliseconds(200) {
                                    lastReport = now
                                    report(done: false)
                                }
                            }
                        }
                    }
                    if !Task.isCancelled {
                        report(done: true)
                    }
                    continuation.finish()
                }
                continuation.onTermination = { _ in worker.cancel() }
            }

            for await update in stream {
                guard let self, !Task.isCancelled else { break }
                self.sizeSummary = Self.formatByteCount(update.logical)
                self.sizeDetail = Self.formatDetailedSize(
                    logical: update.logical,
                    allocated: update.allocated > 0 ? update.allocated : nil,
                    itemCount: update.items
                )
                if update.done {
                    self.isCalculatingSize = false
                }
            }
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .medium
        f.locale = AppLanguage.current.locale
        return f
    }()

    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = AppLanguage.current.locale
        f.numberStyle = .decimal
        return f
    }()

    private static func formatDate(_ date: Date?) -> String {
        guard let date else { return "--" }
        return dateFormatter.string(from: date)
    }

    private static func formatDateRange(_ dates: [Date]) -> String {
        guard let earliest = dates.min(), let latest = dates.max() else { return "--" }
        let start = dateFormatter.string(from: earliest)
        let end = dateFormatter.string(from: latest)
        return start == end ? start : localized("info.range", start, end)
    }

    private static func formatByteCount(_ bytes: Int64) -> String {
        localizedByteCount(bytes)
    }

    private static func formatDetailedSize(logical: Int64, allocated: Int64?, itemCount: Int?) -> String {
        let main = formatByteCount(logical)
        let raw = numberFormatter.string(from: NSNumber(value: logical)) ?? "\(logical)"
        var parts = [logical == 1 ? localized("info.byte") : localized("info.bytes", raw)]
        if let allocated, allocated > 0 {
            parts.append(localized("info.onDisk", formatByteCount(allocated)))
        }
        if let itemCount {
            let countText = numberFormatter.string(from: NSNumber(value: itemCount)) ?? "\(itemCount)"
            parts.append(itemCount == 1 ? localized("info.item") : localized("info.items", countText))
        }
        return localized("info.sizeDetail", main, parts.joined(separator: localized("info.separator")))
    }

    private static func formatPosix(_ mode: Int) -> String {
        let chars: [Character] = ["r", "w", "x"]
        var result = ""
        for shift in [6, 3, 0] {
            let bits = (mode >> shift) & 0o7
            for i in 0..<3 {
                result.append((bits & (1 << (2 - i))) != 0 ? chars[i] : "-")
            }
        }
        return result
    }

    private static func imageDimensions(of url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return "\(width) × \(height)"
    }
}

private struct ItemInfoView: View {
    let model: ItemInfoModel
    @ViewState private var copiedPath = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                Divider()
                section(localized("info.general")) {
                    row(localized("column.kind"), model.kind)
                    row(localized("column.size"), model.sizeDetail)
                    locationRow
                    if let target = model.symlinkTarget {
                        row(localized("info.original"), target, selectable: true)
                    }
                    row(localized("info.created"), model.createdText)
                    row(localized("info.modified"), model.modifiedText)
                    if model.canToggleLock {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(localized("info.lock"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 72, alignment: .trailing)
                            Toggle(localized("info.lockFile"), isOn: Binding(
                                get: { model.isLocked },
                                set: { model.setLocked($0) }
                            ))
                            .labelsHidden()
                            Text(localized("info.locked")).font(.caption).foregroundStyle(model.isLocked ? .primary : .secondary)
                        }
                        if let lockError = model.lockError {
                            Text(lockError).font(.caption2).foregroundStyle(.red).padding(.leading, 80)
                        }
                    }
                }

                if let dimensions = model.dimensionsText {
                    Divider()
                    section(localized("info.more")) {
                        row(localized("info.dimensions"), dimensions)
                    }
                }

                if let app = model.defaultApp {
                    Divider()
                    section(localized("info.openWith")) {
                        HStack(spacing: 6) {
                            Image(nsImage: app.icon).resizable().frame(width: 16, height: 16)
                            Text(app.name).font(.callout)
                        }
                        .padding(.leading, 80)
                    }
                }

                if model.ownerText != nil || model.permissionsText != nil || model.accessText != nil {
                    Divider()
                    section(localized("info.sharing")) {
                        if let access = model.accessText { row(localized("info.privilege"), access) }
                        if let owner = model.ownerText { row(localized("info.owner"), owner) }
                        if let perms = model.permissionsText { row(localized("info.mode"), perms) }
                    }
                }
            }
            .padding(16)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: model.icon)
                .resizable()
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title)
                    .font(.headline)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.subtitle.isEmpty {
                    Text(model.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                if model.isCalculatingSize {
                    ProgressView().controlSize(.mini)
                }
                Text(model.sizeSummary)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
            }
        }
    }

    private var locationRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(localized("info.location"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
            Text(model.location)
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let path = model.fullPath {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                    copiedPath = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedPath = false }
                } label: {
                    Image(systemName: copiedPath ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help(localized("info.copyPath"))
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func row(_ label: String, _ value: String, selectable: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
            if selectable {
                Text(value)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(value)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
