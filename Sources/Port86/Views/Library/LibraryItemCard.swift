import AppKit
import Port86Kit
import SwiftUI

struct LibraryItemCard: View {
    @ObservedObject var service: BackendService
    @ObservedObject var store: LibraryStore
    let item: LibraryItem
    let onEdit: () -> Void
    let onShowLog: () -> Void
    let onLaunch: () -> Void

    @EnvironmentObject private var l10n: L10n

    private var isRunning: Bool {
        service.isItemRunning(item.id)
    }

    private var issue: LibraryItemIssue? {
        service.itemHealthIssue(item)
    }

    private var backendResolution: BackendResolution {
        service.backendResolution(for: item)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                icon
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(item.exePath)
                    HStack(spacing: 5) {
                        BadgeChip(
                            text: item.graphicsBackend.title(l10n),
                            tint: backendTint
                        )
                        if let issue {
                            BadgeChip(text: issue.badgeText(l10n), tint: .red)
                        } else if item.isSteamProduct {
                            BadgeChip(
                                text: l10n.t("Steam", "Steam"),
                                tint: .blue
                            )
                        } else {
                            BadgeChip(
                                text: item.category.title(l10n),
                                tint: item.category == .game ? .indigo : .teal
                            )
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            Button {
                service.requestedContainerID = item.resolvedContainerID
                service.requestedTab = .containers
            } label: {
                Label(containerLabel, systemImage: "shippingbox")
                    .font(.caption)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(l10n.t("打开所属容器", "Open Container"))

            HStack(spacing: 8) {
                primaryAction
                Spacer(minLength: 4)
                Menu {
                    if !item.isSteamProduct {
                        Button(l10n.t("编辑配置…", "Edit Settings…"), action: onEdit)
                    }
                    Button(l10n.t("查看运行日志", "View Logs"), action: onShowLog)
                    Button(l10n.t("在访达中显示", "Reveal in Finder")) {
                        service.revealItemDirectory(item)
                    }
                    Button(l10n.t("导出 .app 快捷方式…", "Export .app Shortcut…")) {
                        promptAndExportAppShortcut(
                            for: item,
                            service: service,
                            l10n: l10n
                        )
                    }
                    if item.isSteamProduct {
                        Divider()
                        Button(l10n.t("同步 Steam 游戏", "Sync Steam Games")) {
                            Task { _ = await service.syncSteamLibrary(into: store) }
                        }
                    }
                    Divider()
                    Button(l10n.t("从库中移除", "Remove from Library"), role: .destructive) {
                        store.delete(id: item.id)
                    }
                } label: {
                    Label(l10n.t("更多", "More"), systemImage: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(
                    isRunning ? Color.accentColor : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        )
    }

    @ViewBuilder
    private var primaryAction: some View {
        if isRunning {
            Button(role: .destructive) {
                Task { await service.forceStopLibraryItem(item) }
            } label: {
                Label(l10n.t("停止", "Stop"), systemImage: "stop.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        } else if issue != nil {
            Button(action: onEdit) {
                Label(l10n.t("重新定位…", "Relocate…"), systemImage: "folder.badge.questionmark")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        } else if backendResolution.warning != nil {
            Button(action: onEdit) {
                Label(l10n.t("调整后端", "Fix Backend"), systemImage: "exclamationmark.triangle")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        } else {
            Button(action: onLaunch) {
                Label(l10n.t("启动", "Launch"), systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    private var icon: some View {
        Group {
            if !item.iconPath.isEmpty, let image = NSImage(contentsOfFile: item.iconPath) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(iconTint.opacity(0.18))
                    Image(systemName: item.category == .game ? "gamecontroller.fill" : "macwindow")
                        .font(.system(size: 20))
                        .foregroundStyle(iconTint)
                }
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var iconTint: Color {
        item.category == .game ? .indigo : .teal
    }

    private var backendTint: Color {
        switch item.graphicsBackend {
        case .d3dmetal: return .orange
        case .dxvk: return .purple
        case .dxmt: return .mint
        case .wineNative: return .secondary
        }
    }

    private var containerLabel: String {
        switch item.runnerMode {
        case .crossoverBottle:
            return item.selectedBottle.isEmpty
                ? "CrossOver"
                : "CrossOver · \(item.selectedBottle)"
        case .customWine:
            let name = URL(fileURLWithPath: item.winePrefix).lastPathComponent
            return name.isEmpty ? l10n.t("未选择容器", "No Container") : name
        }
    }
}
