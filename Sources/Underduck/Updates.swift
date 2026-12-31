import Sparkle
import SwiftUI

/// Retained for the whole app lifetime, even when the menu bar panel is closed.
@MainActor final class Updates: ObservableObject {
    private var controller: SPUStandardUpdaterController?
    @Published private(set) var canCheck = false
    @Published private(set) var checks = true
    @Published private(set) var installs = false

    init(preview: Bool) {
        guard !preview, Bundle.main.object(forInfoDictionaryKey: "UnderduckRelease") as? Bool == true else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$installs)
    }

    var available: Bool { controller != nil }
    func check() { controller?.checkForUpdates(nil) }
    func setChecks(_ on: Bool) {
        if !on { setInstalls(false) }
        controller?.updater.automaticallyChecksForUpdates = on
    }
    func setInstalls(_ on: Bool) { controller?.updater.automaticallyDownloadsUpdates = on }
}

struct UpdateControls: View {
    @ObservedObject var updates: Updates
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Updates").fontWeight(.semibold)
                Spacer()
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    .monospacedDigit()
            }
            Toggle("Check automatically", isOn: Binding(get: { updates.checks }, set: updates.setChecks))
            Toggle("Install updates on quit", isOn: Binding(get: { updates.installs }, set: updates.setInstalls))
                .disabled(!updates.checks)
            Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
        }
        .disabled(!updates.available)
        .toggleStyle(.checkbox)
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.07), in: .rect(cornerRadius: 14))
    }
}
