import Port86Kit
import SwiftUI

struct OperationCenterView: View {
    @ObservedObject var center: OperationCenter
    let onCancel: (UUID) -> Void
    @EnvironmentObject var l10n: L10n

    private var visibleOperations: [OperationRecord] {
        Array(center.operations.suffix(3).reversed())
    }

    var body: some View {
        if !visibleOperations.isEmpty {
            VStack(spacing: 0) {
                VStack(spacing: 6) {
                    ForEach(visibleOperations) { operation in
                        row(operation)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial)
                Divider()
            }
        }
    }

    private func row(_ operation: OperationRecord) -> some View {
        HStack(spacing: 10) {
            statusIcon(operation.status)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(operation.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if !operation.phase.isEmpty {
                        Text(operation.phase)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if case .running = operation.status {
                        Text("\(Int(operation.progress * 100))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if case .running = operation.status {
                    ProgressView(value: operation.progress)
                        .progressViewStyle(.linear)
                }

                if !operation.detail.isEmpty {
                    Text(operation.detail)
                        .font(.caption2)
                        .foregroundStyle(statusColor(operation.status))
                        .lineLimit(1)
                }
            }

            if operation.isCancellable, case .running = operation.status {
                Button {
                    onCancel(operation.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .help(l10n.t("取消", "Cancel"))
            } else {
                Button {
                    center.dismiss(id: operation.id)
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help(l10n.t("关闭", "Dismiss"))
            }
        }
    }

    @ViewBuilder
    private func statusIcon(_ status: OperationStatus) -> some View {
        switch status {
        case .running:
            ProgressView()
                .controlSize(.small)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .cancelled:
            Image(systemName: "stop.circle.fill")
                .foregroundStyle(.secondary)
        }
    }

    private func statusColor(_ status: OperationStatus) -> Color {
        switch status {
        case .failed:
            return .orange
        case .completed:
            return .green
        default:
            return .secondary
        }
    }
}
