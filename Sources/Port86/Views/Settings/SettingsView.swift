import Port86Kit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var service: BackendService
    @ObservedObject var store: LibraryStore
    @EnvironmentObject var l10n: L10n

    @State private var section: SettingsSection = .engineLayers

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(l10n.t("设置", "Settings"))
                    .font(.title2.bold())
                Spacer()
                Picker("", selection: $section) {
                    Text(l10n.t("CrossOver 补丁", "CrossOver Patches")).tag(SettingsSection.patches)
                    Text(l10n.t("着色器缓存", "Shader Cache")).tag(SettingsSection.cache)
                    Text(l10n.t("硬件诊断", "Diagnostics")).tag(SettingsSection.diagnostics)
                    Text(l10n.t("引擎与转译层", "Engines & Layers")).tag(SettingsSection.engineLayers)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 680)
            }
            .padding(20)

            Divider()

            switch section {
            case .patches:
                BottlesView(service: service)
            case .cache:
                CacheView(service: service)
            case .diagnostics:
                DoctorView(service: service)
            case .engineLayers:
                EnginesAndPrefixesView(service: service, store: store)
            }
        }
    }
}
