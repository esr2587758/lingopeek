import Foundation

enum AppVersion {
    static var displayString: String {
        displayString(
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            isPreview: AppSettings.isLearningPreview
        )
    }

    static func displayString(version: String?, build: String?, isPreview: Bool) -> String {
        var parts = isPreview ? ["离线预览"] : []
        if let version = version?.trimmingCharacters(in: .whitespacesAndNewlines), !version.isEmpty {
            parts.append("版本 \(version)")
        }
        if let build = build?.trimmingCharacters(in: .whitespacesAndNewlines), !build.isEmpty {
            parts.append("构建号 \(build)")
        }
        return parts.isEmpty ? "开发版" : parts.joined(separator: " · ")
    }
}
