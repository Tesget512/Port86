import AppKit
import SwiftUI

struct DoctorView: View {
    @ObservedObject var service: BackendService
    @EnvironmentObject var l10n: L10n

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            ScrollView {
                switch service.doctorState {
                case .loading:
                    ProgressView(l10n.t("正在执行硬件探测…", "Running hardware probe…"))
                        .frame(maxWidth: .infinity, minHeight: 360)
                case let .failed(message):
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(message)
                            .font(.caption)
                            .textSelection(.enabled)
                        Button(l10n.t("重新探测", "Retry")) {
                            Task { await service.refreshDoctor() }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 360)
                case .ready:
                    if let doc = service.doctorResponse {
                        VStack(alignment: .leading, spacing: 12) {
                            hostAndRuntimeCard(doc)
                            hostToolsCard(doc)
                            enginesAndLayersCard(doc)
                            ForEach(doc.hardware.gpus) { gpu in
                                gpuCard(gpu)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            if let doc = service.doctorResponse {
                StatusPill(
                    label: doc.hardware.d3d12Ready
                        ? l10n.t("D3D12 Metal 3 就绪", "D3D12 Metal 3 Ready")
                        : l10n.t("未就绪", "Not Ready"),
                    ok: doc.hardware.d3d12Ready
                )
                Text(l10n.t("工具 \(doc.toolVersion) · AIRCONV v\(doc.airconvVersion)", "Tool \(doc.toolVersion) · AIRCONV v\(doc.airconvVersion)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(service.rawDoctorJSON, forType: .string)
            } label: {
                Label(l10n.t("复制 JSON", "Copy JSON"), systemImage: "doc.on.doc")
            }
            .controlSize(.small)
            .disabled(service.rawDoctorJSON.isEmpty)

            Button {
                Task { await service.refreshDoctor() }
            } label: {
                Label(l10n.t("重新探测", "Re-run Probe"), systemImage: "arrow.clockwise")
            }
            .controlSize(.small)
            .disabled(service.isBusy)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func hostAndRuntimeCard(_ doc: DoctorResponse) -> some View {
        GroupBox(l10n.t("主机平台、Wine 引擎与内置运行时", "Host Platform, Wine Engines & Embedded Runtime")) {
            VStack(alignment: .leading, spacing: 7) {
                CompactInfoRow(
                    label: l10n.t("处理器 / 架构", "CPU / Arch"),
                    value: "\(doc.hardware.host.cpuBrand) (\(doc.hardware.host.arch), Rosetta=\(doc.hardware.host.procTranslated == 1 ? l10n.t("是", "Yes") : l10n.t("原生 x86_64", "Native")))"
                )
                CompactInfoRow(
                    label: l10n.t("macOS 版本", "macOS"),
                    value: doc.hardware.host.osVersionString
                )
                CompactInfoRow(
                    label: "CrossOver",
                    value: doc.crossover.installed
                        ? "\(doc.crossover.path ?? "") (v\(doc.crossover.version ?? "?"), \(l10n.t("本体未修改", "untouched")))"
                        : l10n.t("未检测到", "Not detected")
                )
                CompactInfoRow(
                    label: l10n.t("独立 Wine 引擎", "Standalone Wine"),
                    value: doc.wineEngines.isEmpty
                        ? l10n.t("未检测到（支持 Gcenx /Applications/Wine *.app 或自定义路径）", "None detected (supports Gcenx /Applications/Wine *.app or custom path)")
                        : doc.wineEngines.map { "\($0.name) (v\($0.version), \($0.wineRoot))" }.joined(separator: "; ")
                )
                CompactInfoRow(
                    label: l10n.t("内置运行时", "Embedded Runtime"),
                    value: doc.runtime.ok
                        ? "\(doc.runtime.runtimeDir ?? "") [\(l10n.t("校验通过", "Verified"))]"
                        : (doc.runtime.error ?? l10n.t("无效", "Invalid")),
                    valueColor: doc.runtime.ok ? .primary : .red,
                    monospaced: true
                )
                CompactInfoRow(
                    label: l10n.t("着色器缓存", "Shader Cache"),
                    value: l10n.t(
                        "\(doc.shaderCache.exeCount) 个目标 · 共 \(formatByteCount(doc.shaderCache.totalBytes))",
                        "\(doc.shaderCache.exeCount) targets · \(formatByteCount(doc.shaderCache.totalBytes))"
                    )
                )
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func hostToolsCard(_ doc: DoctorResponse) -> some View {
        GroupBox(l10n.t("环境工具依赖体检 (Homebrew / Winetricks)", "Host CLI Dependencies (Homebrew / Winetricks)")) {
            VStack(alignment: .leading, spacing: 8) {
                if let tools = doc.hostTools {
                    ForEach(tools.all) { tool in
                        HStack(spacing: 8) {
                            StatusPill(
                                label: tool.found ? l10n.t("就绪", "Ready") : l10n.t("缺失", "Missing"),
                                ok: tool.found
                            )
                            Text(tool.name)
                                .font(.caption.weight(.semibold))
                                .frame(width: 90, alignment: .leading)
                            if let p = tool.path, !p.isEmpty {
                                Text(p)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            } else {
                                Text(l10n.t("未安装，建议终端执行：\(tool.installHint)", "Not installed. Run: \(tool.installHint)"))
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                            Spacer()
                            if !tool.found {
                                Button(l10n.t("复制命令", "Copy Cmd")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(tool.installHint, forType: .string)
                                }
                                .controlSize(.mini)
                            }
                        }
                    }
                } else {
                    Text(l10n.t("当前内置 gptk-x86 未返回工具依赖详情，请尝试重新探测。", "Host tool probe details unavailable."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func enginesAndLayersCard(_ doc: DoctorResponse) -> some View {
        let layers: [GraphicsLayerStatus] = doc.graphicsLayers.isEmpty ? service.graphicsLayers : doc.graphicsLayers
        return GroupBox(l10n.t("Wine 引擎与图形转译层就绪度", "Wine Engines & Graphics Translation Layers")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    StatusPill(
                        label: doc.wineEngines.isEmpty ? l10n.t("缺引擎", "No Wine") : l10n.t("\(doc.wineEngines.count) 个 Wine 引擎", "\(doc.wineEngines.count) Engine(s)"),
                        ok: !doc.wineEngines.isEmpty
                    )
                    Text(doc.wineEngines.isEmpty
                         ? l10n.t("尚未检测到独立 Wine 引擎，请前往「Wine 引擎管理」下载或导入 Gcenx Wine。", "No standalone Wine engine detected. Install Gcenx Wine under Wine Engines.")
                         : doc.wineEngines.map { "\($0.name) (v\($0.version), unixlib=\($0.hasUnixLibs ? "OK" : "NO"))" }.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(l10n.t("引擎管理…", "Engines…")) {
                        service.navigateToEngines()
                    }
                    .controlSize(.mini)
                }

                Divider()

                if layers.isEmpty {
                    Text(l10n.t("未获取到转译层状态。", "Graphics layer status unavailable."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(layers) { ly in
                        HStack(spacing: 8) {
                            StatusPill(
                                label: ly.installed ? l10n.t("已就绪", "Ready") : l10n.t("未安装", "Not Installed"),
                                ok: ly.installed
                            )
                            Text(ly.label)
                                .font(.caption.weight(.semibold))
                                .frame(width: 110, alignment: .leading)
                            if let ver = ly.version, !ver.isEmpty {
                                BadgeChip(text: ver, tint: .blue)
                            }
                            if let p = ly.path, !p.isEmpty {
                                Text(p)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            } else if !ly.installed {
                                Text(l10n.t("可在「图形转译层」一键下载安装", "Available in Graphics Layers"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }

                HStack {
                    Spacer()
                    Button(l10n.t("前往管理图形转译层…", "Manage Graphics Layers…")) {
                        service.navigateToLayers()
                    }
                    .controlSize(.small)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func gpuCard(_ gpu: GPUInfo) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(gpu.name)
                        .font(.title3.bold())
                        .lineLimit(1)
                    Text("\(gpu.vendorIdHex):\(gpu.deviceIdHex)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
                    StatusPill(
                        label: gpu.d3d12Summary.ready ? gpu.d3d12Summary.metalPath : l10n.t("不兼容", "Incompatible"),
                        ok: gpu.d3d12Summary.ready
                    )
                }

                CompactInfoRow(
                    label: l10n.t("显存模型", "Memory Model"),
                    value: "\(gpu.d3d12Summary.memoryModel) · \(l10n.t("工作集", "Working Set")) \(formatByteCount(gpu.recommendedMaxWorkingSetSize)) · \(l10n.t("单缓冲区上限", "Max Buffer")) \(formatByteCount(gpu.maxBufferLength))"
                )
                CompactInfoRow(label: l10n.t("常驻策略", "Residency Strategy"), value: gpu.d3d12Summary.residencyStrategy)
                CompactInfoRow(label: l10n.t("DXR 光追层级", "DXR Tier"), value: gpu.d3d12Summary.dxrTier)
                CompactInfoRow(
                    label: "MetalFX",
                    value: l10n.t(
                        "空间超分 (Spatial): \(yn(gpu.metalfx.spatialScaler)) · 时序超分 (Temporal): \(yn(gpu.metalfx.temporalScaler))",
                        "Spatial: \(yn(gpu.metalfx.spatialScaler)) · Temporal: \(yn(gpu.metalfx.temporalScaler))"
                    )
                )
                CompactInfoRow(
                    label: "MTLBinaryArchive",
                    value: gpu.binaryArchive.supported ? l10n.t("支持", "Supported") : gpu.binaryArchive.error
                )
                CompactInfoRow(
                    label: l10n.t("Metal 家族特性", "Metal Families"),
                    value: "Mac2=\(yn(gpu.families.mac2)) Metal3=\(yn(gpu.families.metal3)) Common3=\(yn(gpu.families.common3)) Apple7=\(yn(gpu.families.apple7)) Metal4=\(yn(gpu.families.metal4))",
                    monospaced: true
                )

                if !gpu.d3d12Summary.advisories.isEmpty {
                    Divider()
                    Text(l10n.t("已验证的驱动约束与适配说明：", "Verified Driver Constraints & Workarounds:"))
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    ForEach(gpu.d3d12Summary.advisories, id: \.self) { note in
                        Text("• \(note)")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func yn(_ b: Bool) -> String {
        b ? l10n.t("是", "Yes") : l10n.t("否", "No")
    }
}
