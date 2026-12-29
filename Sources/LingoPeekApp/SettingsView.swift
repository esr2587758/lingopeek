import AppKit
import Combine
import Carbon.HIToolbox
import LingobarCore
import SwiftUI

struct SettingsView: View {
    @State private var selectedSection: LingobarSettingsSectionID = Self.initialSection
    @State private var settings = AppSettings.makeSettingsSnapshot()
    @State private var toastMessage: String?
    @State private var actionDropTargetID: String?
    @State private var customActionTitle = ""
    @State private var customActionPrompt = ""
    @State private var editingCustomActionID: UUID?
    private let permissionRefreshTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private static var initialSection: LingobarSettingsSectionID {
        let rawValue = ProcessInfo.processInfo.environment["LINGOPEEK_RENDER_SETTINGS_SECTION"] ?? ""
        return LingobarSettingsSectionID(rawValue: rawValue) ?? .general
    }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                sidebar
                mainContent
            }
            .frame(width: 760, height: 680)
            .background {
                ZStack {
                    SettingsColor.windowGradient
                    RadialGradient(
                        colors: [
                            Color(red: 85 / 255, green: 103 / 255, blue: 160 / 255).opacity(0.08),
                            Color.clear
                        ],
                        center: .trailing,
                        startRadius: 80,
                        endRadius: 560
                    )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(SettingsColor.hairline, lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.45), radius: 35, x: 0, y: 24)

            if let toastMessage {
                toast(toastMessage)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(width: 760, height: 680)
        .background(Color.clear)
        .environment(\.colorScheme, .dark)
        .onAppear(perform: refreshSettings)
        .onReceive(NotificationCenter.default.publisher(for: AppSettings.settingsDidChangeNotification)) { _ in
            refreshSettings()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSettings()
        }
        .onReceive(permissionRefreshTimer) { _ in
            guard selectedSection == .permissions else {
                return
            }
            refreshSettings()
        }
    }

    private var sidebar: some View {
        VStack(spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: "gearshape")
                    .font(.system(size: 16, weight: .semibold))
                Text("设置")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
            }
            .frame(height: 28)
            .foregroundStyle(SettingsColor.text)
            .padding(.top, 2)
            .padding(.horizontal, 8)
            .padding(.bottom, 12)

            ForEach(LingobarSettingsSectionDescriptor.all) { section in
                sidebarButton(section)
            }

            Spacer(minLength: 12)

            if !settings.settingsSetupGate.isReady {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text(settings.settingsSetupGate.footerTitle)
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(SettingsColor.warn)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    SettingsColor.warn.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 10)
        .frame(width: 212)
        .background(SettingsColor.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(SettingsColor.hairline)
                .frame(width: 1)
        }
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    sectionContent
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 26)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        let section = LingobarSettingsSectionDescriptor.all.first { $0.id == selectedSection }
            ?? LingobarSettingsSectionDescriptor.all[0]

        return VStack(alignment: .leading, spacing: 2) {
            Text(section.title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(SettingsColor.text)
            Text(section.subtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(SettingsColor.text3)
        }
        .padding(.top, 18)
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, minHeight: 78, maxHeight: 78, alignment: .topLeading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(SettingsColor.hairline)
                .frame(height: 1)
        }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedSection {
        case .general:
            generalSection
        case .ai:
            aiSection
        case .permissions:
            permissionsSection
        case .trigger:
            triggerSection
        case .actions:
            actionsSection
        case .collection:
            collectionSection
        case .about:
            aboutSection
        }
    }

    private var generalSection: some View {
        VStack(spacing: 22) {
            SettingsGroup(title: "启动") {
                LoginItemToggle().padding(14)
                SettingsRow(title: "显示菜单栏图标", description: "在系统菜单栏常驻入口") {
                    SettingsSwitch(isOn: binding(
                        get: \.showMenuBarIcon,
                        set: { AppSettings.saveShowMenuBarIcon($0) }
                    ))
                }
            }

            SettingsGroup(title: "学习窗口强调色") {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 9),
                        GridItem(.flexible(), spacing: 9)
                    ],
                    spacing: 9
                ) {
                    ForEach(LingobarAppearanceScheme.allCases) { scheme in
                        HubAccentChoice(
                            scheme: scheme,
                            isSelected: settings.appearanceScheme == scheme
                        ) {
                            settings.appearanceScheme = scheme
                            AppSettings.saveAppearanceScheme(scheme)
                        }
                    }
                }
                .padding(12)
            }
        }
    }

    private var aiSection: some View {
        AISettingsSection()
    }

    private var permissionsSection: some View {
        VStack(spacing: 22) {
            SettingsGroup(title: "系统权限") {
                SettingsRow(title: "辅助功能 (Accessibility)", description: "读取其它 App 中的选中文本所必需", required: true) {
                    if settings.accessibilityPermissionGranted {
                        SettingsBadge(kind: .ok, title: "已授权", systemName: "checkmark")
                    } else {
                        Button("去授权") {
                            openAccessibilitySettings()
                            refreshSettings()
                            flash("已打开系统设置")
                        }
                        .buttonStyle(SettingsPrimaryButtonStyle())
                    }
                }
                SettingsRow(title: "麦克风", description: "语音输入暂未启用（MVP 不申请该权限）") {
                    SettingsBadge(kind: .muted, title: "未启用", systemName: nil)
                }
            }

            Text("Lingobar 仅在你划词或主动唤起时读取当前选区，不会在后台持续监听。")
                .font(.system(size: 11.5))
                .foregroundStyle(SettingsColor.text3)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)

            if !AppSettings.accessibilityRuntimeIdentityNote.isEmpty {
                Text(AppSettings.accessibilityRuntimeIdentityNote)
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsColor.warn)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 2)
            }
        }
    }

    private var triggerSection: some View {
        VStack(spacing: 22) {
            SettingsGroup(title: "划词唤起") {
                SettingsRow(title: "选中文本后唤起", description: "在任意 App 选中文字即显示 Lingobar（选区优先）") {
                    SettingsSwitch(isOn: binding(
                        get: \.triggerOnSelection,
                        set: { AppSettings.saveTriggerOnSelection($0) }
                    ))
                }
                SettingsRow(title: "显示划词浮标", description: "先冒出小按钮，点击再展开，避免打扰") {
                    SettingsSwitch(isOn: binding(
                        get: \.showSelectionFloatButton,
                        set: { AppSettings.saveShowSelectionFloatButton($0) }
                    ))
                }
            }

            SettingsGroup(title: "快捷键") {
                SettingsRow(title: "输入模式", description: "直接打开输入框，把想法改写成自然英文") {
                    HStack(spacing: 8) {
                        HotKeyRecorder(hotKey: inputHotKeyBinding)
                            .frame(width: 168, height: 28)
                        Button {
                            AppSettings.resetInputHotKey()
                            refreshSettings()
                            flash("输入模式快捷键已恢复默认")
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .buttonStyle(SettingsIconButtonStyle())
                        .help("恢复默认")
                    }
                }
                SettingsRow(title: "选择模式", description: "优先处理当前选区；没有选区时打开最近一次选择历史") {
                    HStack(spacing: 8) {
                        HotKeyRecorder(hotKey: selectionHotKeyBinding)
                            .frame(width: 168, height: 28)
                        Button {
                            AppSettings.resetSelectionHotKey()
                            refreshSettings()
                            flash("选择模式快捷键已恢复默认")
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .buttonStyle(SettingsIconButtonStyle())
                        .help("恢复默认")
                    }
                }
            }
        }
    }

    private var actionsSection: some View {
        VStack(spacing: 22) {
            SettingsGroup(title: "动作顺序") {
                Text("拖动调整 Lingobar 工具条和划词浮标里的语言动作优先级。浮标会取前 5 个结果动作。")
                    .font(.system(size: 12))
                    .foregroundStyle(SettingsColor.text3)
                    .padding(.horizontal, 14)
                    .padding(.top, 11)
                    .padding(.bottom, 2)
                VStack(spacing: 5) {
                    ForEach(settings.actionDescriptors, id: \.id) { action in
                        actionPriorityRow(action)
                            .draggable(action.id)
                            .dropDestination(for: String.self) { items, _ in
                                guard let movingActionID = items.first else {
                                    return false
                                }
                                moveAction(movingActionID, before: action.id)
                                actionDropTargetID = nil
                                return true
                            } isTargeted: { isTargeted in
                                actionDropTargetID = isTargeted ? action.id : nil
                            }
                    }
                }
                .padding(8)
            }

            SettingsGroup(title: editingCustomActionID == nil ? "自定义 Prompt 动作" : "编辑自定义动作") {
                VStack(alignment: .leading, spacing: 12) {
                    SettingsRow(title: "名称", description: "显示在 Lingobar、浮标和历史里") {
                        SettingsTextField(placeholder: "例如：邮件润色", text: $customActionTitle)
                            .frame(width: 260)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Prompt")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(SettingsColor.text)
                        Text("写自然语言指令即可；可使用 {text} 指定文本插入位置，不写也会自动附上当前文本。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(SettingsColor.text3)
                        TextEditor(text: $customActionPrompt)
                            .font(.system(size: 12.5))
                            .foregroundStyle(SettingsColor.text)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 92)
                            .padding(8)
                            .background(SettingsColor.chipHover, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(SettingsColor.hairline, lineWidth: 1)
                            }
                    }
                    .padding(.horizontal, 15)

                    HStack(spacing: 8) {
                        Button(editingCustomActionID == nil ? "新增动作" : "保存修改") {
                            saveCustomPromptAction()
                        }
                        .buttonStyle(SettingsPrimaryButtonStyle())
                        .disabled(customActionTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                            customActionPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if editingCustomActionID != nil || !customActionTitle.isEmpty || !customActionPrompt.isEmpty {
                            Button("清空") {
                                clearCustomPromptDraft()
                            }
                            .buttonStyle(SettingsSecondaryButtonStyle())
                        }
                    }
                    .padding(.horizontal, 15)
                    .padding(.bottom, 14)
                }
                .padding(.top, 4)
            }

            SettingsGroup(title: "默认动作") {
                SettingsRow(title: "选中英文时", description: "打开 Lingobar 的默认动作") {
                    DescriptorActionMenu(
                        actions: settings.resultProducingActionDescriptors,
                        selectedActionID: Binding(
                            get: { settings.defaultEnglishActionID },
                            set: { actionID in saveDefaultEnglishActionID(actionID) }
                        )
                    )
                    .frame(width: 260)
                }
                SettingsRow(title: "选中中文 / 混合时", description: "中文或混合语言默认动作") {
                    DescriptorActionMenu(
                        actions: settings.resultProducingActionDescriptors,
                        selectedActionID: Binding(
                            get: { settings.defaultChineseMixedActionID },
                            set: { actionID in saveDefaultChineseMixedActionID(actionID) }
                        )
                    )
                    .frame(width: 260)
                }
            }
        }
    }

    private var collectionSection: some View {
        VStack(spacing: 22) {
            SettingsGroup(title: "收藏行为") {
                Text("按下「收藏」时，默认收藏的内容。")
                    .font(.system(size: 12))
                    .foregroundStyle(SettingsColor.text3)
                    .padding(.horizontal, 14)
                    .padding(.top, 11)
                    .padding(.bottom, 2)

                ForEach(LingobarCollectionTarget.allCases) { target in
                    RadioCard(
                        title: target.title,
                        description: target.description,
                        isSelected: settings.collectionTarget == target
                    ) {
                        settings.collectionTarget = target
                        AppSettings.saveCollectionTarget(target)
                    }
                }
            }

            SettingsGroup(title: "其它") {
                SettingsRow(title: "自动读取剪贴板", description: "打开输入模式时，自动填入剪贴板内容") {
                    SettingsSwitch(isOn: binding(
                        get: \.autoReadClipboard,
                        set: { AppSettings.saveAutoReadClipboard($0) }
                    ))
                }
            }
        }
    }

    private var aboutSection: some View {
        SettingsGroup {
            VStack(spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(SettingsColor.accentWeak)
                    Image(systemName: "gearshape")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(SettingsColor.accentText)
                }
                .frame(width: 56, height: 56)
                .padding(.bottom, 6)

                Text("Lingobar")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(SettingsColor.text)
                Text(AppVersion.displayString)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(SettingsColor.text3)
                Text("选区优先的英语阅读、表达与记忆工具。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(SettingsColor.text2)
                    .padding(.top, 6)

                HStack(spacing: 18) {
                    LinkLabel(title: "帮助")
                    LinkLabel(title: "反馈")
                }
                .padding(.top, 14)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 30)
            .padding(.horizontal, 20)
        }
    }

    private func sidebarButton(_ section: LingobarSettingsSectionDescriptor) -> some View {
        let isSelected = selectedSection == section.id
        let needsAttention = settings.settingsSetupGate.sectionIDsNeedingAttention.contains(section.id)

        return Button {
            selectedSection = section.id
            refreshSettings()
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? SettingsColor.accent.opacity(0.2) : SettingsColor.chip)
                    Image(systemName: section.symbolName)
                        .font(.system(size: 15, weight: .semibold))
                }
                .frame(width: 26, height: 26)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(section.title)
                            .font(.system(size: 13.5, weight: .semibold))
                        if needsAttention {
                            Circle()
                                .fill(SettingsColor.warn)
                                .frame(width: 6, height: 6)
                        }
                    }
                    Text(section.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? SettingsColor.accentText.opacity(0.7) : SettingsColor.text3)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? SettingsColor.accentText : SettingsColor.text2)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(isSelected ? SettingsColor.accentWeak : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func actionPriorityRow(_ action: LingobarActionDescriptor) -> some View {
        let index = settings.actionOrderIDs.firstIndex(of: action.id) ?? 0
        let isDropTarget = actionDropTargetID == action.id

        return HStack(spacing: 11) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(SettingsColor.text3)
            Text("\(index + 1)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(SettingsColor.text3)
                .frame(width: 14)
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(SettingsColor.chip)
                Image(systemName: action.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SettingsColor.accentText)
            }
            .frame(width: 24, height: 24)
            Text(action.title)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(SettingsColor.text)
            actionNote(for: action)
            Spacer()
            if let custom = action.customPromptAction {
                Button {
                    beginEditing(custom)
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(SettingsIconButtonStyle())
                .help("编辑")
                Button {
                    AppSettings.deleteCustomPromptAction(id: custom.id)
                    if editingCustomActionID == custom.id {
                        clearCustomPromptDraft()
                    }
                    refreshSettings()
                    flash("自定义动作已删除")
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(SettingsIconButtonStyle())
                .help("删除")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(isDropTarget ? SettingsColor.accentWeak : Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(isDropTarget ? SettingsColor.accent : Color.clear, lineWidth: 1)
        }
    }

    @ViewBuilder
    private func actionNote(for action: LingobarActionDescriptor) -> some View {
        if action.isCustomPrompt {
            ActionNote("自定义")
        } else {
            switch action.builtInAction {
            case .translate:
                ActionNote("英文默认")
            case .grammar:
                ActionNote("仅英文")
            case .rewrite:
                ActionNote("中文默认")
            default:
                EmptyView()
            }
        }
    }

    private func moveAction(_ actionID: String, before targetID: String) {
        guard actionID != targetID,
              let fromIndex = settings.actionOrderIDs.firstIndex(of: actionID),
              let toIndex = settings.actionOrderIDs.firstIndex(of: targetID) else {
            return
        }

        let moving = settings.actionOrderIDs.remove(at: fromIndex)
        let adjustedIndex = fromIndex < toIndex ? toIndex - 1 : toIndex
        settings.actionOrderIDs.insert(moving, at: adjustedIndex)
        AppSettings.saveActionOrderIDs(settings.actionOrderIDs)
        refreshSettings()
    }

    private func beginEditing(_ action: CustomPromptAction) {
        editingCustomActionID = action.id
        customActionTitle = action.title
        customActionPrompt = action.promptTemplate
    }

    private func clearCustomPromptDraft() {
        editingCustomActionID = nil
        customActionTitle = ""
        customActionPrompt = ""
    }

    private func saveCustomPromptAction() {
        let existing = editingCustomActionID.flatMap { id in
            settings.customPromptActions.first { $0.id == id }
        }
        let action = CustomPromptAction(
            id: editingCustomActionID ?? UUID(),
            title: customActionTitle,
            promptTemplate: customActionPrompt,
            createdAt: existing?.createdAt ?? Date()
        )
        if AppSettings.saveCustomPromptAction(action) {
            clearCustomPromptDraft()
            refreshSettings()
            flash("自定义动作已保存")
        } else {
            flash("动作名称和 Prompt 不能为空，且名称不能重复")
        }
    }

    private func saveDefaultEnglishActionID(_ actionID: String) {
        guard settings.selectDefaultEnglishActionID(actionID) else {
            return
        }
        AppSettings.saveDefaultEnglishActionID(actionID)
        refreshSettings()
    }

    private func saveDefaultChineseMixedActionID(_ actionID: String) {
        guard settings.selectDefaultChineseMixedActionID(actionID) else {
            return
        }
        AppSettings.saveDefaultChineseMixedActionID(actionID)
        refreshSettings()
    }

    private func binding(
        get keyPath: WritableKeyPath<LingobarSettingsSnapshot, Bool>,
        set persist: @escaping (Bool) -> Void
    ) -> Binding<Bool> {
        Binding {
            settings[keyPath: keyPath]
        } set: { value in
            settings[keyPath: keyPath] = value
            persist(value)
        }
    }

    private var inputHotKeyBinding: Binding<LingobarHotKey> {
        Binding {
            AppSettings.inputHotKey
        } set: { hotKey in
            AppSettings.saveInputHotKey(hotKey)
            refreshSettings()
        }
    }

    private var selectionHotKeyBinding: Binding<LingobarHotKey> {
        Binding {
            AppSettings.selectionHotKey
        } set: { hotKey in
            AppSettings.saveSelectionHotKey(hotKey)
            refreshSettings()
        }
    }

    private func refreshSettings() {
        settings = AppSettings.makeSettingsSnapshot()
    }

    private func flash(_ message: String) {
        withAnimation(.timingCurve(0.22, 0.61, 0.36, 1, duration: 0.18)) {
            toastMessage = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation(.timingCurve(0.22, 0.61, 0.36, 1, duration: 0.18)) {
                if toastMessage == message {
                    toastMessage = nil
                }
            }
        }
    }

    private func toast(_ message: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
            Text(message)
                .font(.system(size: 12.5, weight: .semibold))
        }
        .foregroundStyle(Color(red: 26 / 255, green: 26 / 255, blue: 31 / 255))
        .padding(.horizontal, 15)
        .padding(.vertical, 8)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 15, x: 0, y: 8)
    }

    private func openAccessibilitySettings() {
        guard !AppSettings.isLearningPreview else { return }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

private enum SettingsColor {
    static let accent = Color(red: 110 / 255, green: 139 / 255, blue: 255 / 255)
    static let accentText = Color(red: 170 / 255, green: 182 / 255, blue: 255 / 255)
    static let accentWeak = Color(red: 110 / 255, green: 139 / 255, blue: 255 / 255).opacity(0.16)
    static let text = Color.white.opacity(0.95)
    static let text2 = Color.white.opacity(0.60)
    static let text3 = Color.white.opacity(0.38)
    static let windowGradient = LinearGradient(
        colors: [
            Color(red: 18 / 255, green: 22 / 255, blue: 34 / 255),
            Color(red: 21 / 255, green: 25 / 255, blue: 38 / 255),
            Color(red: 24 / 255, green: 27 / 255, blue: 40 / 255)
        ],
        startPoint: .leading,
        endPoint: .trailing
    )
    static let sidebar = Color.black.opacity(0.18)
    static let hairline = Color.white.opacity(0.09)
    static let chip = Color.white.opacity(0.06)
    static let chipHover = Color.white.opacity(0.11)
    static let blackField = Color.black.opacity(0.22)
    static let ok = Color(red: 79 / 255, green: 208 / 255, blue: 160 / 255)
    static let warn = Color(red: 224 / 255, green: 145 / 255, blue: 92 / 255)
}

private struct SettingsGroup<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let title {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(SettingsColor.text3)
                    .padding(.leading, 2)
            }
            VStack(spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsColor.chip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct SettingsRow<Content: View>: View {
    var title: String
    var description: String?
    var required: Bool
    @ViewBuilder var content: Content

    init(
        title: String,
        description: String? = nil,
        required: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.description = description
        self.required = required
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(SettingsColor.text)
                    if required {
                        Circle()
                            .fill(SettingsColor.warn)
                            .frame(width: 5, height: 5)
                    }
                }
                if let description {
                    Text(description)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsColor.text3)
                        .lineSpacing(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            content
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(SettingsColor.hairline)
                .frame(height: 1)
                .padding(.leading, 15)
        }
    }
}

private struct SettingsSwitch: View {
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(.timingCurve(0.22, 0.61, 0.36, 1, duration: 0.18)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(isOn ? SettingsColor.accent : SettingsColor.chipHover)
                    .frame(width: 42, height: 25)
                Circle()
                    .fill(Color.white)
                    .frame(width: 19, height: 19)
                    .shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: 2)
                    .padding(3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement()
        .accessibilityValue(isOn ? "开启" : "关闭")
    }
}

private struct SettingsMenu<Option: Hashable>: View {
    @Binding var selection: Option
    var options: [Option]
    var title: (Option) -> String

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button(title(option)) {
                    selection = option
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(title(selection))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(SettingsColor.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SettingsColor.text3)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(SettingsColor.chipHover, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(SettingsColor.hairline, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct SettingsTextField: View {
    var placeholder: String
    @Binding var text: String

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 13, design: .monospaced))
            .foregroundStyle(SettingsColor.text)
            .padding(.vertical, 8)
            .padding(.horizontal, 11)
            .background(SettingsColor.chipHover, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(SettingsColor.hairline, lineWidth: 1)
            }
    }
}

private enum SettingsBadgeKind {
    case ok
    case warn
    case muted
}

private struct SettingsBadge: View {
    var kind: SettingsBadgeKind
    var title: String
    var systemName: String?

    var body: some View {
        HStack(spacing: 5) {
            if let systemName {
                Image(systemName: systemName)
                    .font(.system(size: 10, weight: .bold))
            }
            Text(title)
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var foregroundColor: Color {
        switch kind {
        case .ok:
            SettingsColor.ok
        case .warn:
            SettingsColor.warn
        case .muted:
            SettingsColor.text3
        }
    }

    private var backgroundColor: Color {
        switch kind {
        case .ok:
            SettingsColor.ok.opacity(0.16)
        case .warn:
            SettingsColor.warn.opacity(0.14)
        case .muted:
            SettingsColor.chipHover
        }
    }
}

private struct SettingsPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(isEnabled ? .white : SettingsColor.text3)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(buttonFill(configuration), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func buttonFill(_ configuration: Configuration) -> Color {
        guard isEnabled else {
            return SettingsColor.chipHover
        }
        return SettingsColor.accent.opacity(configuration.isPressed ? 0.82 : 1)
    }
}

private struct SettingsInlineButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(isEnabled ? SettingsColor.text3 : SettingsColor.text3.opacity(0.45))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(configuration.isPressed ? SettingsColor.chip : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct SettingsSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(SettingsColor.text2)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(SettingsColor.chipHover.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(SettingsColor.hairline, lineWidth: 1)
            }
    }
}

private struct SettingsIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(isEnabled ? SettingsColor.text2 : SettingsColor.text3.opacity(0.45))
            .frame(width: 24, height: 24)
            .background(configuration.isPressed ? SettingsColor.chipHover : SettingsColor.chip, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct ActionSegmentedControl: View {
    var actions: [LanguageAction]
    @Binding var selection: LanguageAction

    var body: some View {
        HStack(spacing: 2) {
            ForEach(actions) { action in
                Button(action.title) {
                    selection = action
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(selection == action ? .white : SettingsColor.text2)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(selection == action ? SettingsColor.accent : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(3)
        .background(SettingsColor.blackField, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

private struct DescriptorActionMenu: View {
    var actions: [LingobarActionDescriptor]
    @Binding var selectedActionID: String

    private var selectedAction: LingobarActionDescriptor? {
        actions.first { $0.id == selectedActionID }
    }

    var body: some View {
        Menu {
            ForEach(actions, id: \.id) { action in
                Button {
                    selectedActionID = action.id
                } label: {
                    Label(action.title, systemImage: action.symbol)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selectedAction?.symbol ?? "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SettingsColor.accentText)
                Text(selectedAction?.title ?? "选择动作")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(SettingsColor.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SettingsColor.text3)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(SettingsColor.blackField, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct ActionNote: View {
    var title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.system(size: 11))
            .foregroundStyle(SettingsColor.text3)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(SettingsColor.chip, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct RadioCard: View {
    var title: String
    var description: String
    var isSelected: Bool
    var onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    Circle()
                        .stroke(isSelected ? SettingsColor.accent : SettingsColor.text3, lineWidth: 2)
                    if isSelected {
                        Circle()
                            .fill(SettingsColor.accent)
                            .padding(3)
                    }
                }
                .frame(width: 17, height: 17)
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(SettingsColor.text)
                    Text(description)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsColor.text3)
                        .lineSpacing(3)
                }
                Spacer()
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .background(isSelected ? SettingsColor.accentWeak : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(SettingsColor.hairline)
                .frame(height: 1)
                .padding(.leading, 15)
        }
    }
}

private struct LinkLabel: View {
    var title: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "link")
                .font(.system(size: 11, weight: .semibold))
            Text(title)
                .font(.system(size: 12.5))
        }
        .foregroundStyle(SettingsColor.accentText)
    }
}

private struct HotKeyRecorder: NSViewRepresentable {
    @Binding var hotKey: LingobarHotKey

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> HotKeyRecorderButton {
        let button = HotKeyRecorderButton()
        button.bezelStyle = .rounded
        button.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        button.target = context.coordinator
        button.action = #selector(Coordinator.startRecording(_:))
        button.onKeyDown = { [weak coordinator = context.coordinator] event in
            coordinator?.handleKeyDown(event) ?? false
        }
        return button
    }

    func updateNSView(_ button: HotKeyRecorderButton, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updateTitle(button)
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: HotKeyRecorder
        private var isRecording = false
        private weak var activeButton: HotKeyRecorderButton?
        private var keyMonitor: Any?

        init(_ parent: HotKeyRecorder) {
            self.parent = parent
        }

        @objc func startRecording(_ sender: HotKeyRecorderButton) {
            isRecording = true
            activeButton = sender
            installKeyMonitor()
            updateTitle(sender)
            sender.window?.makeFirstResponder(sender)
        }

        func handleKeyDown(_ event: NSEvent) -> Bool {
            guard isRecording else {
                return false
            }

            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return true
            }

            guard let nextHotKey = LingobarHotKey(event: event) else {
                return true
            }

            parent.hotKey = nextHotKey
            stopRecording()
            return true
        }

        func updateTitle(_ button: HotKeyRecorderButton) {
            button.title = isRecording ? "按下快捷键..." : parent.hotKey.displayString
        }

        private func installKeyMonitor() {
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                let handled: Bool = MainActor.assumeIsolated {
                    guard let self else {
                        return false
                    }
                    return self.handleKeyDown(event)
                }
                return handled ? nil : event
            }
        }

        private func stopRecording() {
            isRecording = false
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
            activeButton.map(updateTitle)
        }
    }
}

@MainActor
private final class HotKeyRecorderButton: NSButton {
    var onKeyDown: (@MainActor (NSEvent) -> Bool)?

    override var acceptsFirstResponder: Bool {
        true
    }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onKeyDown?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
