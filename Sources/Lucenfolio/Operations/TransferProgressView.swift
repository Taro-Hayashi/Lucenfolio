import SwiftUI

/// 進行中のファイルコピー・移動・複製・圧縮の進捗と残り時間をウインドウ下部に表示する
struct TransferProgressView: View {
    private var manager: FileTransferManager { FileTransferManager.shared }

    var body: some View {
        let jobs = manager.visibleJobs
        if !jobs.isEmpty {
            VStack(spacing: 0) {
                Theme.border.frame(height: 1)
                if jobs.count <= 3 {
                    jobList(jobs)
                } else {
                    ScrollView {
                        jobList(jobs)
                    }
                    .frame(maxHeight: 150)
                }
            }
            .background(Theme.sidebar)
        }
    }

    private func jobList(_ jobs: [TransferJob]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(jobs.enumerated()), id: \.element.id) { index, job in
                if index > 0 {
                    Theme.border.frame(height: 1).padding(.horizontal, 12)
                }
                TransferJobRow(job: job)
            }
        }
    }
}

private struct TransferJobRow: View {
    let job: TransferJob

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: job.iconName)
                .font(.system(size: 13))
                .foregroundStyle(Theme.accent)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(job.displayTitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(job.statusText)
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                if job.isIndeterminate {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                } else {
                    ProgressView(value: job.fractionCompleted)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .tint(Theme.accent)
                }
            }

            Button { job.cancel() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.mutedControl)
            }
            .buttonStyle(.plain)
            .disabled(job.isCancelling)
            .help(localized("action.cancel"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}
