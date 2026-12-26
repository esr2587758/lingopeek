import SwiftUI

@main
struct LingoPeekApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            if AppSettings.isLearningPreview {
                VStack(alignment: .leading, spacing: 8) {
                    Text("LingoPeek 离线预览").font(.headline)
                    Text("请在学习首页使用模拟划词。Hub 设置中可清空预览数据。")
                }
                .padding(24)
            } else {
                SettingsView()
            }
        }
    }
}
