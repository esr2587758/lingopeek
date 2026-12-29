import LingobarCore
import SwiftUI

struct LearningPrivacyView: View {
    @ObservedObject var state: LingobarHubState

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("你决定学习哪些文字", icon: "text.cursor") {
                if AppDistribution.isStore {
                    Text("你可以输入或粘贴文字，也可以在其他应用中选中文字，通过系统「服务」打开草稿。草稿不会自动保存或发送。")
                } else {
                    Text("开启划词后，LingoPeek 借助辅助功能在本机读取所选文字。显示浮标不联网。选择语言动作或按划词快捷键后，才会向已配置的服务请求结果。")
                }
            }
            section("可选的 AI 服务", icon: "network") {
                Text("发起翻译、改写或其他 AI 动作时，服务商会收到原文、任务指令和必要的上下文。追问还可能包含当前结果和近期对话。请勿发送敏感内容。")
                if state.settings.setupGateStatus.aiAccessConfigured {
                    Text("当前接收地址  \(state.serviceHost)")
                        .fontWeight(.semibold)
                    Text("如需停止发送，请到 AI 服务页取消勾选授权。已保存的密钥可单独移除。")
                } else {
                    Text("当前未启用 AI 服务。添加表达、收藏和复习都可以在本机完成。")
                }
                Text("密钥保存在 Mac 钥匙串中，仅用于向所选接口验证身份。服务商的保留和删除规则以其隐私政策为准。")
                Button("管理 AI 服务") { state.showSettings(.ai) }
            }
            section("本机学习资料", icon: "internaldrive") {
                Text("收藏、复习卡和自评保存在这台 Mac。开启自动记录后，还会保存查询原文、来源、结果和遇见次数。")
                Text("删除来源前会提示相关复习资料。清空本地学习资料不会删除密钥或服务商已收到的数据。")
                Button("管理历史与收藏") { state.showSettings(.collection) }
            }
            section("联系与反馈", icon: "questionmark.circle") {
                Text("反馈页面公开可见。请勿提交密钥、私人原文或包含个人信息的截图。")
                Link("打开 LingoPeek 问题反馈页", destination: URL(string: "https://github.com/esr2587758/lingopeek/issues")!)
            }
        }
        .buttonStyle(.bordered)
    }

    private func section(_ title: String, icon: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(HubColor.primaryText)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .font(.callout)
        .lineSpacing(3)
        .foregroundStyle(HubColor.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(HubColor.card, in: .rect(cornerRadius: 12))
    }
}
