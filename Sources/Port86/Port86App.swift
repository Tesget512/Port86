import AppKit
import Port86Kit
import SwiftUI

@MainActor
final class OpenURLRouter {
    static let shared = OpenURLRouter()
    var buffered: [URL] = []
    var handler: (([URL]) -> Void)? {
        didSet {
            if let handler, !buffered.isEmpty {
                let items = buffered
                buffered.removeAll()
                handler(items)
            }
        }
    }

    func receive(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if let handler {
            handler(urls)
        } else {
            buffered.append(contentsOf: urls)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            for window in NSApplication.shared.windows {
                window.minSize = NSSize(width: 980, height: 660)
                let cur = window.frame
                if cur.width < 1100 || cur.height < 740 {
                    let targetW = max(cur.width, 1120)
                    let targetH = max(cur.height, 750)
                    window.setFrame(
                        NSRect(x: cur.origin.x, y: cur.origin.y - (targetH - cur.height), width: targetW, height: targetH),
                        display: true
                    )
                }
            }
        }
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            OpenURLRouter.shared.receive(urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct Port86App: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var service = BackendService()
    @StateObject private var libraryStore = LibraryStore()
    @StateObject private var l10n = L10n()
    @State private var selectedRoute: AppRoute = .library

    var body: some Scene {
        WindowGroup("Port86") {
            HStack(spacing: 0) {
                sidebar
                Divider()
                detailArea
            }
            .frame(minWidth: 980, minHeight: 660)
            .environmentObject(l10n)
            .task {
                OpenURLRouter.shared.handler = { urls in
                    selectedRoute = .library
                    service.handleIncomingURLs(urls)
                }
                let extra = Array(Set(libraryStore.items.compactMap {
                    $0.runnerMode == .customWine && !$0.winePrefix.isEmpty ? $0.winePrefix : nil
                }))
                await service.refreshAll(extraPrefixes: extra)
            }
            .onChange(of: service.requestedTab) { _, nextTab in
                guard let nextTab else { return }
                selectedRoute = switch nextTab {
                case .library: .library
                case .containers: .containers
                case .settings, .cache, .doctor: .settings
                }
                service.requestedTab = nil
            }
        }
        .defaultSize(width: 1140, height: 760)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Port86")
                    .font(.headline.bold())
                    .lineLimit(1)
                Text(l10n.t("Windows 软件与游戏中心", "Windows Apps & Games"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            Divider()
                .padding(.horizontal, 10)

            VStack(spacing: 4) {
                ForEach(AppRoute.allCases) { route in
                    Button {
                        selectedRoute = route
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: route.systemImage)
                                .frame(width: 18, alignment: .center)
                            Text(routeTitle(route))
                                .font(.body.weight(selectedRoute == route ? .semibold : .regular))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selectedRoute == route ? Color.accentColor.opacity(0.20) : Color.clear)
                        )
                        .foregroundStyle(selectedRoute == route ? Color.accentColor : Color.primary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 8) {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(l10n.t("界面语言 / Language", "Language / 语言"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $l10n.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }
                Text("macOS 26 x86_64 · Metal 3")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(12)
        }
        .frame(width: 204)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var detailArea: some View {
        VStack(spacing: 0) {
            if let err = service.lastError, !err.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(err)
                        .font(.caption)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(l10n.t("关闭", "Dismiss")) {
                        service.lastError = nil
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.16))
                Divider()
            }

            OperationCenterView(
                center: service.operations,
                onCancel: service.cancelOperation
            )

            switch selectedRoute {
            case .library:
                LibraryView(service: service, store: libraryStore)
            case .containers:
                ContainersView(service: service, store: libraryStore)
            case .settings:
                SettingsView(service: service, store: libraryStore)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func routeTitle(_ route: AppRoute) -> String {
        switch route {
        case .library:
            l10n.t("游戏库", "Library")
        case .containers:
            l10n.t("容器", "Containers")
        case .settings:
            l10n.t("设置", "Settings")
        }
    }
}
