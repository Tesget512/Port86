import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LayerSettingsView: View {
    @ObservedObject var service: BackendService
    @ObservedObject var store: LibraryStore
    @EnvironmentObject var l10n: L10n
    @State private var pendingRemoveKind: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n.t("图形转译层", "Graphics Layers"))
                            .font(.title3.bold())
                        Text(l10n.t("全局安装与版本管理", "Global installation and version management"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task {
                            await service.refreshLayers()
                            await service.fetchLayerReleases(kind: "dxvk")
                            await service.fetchLayerReleases(kind: "dxmt")
                        }
                    } label: {
                        Label(l10n.t("刷新", "Refresh"), systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                }

                if service.isInstallingLayer {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(service.layerDownloadStatusText.isEmpty
                             ? l10n.t("正在安装图形转译层…", "Installing graphics layer…")
                             : service.layerDownloadStatusText)
                            .font(.caption)
                        ProgressView(value: service.layerDownloadProgress)
                            .progressViewStyle(.linear)
                    }
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }

                switch service.layersState {
                case .loading where service.graphicsLayers.isEmpty:
                    ProgressView(l10n.t("正在读取图形转译层…", "Loading graphics layers…"))
                        .frame(maxWidth: .infinity, minHeight: 180)
                case let .failed(message):
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(message)
                            .font(.caption)
                            .textSelection(.enabled)
                        Button(l10n.t("重试", "Retry")) {
                            Task { await service.refreshLayers() }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 180)
                default:
                    d3dMetalCard
                    layerCard(
                        kind: "dxvk",
                        title: "DXVK-macOS",
                        subtitle: l10n.t(
                            "DX10/11 → Vulkan → MoltenVK",
                            "DX10/11 → Vulkan → MoltenVK"
                        ),
                        releases: service.dxvkReleases
                    )
                    layerCard(
                        kind: "dxmt",
                        title: "DXMT",
                        subtitle: l10n.t(
                            "实验性 DX10/11 → 原生 Metal",
                            "Experimental DX10/11 → Native Metal"
                        ),
                        releases: service.dxmtReleases
                    )
                }
            }
            .padding(18)
        }
        .confirmationDialog(
            l10n.t("移除图形转译层？", "Remove Graphics Layer?"),
            isPresented: Binding(
                get: { pendingRemoveKind != nil },
                set: { if !$0 { pendingRemoveKind = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let kind = pendingRemoveKind {
                Button(l10n.t("仍然移除", "Remove Anyway"), role: .destructive) {
                    pendingRemoveKind = nil
                    Task { _ = await service.removeLayer(kind: kind) }
                }
            }
            Button(l10n.t("取消", "Cancel"), role: .cancel) {
                pendingRemoveKind = nil
            }
        } message: {
            if let kind = pendingRemoveKind {
                let count = store.items.filter { $0.graphicsBackend.rawValue == kind }.count
                Text(l10n.t(
                    "\(count) 个库条目正在使用该渲染层。",
                    "\(count) library items use this layer."
                ))
            }
        }
    }

    private var d3dMetalCard: some View {
        let layer = service.graphicsLayers.first(where: { $0.kind == "d3dmetal" })
        return GroupBox {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("D3DMetal-x86")
                            .font(.headline)
                        BadgeChip(
                            text: layer?.version ?? "AIRCONV v135",
                            tint: .blue
                        )
                    }
                    Text(l10n.t(
                        "内置 Direct3D 10/11/12 → Metal 3 运行时",
                        "Built-in Direct3D 10/11/12 → Metal 3 runtime"
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                StatusPill(
                    label: l10n.t("内置", "Built-in"),
                    ok: layer?.installed ?? true
                )
            }
            .padding(6)
        }
    }

    private func layerCard(
        kind: String,
        title: String,
        subtitle: String,
        releases: [GcenxRelease]
    ) -> some View {
        let layer = service.graphicsLayers.first(where: { $0.kind == kind })
        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(title).font(.headline)
                            if let version = layer?.version, !version.isEmpty {
                                BadgeChip(text: version, tint: .blue)
                            }
                            StatusPill(
                                label: layer?.installed == true
                                    ? l10n.t("已安装", "Installed")
                                    : l10n.t("未安装", "Not Installed"),
                                ok: layer?.installed == true
                            )
                        }
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(l10n.t("导入本地", "Import Local")) {
                        importLayer(kind: kind)
                    }
                    .controlSize(.small)
                    .disabled(service.isInstallingLayer)
                    Button(l10n.t("获取 Releases", "Fetch Releases")) {
                        Task { await service.fetchLayerReleases(kind: kind) }
                    }
                    .controlSize(.small)
                    .disabled(service.isInstallingLayer)
                    if layer?.installed == true {
                        Button(l10n.t("移除", "Remove"), role: .destructive) {
                            let count = store.items.filter {
                                $0.graphicsBackend.rawValue == kind
                            }.count
                            if count > 0 {
                                pendingRemoveKind = kind
                            } else {
                                Task { _ = await service.removeLayer(kind: kind) }
                            }
                        }
                        .controlSize(.small)
                    }
                }

                if !releases.isEmpty {
                    Divider()
                    ForEach(releases.prefix(5)) { release in
                        ForEach(release.assets) { asset in
                            HStack {
                                Text("\(release.tagName) · \(asset.name)")
                                    .font(.caption2.monospaced())
                                    .lineLimit(1)
                                Spacer()
                                Button(l10n.t("安装", "Install")) {
                                    Task {
                                        _ = await service.downloadAndInstallLayer(
                                            kind: kind,
                                            asset: asset,
                                            tagName: release.tagName
                                        )
                                    }
                                }
                                .controlSize(.mini)
                                .disabled(service.isInstallingLayer)
                            }
                        }
                    }
                }
            }
            .padding(6)
        }
    }

    private func importLayer(kind: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "gz") ?? .data,
            UTType(filenameExtension: "xz") ?? .data,
            UTType(filenameExtension: "tar") ?? .data,
            .folder,
        ]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { _ = await service.importLocalLayer(kind: kind, url: url) }
    }
}
