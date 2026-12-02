import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct EngineSettingsView: View {
    @ObservedObject var service: BackendService
    @EnvironmentObject var l10n: L10n

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n.t("Wine 引擎", "Wine Engines"))
                            .font(.title3.bold())
                        Text(l10n.t("全局可复用的 standalone Wine 安装", "Shared standalone Wine installations"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        importLocalEngine()
                    } label: {
                        Label(l10n.t("导入本地", "Import Local"), systemImage: "folder.badge.plus")
                    }
                    .controlSize(.small)
                    Button {
                        Task { await service.fetchGcenxReleases() }
                    } label: {
                        Label(l10n.t("获取 Releases", "Fetch Releases"), systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(service.isFetchingReleases)
                }

                GroupBox(l10n.t("已安装引擎 (\(service.detectedWineEngines.count))", "Installed Engines (\(service.detectedWineEngines.count))")) {
                    VStack(alignment: .leading, spacing: 8) {
                        if service.detectedWineEngines.isEmpty {
                            Text(l10n.t("尚未安装 Wine 引擎。", "No Wine engine installed."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(service.detectedWineEngines) { engine in
                                HStack {
                                    Image(systemName: "shippingbox.fill")
                                        .foregroundStyle(.green)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(engine.name) · v\(engine.version)")
                                            .font(.subheadline.weight(.semibold))
                                        Text(engine.wineRoot)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    Button(l10n.t("打开", "Open")) {
                                        service.revealInFinder(path: engine.appPath ?? engine.wineRoot)
                                    }
                                    .controlSize(.small)
                                }
                                Divider()
                            }
                        }
                    }
                    .padding(6)
                }

                if service.isDownloadingEngine {
                    GroupBox(l10n.t("下载进度", "Download Progress")) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(service.downloadStatusText)
                                .font(.caption)
                            ProgressView(
                                value: service.downloadPhase == "downloading" ? service.downloadProgress : 0,
                                total: 1
                            )
                        }
                        .padding(6)
                    }
                }

                if !service.gcenxReleases.isEmpty {
                    GroupBox(l10n.t("可用版本", "Available Releases")) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(service.gcenxReleases) { release in
                                DisclosureGroup("\(release.name) (\(release.tagName))") {
                                    ForEach(release.assets) { asset in
                                        HStack {
                                            Text("\(asset.name) · \(formatByteCount(asset.size))")
                                                .font(.caption2.monospaced())
                                            Spacer()
                                            Button(l10n.t("安装", "Install")) {
                                                Task {
                                                    _ = await service.downloadAndInstallGcenxAsset(
                                                        asset,
                                                        tagName: release.tagName
                                                    )
                                                }
                                            }
                                            .controlSize(.mini)
                                            .disabled(service.isDownloadingEngine)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(6)
                    }
                }
            }
            .padding(18)
        }
    }

    private func importLocalEngine() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "xz") ?? .data,
            UTType(filenameExtension: "tar") ?? .data,
            .folder,
        ]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { _ = await service.importLocalWineEngine(url: url) }
    }
}
