import Port86Kit
import SwiftUI

struct SteamHeroView: View {
    @ObservedObject var service: BackendService
    @ObservedObject var store: LibraryStore
    @EnvironmentObject var l10n: L10n

    @State private var syncMessage: String?

    private var installed: Bool {
        service.steamStatus?.installed == true
    }

    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(
                    LinearGradient(
                        colors: [.blue, .cyan],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 12)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text("Windows Steam")
                    .font(.title3.bold())
                HStack(spacing: 8) {
                    StatusPill(
                        label: installed
                            ? l10n.t("已安装", "Installed")
                            : l10n.t("未安装", "Not Installed"),
                        ok: installed
                    )
                    if service.steamStatus?.updatesPaused == true {
                        StatusPill(label: l10n.t("更新暂停", "Updates Paused"), ok: false)
                    }
                    if let count = service.steamStatus?.games, count > 0 {
                        Text(l10n.t("\(count) 个游戏", "\(count) games"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 12)

            Picker("", selection: $service.steamMode) {
                Text("In-process GPU").tag(SteamCEFMode.inProcessGPU)
                Text("In-process Software").tag(SteamCEFMode.inProcessDisableGPU)
                Text("GPU Compositing Off").tag(SteamCEFMode.disableGPUCompositing)
                Text("Single Process").tag(SteamCEFMode.singleProcess)
            }
            .labelsHidden()
            .frame(width: 170)
            .disabled(service.isSteamBusy)

            if installed {
                Button {
                    Task { _ = await service.launchManagedSteam() }
                } label: {
                    Label(l10n.t("启动 Steam", "Launch Steam"), systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    Task {
                        let count = await service.syncSteamLibrary(into: store)
                        syncMessage = l10n.t("已同步 \(count) 个游戏", "Synced \(count) games")
                    }
                } label: {
                    Label(l10n.t("同步游戏", "Sync Games"), systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.bordered)
            } else {
                Button {
                    Task { _ = await service.installSteam() }
                } label: {
                    Label(l10n.t("安装 Steam", "Install Steam"), systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
            }

            if service.isSteamBusy {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(.regularMaterial)
        .overlay(alignment: .bottom) {
            if let syncMessage {
                Text(syncMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 2)
            }
        }
    }
}
