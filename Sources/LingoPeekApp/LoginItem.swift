#if !LINGOPEEK_APP_STORE
import ServiceManagement
import SwiftUI

/// Login is an explicit user action. Never register a login item just because an
/// earlier version stored a preference or a test is opening the settings pane.
struct LoginItemToggle: View {
    @State private var status: SMAppService.Status = .notRegistered
    @State private var busy = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle("登录时启动", isOn: Binding(
                get: { status == .enabled || status == .requiresApproval },
                set: { change($0) }
            ))
            .toggleStyle(.switch)
            .disabled(busy || AppSettings.usesIsolatedUITestData)
            .font(.system(size: 13, weight: .semibold))
            if AppSettings.usesIsolatedUITestData {
                Text("预览模式不修改登录项。")
            } else if failed || status == .notFound {
                Text("暂时无法修改登录项。请从「应用程序」打开 LingoPeek 后重试。")
                    .foregroundStyle(HubColor.warn)
            } else if status == .requiresApproval {
                Button("在系统设置中允许登录项…") {
                    SMAppService.openSystemSettingsLoginItems()
                }
            } else {
                Text(status == .enabled ? "登录 macOS 后自动启动。" : "只在你打开应用时启动。")
            }
        }
        .foregroundStyle(HubColor.primaryText)
        .font(.caption)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        guard !AppSettings.usesIsolatedUITestData else { return }
        status = SMAppService.mainApp.status
    }

    private func change(_ enabled: Bool) {
        guard !AppSettings.usesIsolatedUITestData, !busy else { return }
        busy = true
        failed = false
        Task { @MainActor in
            defer { refresh(); busy = false }
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
            } catch {
                failed = true
            }
        }
    }
}
#endif
