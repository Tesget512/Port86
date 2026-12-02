import SwiftUI

struct ContainersView: View {
    @ObservedObject var service: BackendService
    @ObservedObject var store: LibraryStore
    @EnvironmentObject var l10n: L10n

    @State private var showAdvanced = false
    @State private var showCrossOver = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(l10n.t("容器", "Containers"))
                        .font(.title2.bold())
                    Text(l10n.t("统一管理 Wine Prefix 与 CrossOver Bottle", "Wine prefixes and CrossOver bottles"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    showAdvanced = true
                } label: {
                    Label(l10n.t("新建与高级设置", "New & Advanced"), systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(20)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summaryBand(
                        title: l10n.t("Wine Prefix", "Wine Prefixes"),
                        value: "\(service.prefixes.count)",
                        detail: service.prefixes.first(where: { $0.path == service.selectedPrefixPath })?.name
                            ?? l10n.t("尚未选择", "None selected"),
                        symbol: "shippingbox.fill"
                    ) {
                        showAdvanced = true
                    }

                    summaryBand(
                        title: l10n.t("CrossOver Bottle", "CrossOver Bottles"),
                        value: "\(service.bottlesResponse?.bottles.count ?? 0)",
                        detail: l10n.t("应用补丁与容器选项", "Patches and bottle options"),
                        symbol: "square.stack.3d.up.fill"
                    ) {
                        showCrossOver = true
                    }

                    if service.prefixes.isEmpty {
                        ContentUnavailableView(
                            l10n.t("还没有容器", "No Containers"),
                            systemImage: "shippingbox",
                            description: Text(l10n.t(
                                "通过高级设置创建标准运行库容器。",
                                "Create a standard runtime container from Advanced."
                            ))
                        )
                        .frame(maxWidth: .infinity, minHeight: 180)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(l10n.t("最近使用的容器", "Recent Containers"))
                                .font(.headline)
                                .padding(.bottom, 8)
                            ForEach(service.prefixes.prefix(6)) { prefix in
                                HStack(spacing: 10) {
                                    Image(systemName: prefix.initialized ? "checkmark.circle.fill" : "circle.dashed")
                                        .foregroundStyle(prefix.initialized ? .green : .secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(prefix.name).font(.body.weight(.medium))
                                        Text(prefix.path)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(prefix.resolvedWinver.rawValue)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 8)
                                Divider()
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .sheet(isPresented: $showAdvanced) {
            EnginesAndPrefixesView(service: service, store: store)
                .environmentObject(l10n)
                .frame(minWidth: 1080, minHeight: 720)
        }
        .sheet(isPresented: $showCrossOver) {
            BottlesView(service: service)
                .environmentObject(l10n)
                .frame(minWidth: 980, minHeight: 680)
        }
    }

    private func summaryBand(
        title: String,
        value: String,
        detail: String,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.title2)
                    .frame(width: 38, height: 38)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(value)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}
