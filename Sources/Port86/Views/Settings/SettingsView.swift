import Port86Kit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var service: BackendService
    @ObservedObject var store: LibraryStore
    @EnvironmentObject var l10n: L10n

    @State private var section: SettingsSection = .engines

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(l10n.t("设置", "Settings"))
                    .font(.title2.bold())
                Spacer()
                Picker("", selection: $section) {
                    Text(l10n.t("Wine 引擎", "Wine Engines")).tag(SettingsSection.engines)
                    Text(l10n.t("图形转译层", "Graphics Layers")).tag(SettingsSection.layers)
                    Text(l10n.t("着色器缓存", "Shader Cache")).tag(SettingsSection.cache)
                    Text(l10n.t("硬件诊断", "Diagnostics")).tag(SettingsSection.diagnostics)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 680)
            }
            .padding(20)

            Divider()

            switch section {
            case .engines:
                EngineSettingsView(service: service)
            case .layers:
                LayerSettingsView(service: service, store: store)
            case .cache:
                CacheView(service: service)
            case .diagnostics:
                DoctorView(service: service)
            }
        }
        .onChange(of: service.requestedSettingsSection) { _, requested in
            if let requested {
                section = requested
                service.requestedSettingsSection = nil
            }
        }
        .onAppear {
            if let requested = service.requestedSettingsSection {
                section = requested
                service.requestedSettingsSection = nil
            }
        }
    }
}
