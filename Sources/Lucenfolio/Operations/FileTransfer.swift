import AppKit
import Foundation
import Observation
import os

/// ファイル操作のキャンセル要求をスレッドセーフに伝える
final class TransferCancellation: @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (cancelled: false, handlers: [@Sendable () -> Void]()))

    var isCancelled: Bool {
        state.withLock { $0.cancelled }
    }

    func cancel() {
        let handlers: [@Sendable () -> Void] = state.withLock { s in
            guard !s.cancelled else { return [] }
            s.cancelled = true
            let h = s.handlers
            s.handlers.removeAll()
            return h
        }
        for handler in handlers { handler() }
    }

    func addCancelHandler(_ handler: @escaping @Sendable () -> Void) {
        let alreadyCancelled: Bool = state.withLock { s in
            if s.cancelled { return true }
            s.handlers.append(handler)
            return false
        }
        if alreadyCancelled { handler() }
    }
}

/// 進行中のファイル操作 1 件の状態（UI が購読する）
@MainActor
@Observable
final class TransferJob: Identifiable {
    enum Kind {
        case copy
        case move
        case duplicate
        case compress
    }

    enum Phase {
        case preparing
        case running
    }

    let id = UUID()
    let kind: Kind
    let title: String
    private(set) var phase: Phase = .preparing
    private(set) var totalBytes: Int64 = 0
    private(set) var completedBytes: Int64 = 0
    private(set) var totalItems = 0
    private(set) var completedItems = 0
    private(set) var currentItemName = ""
    private(set) var bytesPerSecond: Double?
    private(set) var estimatedRemainingSeconds: Double?
    private(set) var isCancelling = false
    /// 一瞬で終わる操作でチラつかないよう、少し経過してから表示する
    var isVisible = false

    private let cancellation: TransferCancellation

    init(kind: Kind, title: String, cancellation: TransferCancellation) {
        self.kind = kind
        self.title = title
        self.cancellation = cancellation
    }

    func cancel() {
        guard !isCancelling else { return }
        isCancelling = true
        cancellation.cancel()
    }

    fileprivate func apply(_ snapshot: TransferProgress.Snapshot) {
        phase = snapshot.phase
        totalBytes = snapshot.totalBytes
        completedBytes = snapshot.completedBytes
        totalItems = snapshot.totalItems
        completedItems = snapshot.completedItems
        currentItemName = snapshot.currentItemName
        bytesPerSecond = snapshot.bytesPerSecond
        estimatedRemainingSeconds = snapshot.estimatedRemainingSeconds
    }

    var isIndeterminate: Bool {
        phase == .preparing || kind == .compress || totalBytes <= 0
    }

    var fractionCompleted: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(completedBytes) / Double(totalBytes), 0), 1)
    }

    var iconName: String {
        switch kind {
        case .copy: "doc.on.doc"
        case .move: "arrow.right.doc.on.clipboard"
        case .duplicate: "plus.square.on.square"
        case .compress: "archivebox"
        }
    }

    var displayTitle: String {
        if totalItems > 1, !currentItemName.isEmpty {
            return "\(title) — \(currentItemName)"
        }
        return title
    }

    var statusText: String {
        if isCancelling { return localized("transfer.cancelling") }
        if phase == .preparing { return localized("transfer.preparing") }
        if kind == .compress { return localized("transfer.compressing") }
        guard totalBytes > 0 else { return localized("transfer.processing") }
        let done = localizedByteCount(completedBytes)
        let total = localizedByteCount(totalBytes)
        let eta = estimatedRemainingSeconds.map(Self.formatRemaining) ?? localized("transfer.estimating")
        return "\(done) / \(total) — \(eta)"
    }

    static func formatRemaining(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        if clamped < 5 {
            return localized("transfer.soon")
        }
        let totalSecs = Int(clamped.rounded())
        if totalSecs < 60 {
            return localized("transfer.seconds", totalSecs)
        }
        let totalMins = Int((clamped / 60).rounded())
        if totalMins < 60 {
            let mins = totalSecs / 60
            let secs = totalSecs % 60
            if mins < 5, secs >= 10 {
                return localized("transfer.minutesSeconds", mins, secs)
            }
            return localized("transfer.minutes", max(1, totalMins))
        }
        let hours = totalMins / 60
        let mins = totalMins % 60
        if mins > 0 {
            return localized("transfer.hoursMinutes", hours, mins)
        }
        return localized("transfer.hours", hours)
    }
}

/// ワーカースレッドから進捗と残り時間を計算してメインスレッドの TransferJob へ送る
final class TransferProgress: @unchecked Sendable {
    struct Snapshot: Sendable {
        let phase: TransferJob.Phase
        let totalBytes: Int64
        let completedBytes: Int64
        let totalItems: Int
        let completedItems: Int
        let currentItemName: String
        let bytesPerSecond: Double?
        let estimatedRemainingSeconds: Double?
    }

    private struct State {
        var phase: TransferJob.Phase = .preparing
        var totalBytes: Int64 = 0
        var baseCompletedBytes: Int64 = 0
        var currentFileBytes: Int64 = 0
        var totalItems = 0
        var completedItems = 0
        var currentItemName = ""

        var transferStart: TimeInterval?
        var pausedDuration: TimeInterval = 0
        var pauseStartedAt: TimeInterval?
        var lastSampleTime: TimeInterval?
        var lastSampleBytes: Int64 = 0
        var smoothedSpeed: Double?
        var estimatedRemaining: Double?
        var lastPublishTime: TimeInterval = 0
    }

    let cancellation: TransferCancellation
    private weak var job: TransferJob?
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(job: TransferJob, cancellation: TransferCancellation) {
        self.job = job
        self.cancellation = cancellation
    }

    func beginTransfer(totalBytes: Int64, totalItems: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        let snapshot: Snapshot = state.withLock { s in
            s.phase = .running
            s.totalBytes = totalBytes
            s.totalItems = totalItems
            s.transferStart = now
            s.lastSampleTime = now
            s.lastSampleBytes = 0
            s.lastPublishTime = now
            return makeSnapshot(s)
        }
        deliver(snapshot)
    }

    func beginItem(name: String) {
        let now = ProcessInfo.processInfo.systemUptime
        let snapshot: Snapshot = state.withLock { s in
            s.currentItemName = name
            s.currentFileBytes = 0
            s.lastPublishTime = now
            return makeSnapshot(s)
        }
        deliver(snapshot)
    }

    func updateCurrentFile(copiedBytes: Int64) {
        let now = ProcessInfo.processInfo.systemUptime
        let snapshot: Snapshot? = state.withLock { s in
            s.currentFileBytes = max(0, copiedBytes)
            updateSpeedAndETA(&s, now: now)
            guard now - s.lastPublishTime >= 0.1 else { return nil }
            s.lastPublishTime = now
            return makeSnapshot(s)
        }
        if let snapshot { deliver(snapshot) }
    }

    func finishItem(bytes: Int64) {
        let now = ProcessInfo.processInfo.systemUptime
        let snapshot: Snapshot = state.withLock { s in
            s.baseCompletedBytes += max(0, bytes)
            s.currentFileBytes = 0
            s.completedItems += 1
            updateSpeedAndETA(&s, now: now)
            s.lastPublishTime = now
            return makeSnapshot(s)
        }
        deliver(snapshot)
    }

    /// 確認ダイアログ表示中など、経過時間の計測を一時停止する
    func pause() {
        let now = ProcessInfo.processInfo.systemUptime
        state.withLock { s in
            if s.pauseStartedAt == nil { s.pauseStartedAt = now }
        }
    }

    func resume() {
        let now = ProcessInfo.processInfo.systemUptime
        state.withLock { s in
            if let started = s.pauseStartedAt {
                s.pausedDuration += max(0, now - started)
                s.pauseStartedAt = nil
                s.lastSampleTime = now
                s.lastSampleBytes = s.baseCompletedBytes + s.currentFileBytes
            }
        }
    }

    private func updateSpeedAndETA(_ s: inout State, now: TimeInterval) {
        guard let start = s.transferStart, s.pauseStartedAt == nil else { return }
        let completed = min(s.baseCompletedBytes + s.currentFileBytes, max(s.totalBytes, s.baseCompletedBytes + s.currentFileBytes))
        let elapsed = max(0, now - start - s.pausedDuration)

        if let lastTime = s.lastSampleTime {
            let dt = now - lastTime
            if dt >= 0.5 {
                let deltaBytes = max(0, completed - s.lastSampleBytes)
                let instant = Double(deltaBytes) / dt
                if deltaBytes > 0 || dt >= 1.5 {
                    if let prev = s.smoothedSpeed {
                        s.smoothedSpeed = 0.3 * instant + 0.7 * prev
                    } else if elapsed > 0.05 {
                        s.smoothedSpeed = Double(completed) / elapsed
                    }
                }
                s.lastSampleTime = now
                s.lastSampleBytes = completed

                let fraction = s.totalBytes > 0 ? Double(completed) / Double(s.totalBytes) : 0
                if s.totalBytes > 0, completed > 0, (elapsed >= 0.5 || fraction >= 0.05) {
                    let speed = s.smoothedSpeed ?? (elapsed > 0 ? Double(completed) / elapsed : 0)
                    if speed > 1 {
                        s.estimatedRemaining = Double(max(0, s.totalBytes - completed)) / speed
                    }
                }
            }
        }
    }

    private func makeSnapshot(_ s: State) -> Snapshot {
        let completed = s.totalBytes > 0
            ? min(s.baseCompletedBytes + s.currentFileBytes, s.totalBytes)
            : (s.baseCompletedBytes + s.currentFileBytes)
        return Snapshot(
            phase: s.phase,
            totalBytes: s.totalBytes,
            completedBytes: completed,
            totalItems: s.totalItems,
            completedItems: s.completedItems,
            currentItemName: s.currentItemName,
            bytesPerSecond: s.smoothedSpeed,
            estimatedRemainingSeconds: s.estimatedRemaining
        )
    }

    private func deliver(_ snapshot: Snapshot) {
        let job = self.job
        Task { @MainActor in
            job?.apply(snapshot)
        }
    }
}

/// アプリ全体で進行中のファイル転送ジョブを管理する
@MainActor
@Observable
final class FileTransferManager {
    static let shared = FileTransferManager()

    private(set) var jobs: [TransferJob] = []
    private var revealTasks: [UUID: Task<Void, Never>] = [:]

    var visibleJobs: [TransferJob] { jobs.filter(\.isVisible) }

    func start(kind: TransferJob.Kind, title: String) -> (job: TransferJob, progress: TransferProgress) {
        let cancellation = TransferCancellation()
        let job = TransferJob(kind: kind, title: title, cancellation: cancellation)
        let progress = TransferProgress(job: job, cancellation: cancellation)
        jobs.append(job)

        let id = job.id
        revealTasks[id] = Task { [weak self, weak job] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self, let job, self.jobs.contains(where: { $0.id == id }) else { return }
            job.isVisible = true
            self.revealTasks.removeValue(forKey: id)
        }
        return (job, progress)
    }

    func finish(_ job: TransferJob) {
        revealTasks.removeValue(forKey: job.id)?.cancel()
        jobs.removeAll { $0.id == job.id }
    }

    static func title(for kind: TransferJob.Kind, names: [String]) -> String {
        let keys: (one: String, many: String) = switch kind {
        case .copy: ("transfer.copyOne", "transfer.copyMany")
        case .move: ("transfer.moveOne", "transfer.moveMany")
        case .duplicate: ("transfer.duplicateOne", "transfer.duplicateMany")
        case .compress: ("transfer.compressOne", "transfer.compressMany")
        }
        return names.count == 1 ? localized(keys.one, names[0]) : localized(keys.many, names.count)
    }
}
