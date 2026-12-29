import AppKit
import LingobarCore
import LingobarUI
import SwiftUI

struct LingobarRootView: View {
    static let recoveryHeight: CGFloat = 316
    static let setupHeight: CGFloat = 360
    private static let mainWidth: CGFloat = 720
    private static let launcherWidth: CGFloat = 216
    private static let followUpPaneWidth: CGFloat = 420
    private static let minimumFollowUpWidth: CGFloat = 280
    private static let followUpGap: CGFloat = 14
    private static let followUpMinimumHeight: CGFloat = 500

    @ObservedObject var viewModel: LingobarViewModel
    @State private var inputHasMarkedText = false
    @FocusState private var followUpComposerHasFocus: Bool
    var onClose: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onOpenAISettings: () -> Void = {}
    var onOpenAccessibility: () -> Void = {}
    var onOpenCollection: (UUID) -> Void = { _ in }
    var onOpenCorpus: (UUID) -> Void = { _ in }
    var onSelectionBodyHeight: ((CGFloat) -> Void)?
    private let actionButtonIconWidth: CGFloat = 17
    private let actionButtonContentWidth: CGFloat = 50
    private let visibleActionSlots = 7

    var body: some View {
        GeometryReader { container in
            let height = min(rootHeight, container.size.height)
            let remainingWidth = container.size.width - mainContentWidth - Self.followUpGap
            let compact = viewModel.isFollowUpOpen && remainingWidth < Self.minimumFollowUpWidth
            HStack(alignment: .top, spacing: Self.followUpGap) {
                if !compact {
                    mainContent.frame(width: mainContentWidth, height: height, alignment: .top)
                }
                if viewModel.isFollowUpOpen {
                    followUpPane(compact: compact)
                        .frame(width: compact ? container.size.width : min(Self.followUpPaneWidth, remainingWidth),
                               height: height)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .frame(idealWidth: rootWidth, idealHeight: rootHeight, alignment: .topLeading)
        .onExitCommand(perform: onClose)
        .animation(.easeOut(duration: 0.18), value: viewModel.isFollowUpOpen)
        .environment(\.colorScheme, .dark)
    }

    private var mainContent: some View {
        VStack(spacing: 8) {
            if viewModel.mode == .setup {
                setupPanel
            } else if viewModel.mode == .launcher {
                selectionLauncher
            } else if viewModel.mode == .selection {
                selectionPill
                resultPanel(showActionBar: true)
            } else {
                inputPill
                if viewModel.isLoading || viewModel.showsResult {
                    inputResultPanel
                }
            }
        }
    }

    private var setupPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.lingoAccentText)
                    .frame(width: 34, height: 34)
                    .background(Color.lingoAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("开始使用划词和改写")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.lingoText)
                    Text("完成这两项设置后，就可以在其他应用里查询英文。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.lingoMuted)
                }
                Spacer()
                inputCloseButton {
                    onClose()
                }
            }

            VStack(spacing: 10) {
                setupRequirementRow(
                    title: "AI 设置",
                    detail: "选择服务商并填写 API Key。翻译和改写时会发送原文。",
                    isComplete: viewModel.setupGateStatus.aiAccessConfigured
                )
                setupRequirementRow(
                    title: "辅助功能权限",
                    detail: "允许 LingoPeek 读取你选中的文字。",
                    isComplete: viewModel.setupGateStatus.accessibilityPermissionGranted
                )
            }

            if !viewModel.setupGateStatus.accessibilityPermissionGranted,
               !AppSettings.accessibilityRuntimeIdentityNote.isEmpty {
                Text("已授权却读不到选区？在「系统设置」中移除旧条目，再添加当前的 LingoPeek。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.lingoAccentText)
                    .help(AppSettings.accessibilityRuntimeIdentityNote)
                    .lineSpacing(3)
                    .padding(.horizontal, 2)
            }

            HStack(spacing: 8) {
                footerButton("打开 AI 设置", systemName: "gearshape", prominent: !viewModel.setupGateStatus.aiAccessConfigured) {
                    onOpenSettings()
                }
                footerButton("打开辅助功能设置", systemName: "accessibility", prominent: viewModel.setupGateStatus.aiAccessConfigured) {
                    onOpenAccessibility()
                }
                Spacer()
            }

            Text("选中英文后按 \(AppSettings.selectionHotKey.displayString) 查看结果，按 \(AppSettings.inputHotKey.displayString) 打开输入框。")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.lingoSubtle)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                surfaceBackground
                dragSurface()
            }
        }
        .clipShape(surfaceShape)
        .overlay(surfaceBorder)
    }

    private var selectionPill: some View {
        ZStack {
            HStack(spacing: 10) {
                ZStack(alignment: .leading) {
                    WindowDragHandle()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        HStack(spacing: 6) {
                            Text(selectionSourceLabel)
                            Circle()
                                .fill(Color.lingoSubtle)
                                .frame(width: 3, height: 3)
                            Text(selectionDocumentLabel)
                        }
                        .lineLimit(1)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.lingoSubtle)
                        .fixedSize(horizontal: true, vertical: false)
                        .allowsHitTesting(false)

                        TextField("", text: Binding(
                            get: { viewModel.selectedText },
                            set: { viewModel.updateSelectedText($0) }
                        ))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.lingoMuted)
                        .lineLimit(1)
                        .onSubmit {
                            viewModel.regenerateCurrentAction()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                HStack(spacing: 2) {
                    dragIcon

                    iconButton(
                        systemName: "pin",
                        help: viewModel.isPinned ? "已固定" : "固定",
                        foreground: viewModel.isPinned ? Color.lingoAccentText : Color.lingoSubtle
                    ) {
                        viewModel.togglePinned()
                    }

                    iconButton(systemName: "gearshape", help: "设置") {
                        onOpenSettings()
                    }

                    iconButton(systemName: "xmark", help: "关闭") {
                        onClose()
                    }
                }
                .padding(2)
                .background(Color.lingoChip, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .padding(.leading, 15)
            .padding(.trailing, 8)
            .padding(.vertical, 7)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(pillBackground)
        .overlay(pillBorder)
    }

    private var selectionLauncher: some View {
        HStack(spacing: 5) {
            ForEach(viewModel.launcherActions, id: \.id) { action in
                Button {
                    viewModel.openFromLauncher(action)
                } label: {
                    LauncherActionIcon(action: action)
                        .frame(width: 30, height: 30)
                        .foregroundStyle(Color.lingoText)
                        .hoverChrome(
                            fill: Color.lingoChip,
                            hoverFill: Color.lingoChipHover,
                            stroke: Color.lingoHairline,
                            hoverStroke: Color.lingoHairlineStrong,
                            cornerRadius: 8
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(action.title)
                .help(action.title)
            }

            iconButton(systemName: "xmark", help: "关闭") {
                onClose()
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: 46)
        .background {
            ZStack {
                pillBackground
                dragSurface()
            }
        }
        .overlay(pillBorder)
    }

    private var inputPill: some View {
        HStack(alignment: .center, spacing: 8) {
            ZStack(alignment: .leading) {
                LingobarInputTextView(
                    text: $viewModel.inputText,
                    onMarkedTextChanged: { inputHasMarkedText = $0 }
                ) {
                    viewModel.submitInput()
                }
                .frame(height: 46)

                if viewModel.inputText.isEmpty && !inputHasMarkedText {
                    Text(inputPlaceholder)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.lingoPlaceholder)
                        .lineLimit(2)
                        .lineSpacing(3)
                        .frame(height: 46, alignment: .center)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: 46, alignment: .topLeading)
            .layoutPriority(1)

            HStack(spacing: 6) {
                Menu {
                    ForEach(viewModel.actions.filter(\.isResultProducing), id: \.id) { action in
                        Button {
                            viewModel.selectInputAction(action)
                        } label: {
                            Label(action.title, systemImage: action.symbol)
                        }
                    }
                } label: {
                    Image(systemName: viewModel.action.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .foregroundStyle(Color.lingoAccentText)
                        .hoverChrome(
                            fill: Color.lingoAccent.opacity(0.12),
                            hoverFill: Color.lingoAccent.opacity(0.20),
                            cornerRadius: 8
                        )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("输入动作：\(viewModel.action.title)")

                inputIconButton(systemName: "gearshape", highlighted: false, dimmed: false, help: "设置") {
                    onOpenSettings()
                }

                inputIconButton(
                    systemName: "arrow.right",
                    highlighted: true,
                    dimmed: viewModel.isLoading || viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    help: viewModel.action.title
                ) {
                    viewModel.submitInput()
                }
                .disabled(viewModel.isLoading || viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                inputCloseButton {
                    onClose()
                }
            }
            .padding(.bottom, 2)
        }
        .padding(.leading, 17)
        .padding(.trailing, 11)
        .padding(.vertical, 10)
        .frame(height: 72)
        .background {
            ZStack {
                pillBackground
                dragSurface()
            }
        }
        .overlay(pillBorder)
    }

    private var inputPlaceholder: String {
        if viewModel.action.builtInAction == .rewrite {
            return "输入中文或英文，按 ↩ 改写成自然英文"
        }
        return "输入内容，按 ↩ 执行「\(viewModel.action.title)」"
    }

    private var inputResultPanel: some View {
        VStack(spacing: 0) {
            panelTitle(viewModel.action.title, shortcut: viewModel.shortcut(for: viewModel.action))
            panelBody(height: 244, scrolls: false)
            if viewModel.canUseResult {
                resultFooter
            }
        }
        .background(surfaceBackground)
        .clipShape(surfaceShape)
        .overlay(surfaceBorder)
        .frame(maxWidth: .infinity)
    }
    private func resultPanel(showActionBar: Bool) -> some View {
        if viewModel.action.builtInAction == .grammar, let grammarResult = viewModel.grammarResult {
            return AnyView(grammarResultPanel(grammarResult))
        }

        return AnyView(genericResultPanel(showActionBar: showActionBar))
    }

    private func grammarResultPanel(_ grammarResult: GrammarResult) -> some View {
        VStack(spacing: 0) {
            actionBar

            ScrollView {
                VStack(spacing: 0) {
                    repeatHint
                        .padding(.horizontal, 18)
                    GrammarResultPanel(
                        result: grammarResult,
                        learningInsightsOverride: viewModel.visibleLearningInsights,
                        readingControls: { AnyView(SentenceAudioButton(text: $0)) },
                        onCollect: grammarCollectionAction
                    )
                }
            }
            if let issue = viewModel.resultIssue {
                recoveryPanel(issue)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 14)
            } else if viewModel.isLoading {
                Label("正在补全语法细节，完成后可收藏和追问。", systemImage: "clock")
                    .font(.callout)
                    .foregroundStyle(Color.lingoMuted)
                    .padding(12)
            } else if viewModel.canUseResult {
                resultFooter
            }
        }
        .background(surfaceBackground)
        .clipShape(surfaceShape)
        .overlay(surfaceBorder)
        .frame(maxWidth: .infinity)
    }

    private var grammarCollectionAction: ((LingobarCollectionFragment) -> Void)? {
        guard viewModel.canUseResult else { return nil }
        return { fragment in collect(fragment) }
    }

    private func genericResultPanel(showActionBar: Bool) -> some View {
        VStack(spacing: 0) {
            if showActionBar {
                actionBar
            }

            panelTitle(
                viewModel.resultIssue == nil && !viewModel.action.isCustomPrompt ? viewModel.result.title : viewModel.action.title,
                shortcut: viewModel.shortcut(for: viewModel.action)
            )
            panelBody(height: viewModel.mode == .selection ? 300 : 124)
            if viewModel.canUseResult {
                resultFooter
            }
        }
        .background(surfaceBackground)
        .clipShape(surfaceShape)
        .overlay(surfaceBorder)
        .frame(maxWidth: .infinity)
    }

    private var actionBar: some View {
        HStack(spacing: 6) {
            ForEach(viewModel.actions.prefix(visibleActionSlots), id: \.id) { action in
                let available = viewModel.isAvailable(action)
                let highlighted = viewModel.isActionHighlighted(action)
                Button {
                    viewModel.perform(action)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: actionSymbol(action, highlighted: highlighted))
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: actionButtonIconWidth)
                        Text(action.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                    }
                    .frame(width: actionButtonContentWidth + (action.isCustomPrompt ? 18 : 0), alignment: .center)
                    .padding(.horizontal, action.isCustomPrompt ? 2 : 11)
                    .padding(.vertical, 7)
                    .foregroundStyle(actionForeground(action, available: available))
                    .hoverChrome(
                        fill: actionFill(action, available: available),
                        hoverFill: actionHoverFill(action, available: available),
                        stroke: actionStroke(action, available: available),
                        hoverStroke: actionHoverStroke(action, available: available),
                        cornerRadius: 9
                    )
                }
                .buttonStyle(.plain)
                .disabled(!available)
                .help(actionHint(for: action, available: available))
                .accessibilityIdentifier("result.action.\(action.id)")
            }
            if viewModel.actions.count > visibleActionSlots {
                moreActionsMenu
            }
            Spacer(minLength: 8)
            if let collectedPhraseID = viewModel.recentCollectedPhraseID {
                collectionLink { onOpenCollection(collectedPhraseID) }
            } else {
                Text(viewModel.status)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.lingoSubtle)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(dragSurface())
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.lingoHairline)
                .frame(height: 1)
        }
    }

    private var moreActionsMenu: some View {
        let more = viewModel.actions.dropFirst(visibleActionSlots)
        let selected = more.first { $0.id == viewModel.action.id }
        return Menu {
            ForEach(more, id: \.id) { action in
                Button {
                    viewModel.perform(action)
                } label: {
                    Label(action.title, systemImage: viewModel.isActionHighlighted(action) ? "checkmark" : action.symbol)
                }
                .disabled(!viewModel.isAvailable(action))
            }
        } label: {
            Text("更多")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected == nil ? Color.lingoMuted : Color.lingoAccentText)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(selected == nil ? Color.lingoChip : Color.lingoAccentWeak, in: RoundedRectangle(cornerRadius: 9))
        .help(selected.map { "当前动作 · \($0.title)" } ?? "更多语言动作")
        .accessibilityIdentifier("result.moreActions")
    }

    private func actionHint(for action: LingobarActionDescriptor, available: Bool) -> String {
        if action.builtInAction == .collect {
            return available ? "保留这条完整历史记录" : "生成结果后可保留整条历史记录"
        }
        if available { return action.title }
        if viewModel.selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "请先输入原文" }
        return "\(action.title)仅支持英文内容"
    }

    private func collectionLink(_ open: @escaping () -> Void) -> some View {
        Button(action: open) {
            Label("已收藏 · 查看", systemImage: "arrow.up.forward.square")
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(Color.lingoAccentText)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .hoverChrome(
                    fill: Color.lingoAccent.opacity(0.10),
                    hoverFill: Color.lingoAccent.opacity(0.16),
                    stroke: Color.lingoAccent.opacity(0.24),
                    hoverStroke: Color.lingoAccent.opacity(0.40),
                    cornerRadius: 7
                )
        }
        .buttonStyle(.plain)
        .help("查看收藏")
    }

    private var resultFooter: some View {
        HStack(spacing: 6) {
            footerIconTextButton("复制", systemName: "doc.on.doc") {
                viewModel.copyResult()
            }
            .help(viewModel.action.builtInAction == .rewrite ? "复制推荐的英文" : "复制主要结果")
            footerIconTextButton("收藏", systemName: "star") {
                _ = viewModel.saveCurrentPhrase()
            }
            .help(AppSettings.collectionTarget == .originalSelection ? "把原文加入收藏" : "把当前表达加入收藏")
            if let message = viewModel.saveFailureMessage {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.lingoText)
            } else if viewModel.mode == .input, let collectedPhraseID = viewModel.recentCollectedPhraseID {
                collectionLink { onOpenCollection(collectedPhraseID) }
            } else if viewModel.mode == .input, viewModel.status == "已复制" {
                Label("已复制", systemImage: "checkmark")
                    .font(.callout)
                    .foregroundStyle(Color.lingoAccentText)
            }
            Spacer(minLength: 12)
            followUpEntryButton()
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(Color.lingoBand)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.lingoHairline)
                .frame(height: 1)
        }
    }

    private func footerIconTextButton(
        _ title: String,
        systemName: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemName)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .frame(height: 30)
            .padding(.horizontal, 10)
            .foregroundStyle(Color.lingoMuted)
            .hoverChrome(
                fill: Color.lingoChip,
                hoverFill: Color.lingoChipHover,
                cornerRadius: 8
            )
        }
        .buttonStyle(.plain)
    }

    private func followUpEntryButton() -> some View {
        Button {
            viewModel.toggleFollowUpPane()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.bubble")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("追问")
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .frame(height: 30)
            .padding(.horizontal, 13)
            .foregroundStyle(viewModel.isFollowUpOpen ? Color.white : Color.lingoAccentText)
            .hoverChrome(
                fill: viewModel.isFollowUpOpen ? Color.lingoAccent : Color.lingoAccentWeak,
                hoverFill: viewModel.isFollowUpOpen ? Color.lingoAccent.opacity(0.92) : Color.lingoAccent.opacity(0.24),
                stroke: viewModel.isFollowUpOpen ? Color.clear : Color.lingoAccent,
                hoverStroke: viewModel.isFollowUpOpen ? Color.clear : Color.lingoAccent,
                cornerRadius: 8
            )
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.canUseFollowUp && !viewModel.isFollowUpOpen)
        .opacity(viewModel.canUseFollowUp || viewModel.isFollowUpOpen ? 1 : 0.45)
        .help(viewModel.isFollowUpOpen ? "收起追问" : "打开追问")
    }

    private func followUpPane(compact: Bool) -> some View {
        VStack(spacing: 0) {
            followUpHeader(compact: compact)
            followUpThread
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            followUpComposer
        }
        .background(surfaceBackground)
        .clipShape(surfaceShape)
        .overlay(surfaceBorder)
    }

    private func followUpHeader(compact: Bool) -> some View {
        HStack(spacing: 9) {
            if compact {
                Button {
                    viewModel.closeFollowUp()
                } label: {
                    Label("返回结果", systemImage: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.lingoAccentText)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("followUp.back")
            }
            HStack(spacing: 7) {
                Image(systemName: "questionmark.bubble")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.lingoAccentText)
                Text("追问")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.lingoText)
            }
            .fixedSize()

            followUpContextChip

            if !compact {
                iconButton(systemName: "xmark", help: "收起追问", foreground: Color.lingoSubtle) {
                    viewModel.closeFollowUp()
                }
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 11)
        .background(dragSurface())
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.lingoHairline)
                .frame(height: 1)
        }
    }

    private var followUpContextChip: some View {
        Button {
            viewModel.toggleFollowUpContextAnchor()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: viewModel.isFollowUpContextAnchored ? "pin" : "pin.slash")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(viewModel.followUpContextKind)
                    .font(.system(size: 11, weight: .semibold))
                    .fixedSize()
                Text(viewModel.followUpContextText)
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(viewModel.isFollowUpContextAnchored ? Color.lingoAccentText : Color.lingoSubtle)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(viewModel.isFollowUpContextAnchored ? Color.lingoAccentWeak : Color.lingoChip)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(
                        viewModel.isFollowUpContextAnchored ? Color.lingoAccent : Color.lingoHairline,
                        style: StrokeStyle(
                            lineWidth: 1,
                            dash: viewModel.isFollowUpContextAnchored ? [] : [4, 3]
                        )
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.canUseFollowUp)
        .accessibilityLabel(viewModel.isFollowUpContextAnchored ? "取消锚定，开启自由会话" : "锚定当前原文和结果，开启新会话")
        .help(viewModel.isFollowUpContextAnchored
            ? "切换到自由提问。会清空当前对话，下一问不带原文和结果。"
            : "切换为带原文和结果的追问。会清空当前对话。")
    }

    private var followUpThread: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !viewModel.canUseFollowUp {
                    Text("当前结果还不能追问。生成完成后，可以继续发送你的问题。")
                        .font(.callout)
                        .foregroundStyle(Color.lingoMuted)
                        .fixedSize(horizontal: false, vertical: true)
                } else if viewModel.hasFollowUpExchange {
                    ForEach(viewModel.followUpThread) { exchange in
                        followUpExchange(exchange)
                    }
                } else {
                    followUpEmptyState
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var followUpEmptyState: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(viewModel.isFollowUpContextAnchored
                ? "关于这次\(viewModel.followUpContextKind)，想继续问点什么？"
                : "你想问什么英语问题？")
                .font(.system(size: 14))
                .foregroundStyle(Color.lingoMuted)
                .lineSpacing(3)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) { followUpSuggestions }.fixedSize()
                VStack(alignment: .leading, spacing: 7) { followUpSuggestions }
            }
        }
    }

    private var followUpSuggestions: some View {
        ForEach(viewModel.followUpSuggestions, id: \.self) { suggestion in
            Button {
                viewModel.submitFollowUp(suggestion)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.lingoAccentText)
                    Text(suggestion)
                        .font(.system(size: 12.5))
                        .lineLimit(2)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .foregroundStyle(Color.lingoMuted)
                .hoverChrome(
                    fill: Color.clear,
                    hoverFill: Color.lingoChip,
                    stroke: Color.lingoHairline,
                    hoverStroke: Color.lingoHairlineStrong,
                    cornerRadius: 9
                )
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isFollowUpLoading)
        }
    }

    private func followUpExchange(_ exchange: LingobarFollowUpExchange) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            followUpUserMessage(exchange.question)
            followUpAssistantMessage(exchange)
        }
    }

    private func followUpUserMessage(_ question: String) -> some View {
        HStack(alignment: .top) {
            Spacer(minLength: 30)
            Text(question)
                .font(.system(size: 14))
                .foregroundStyle(Color.white)
                .lineSpacing(4)
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .background(Color.lingoAccent, in: UnevenRoundedRectangle(
                    topLeadingRadius: 13,
                    bottomLeadingRadius: 13,
                    bottomTrailingRadius: 4,
                    topTrailingRadius: 13,
                    style: .continuous
                ))
        }
    }

    private func followUpAssistantMessage(_ exchange: LingobarFollowUpExchange) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.lingoAccentText)
                .frame(width: 26, height: 26)
                .background(Color.lingoAccentWeak, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 9) {
                if exchange.isLoading && exchange.answer.isEmpty {
                    HStack(spacing: 8) {
                        LingobarSpinner()
                        Text("正在生成追问回答…")
                            .font(.system(size: 13.5))
                            .foregroundStyle(Color.lingoMuted)
                    }
                    .padding(.vertical, 3)
                } else {
                    Text(exchange.answer)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.lingoText)
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let key = exchange.key, !exchange.isLoading {
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text(key.term)
                            .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.lingoAccentText)
                        Text(key.zh)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.lingoMuted)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Color.lingoChip, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if exchange.isSuccessful && viewModel.canUseFollowUp {
                    HStack(spacing: 6) {
                        followUpMiniButton("复制", systemName: "doc.on.doc") {
                            viewModel.copyFollowUpAnswer(exchangeID: exchange.id)
                        }
                        followUpMiniButton("收藏", systemName: "star") {
                            _ = viewModel.collectFollowUpAnswer(exchangeID: exchange.id)
                        }
                    }
                } else if !exchange.isLoading, exchange.id == viewModel.followUpThread.last?.id {
                    HStack(spacing: 6) {
                        if viewModel.followUpDraft.isEmpty || viewModel.followUpDraft == exchange.question {
                            followUpMiniButton("重试", systemName: "arrow.clockwise") {
                                viewModel.submitFollowUp(exchange.question)
                            }
                        }
                        followUpMiniButton("AI 设置", systemName: "gearshape", action: onOpenAISettings)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var followUpComposer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(viewModel.followUpSendScope)
                .font(.system(size: 11))
                .foregroundStyle(Color.lingoMuted)
            followUpInput
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 13)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.lingoHairline)
                .frame(height: 1)
        }
    }

    private var followUpInput: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(followUpComposerPlaceholder, text: $viewModel.followUpDraft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(Color.lingoText)
                .lineLimit(1...3)
                .padding(.vertical, 7)
                .disabled(viewModel.isFollowUpLoading)
                .focused($followUpComposerHasFocus)
                .onChange(of: viewModel.isFollowUpLoading) { wasLoading, isLoading in
                    if wasLoading, !isLoading, let last = viewModel.followUpThread.last,
                       !last.isSuccessful, viewModel.followUpDraft == last.question {
                        followUpComposerHasFocus = true
                    }
                }
                .onSubmit {
                    viewModel.submitFollowUp()
                }

            Button {
                viewModel.submitFollowUp()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.white)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(viewModel.isFollowUpLoading ? Color.lingoChipHover : Color.lingoAccent)
            )
            .disabled(!canSubmitFollowUpButton)
            .opacity(canSubmitFollowUpButton ? 1 : 0.4)
            .accessibilityLabel("发送")
            .help(viewModel.isFollowUpLoading ? "生成中" : "发送 (↩)")
        }
        .padding(8)
        .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Color.lingoHairline, lineWidth: 1)
        )
    }

    private var followUpComposerPlaceholder: String {
        if viewModel.isFollowUpLoading {
            return "正在生成回答…"
        }
        if !viewModel.isFollowUpContextAnchored && !viewModel.hasFollowUpExchange {
            return "输入你的问题…"
        }
        if let suggestion = viewModel.followUpSuggestions.first, !viewModel.hasFollowUpExchange {
            return "追问：\(suggestion)"
        }
        return "继续追问…"
    }

    private var canSubmitFollowUpButton: Bool {
        viewModel.canUseFollowUp && !viewModel.isFollowUpLoading &&
            !viewModel.followUpDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func followUpMiniButton(
        _ title: String,
        systemName: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemName)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .frame(height: 27)
            .padding(.horizontal, 10)
            .foregroundStyle(Color.lingoMuted)
            .hoverChrome(
                fill: Color.lingoChip,
                hoverFill: Color.lingoChipHover,
                cornerRadius: 7
            )
        }
        .buttonStyle(.plain)
    }

    private func panelTitle(_ title: String, shortcut: String) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.lingoAccent)
                .frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.lingoMuted)
                .lineLimit(1)
                .help(title)
            Spacer()
            Text(shortcut)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.lingoSubtle)
        }
        .padding(.top, 13)
        .padding(.horizontal, 18)
        .padding(.bottom, 4)
        .textSelection(.enabled)
    }

    private func panelBody(height: CGFloat, scrolls: Bool = true) -> some View {
        Group {
            if let issue = viewModel.resultIssue {
                recoveryPanel(issue)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
                    .frame(maxHeight: .infinity)
            } else if scrolls {
                ScrollView {
                    panelBodyContent
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                            onSelectionBodyHeight?(height)
                        }
                }
            } else {
                ViewThatFits(in: .vertical) {
                    panelBodyContent.fixedSize(horizontal: false, vertical: true)
                    ScrollView { panelBodyContent }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(minHeight: 130, idealHeight: height, maxHeight: viewModel.usesCompactRecoveryPanel ? .infinity : height)
    }

    private var panelBodyContent: some View {
        VStack(alignment: .leading, spacing: viewModel.action.builtInAction == .nuance ? 6 : 12) {
            if viewModel.isLoading {
                loadingBody
            } else {
                repeatHint
                resultBody
                if shouldShowLearningInsights {
                    learningInsightsSection(viewModel.visibleLearningInsights)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .textSelection(.enabled)
    }

    private func recoveryPanel(_ issue: ResultIssue) -> some View {
        let recipient = AppSettings.aiConfiguration.normalizedBaseURL?.host
        let stopped = issue == .serviceChanged && !AppSettings.aiConfiguration.isUsable
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: issue.isStale ? "arrow.triangle.2.circlepath" : "exclamationmark.circle")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.lingoAccentText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 9) {
                Text(stopped ? "AI 已停用" : (viewModel.grammarResult == nil ? issue.title : "语法细节未能补全"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.lingoText)
                    .accessibilityAddTraits(.isHeader)
                Text(stopped ? "已停止发送。你的原文仍在这里，可以在设置中重新连接。"
                     : (issue == .serviceChanged ? "重新生成时，会把当前原文发给 \(recipient ?? "所选服务")。" : issue.message))
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(Color.lingoMuted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    switch issue {
                    case .unavailable:
                        Button("改用翻译") { viewModel.perform(.translate) }
                            .buttonStyle(.borderedProminent)
                    case let .failure(_, needsSettings):
                        if needsSettings {
                            aiSettingsButton
                            retryButton("重试")
                        } else {
                            retryButton("重试")
                            aiSettingsButton
                        }
                    case .serviceChanged:
                        if !stopped { retryButton("重新生成") }
                        aiSettingsButton
                    case .cancelled, .edited:
                        retryButton("重新生成")
                    }
                }
                .controlSize(.large)
                .padding(.top, 3)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.lingoChip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("result.recovery")
    }

    private func retryButton(_ title: String) -> some View {
        Button {
            viewModel.regenerateCurrentAction()
        } label: {
            Label(title, systemImage: "arrow.clockwise")
        }
        .buttonStyle(.borderedProminent)
        .disabled(!viewModel.isAvailable(viewModel.action) || viewModel.isLoading)
        .accessibilityIdentifier("result.retry")
    }

    private var aiSettingsButton: some View {
        Button("打开 AI 设置", action: onOpenAISettings)
            .buttonStyle(.bordered)
            .accessibilityIdentifier("result.aiSettings")
    }

    @ViewBuilder
    private var repeatHint: some View {
        if viewModel.canUseResult, let hint = viewModel.learningRepeatHint {
            CorpusRepeatHintView(hint: hint, onOpenCorpus: onOpenCorpus)
        }
    }

    private var firstChip: String {
        viewModel.result.chips.first ?? viewModel.result.title
    }

    private func selectableText(
        _ text: String,
        size: CGFloat,
        weight: NSFont.Weight = .regular,
        color: NSColor,
        lineSpacing: CGFloat = 0
    ) -> some View {
        SelectableTextView(
            text: text,
            font: .systemFont(ofSize: size, weight: weight),
            textColor: color,
            lineSpacing: lineSpacing
        )
    }

    private var rootWidth: CGFloat {
        mainContentWidth + (viewModel.isFollowUpOpen ? Self.followUpGap + Self.followUpPaneWidth : 0)
    }

    private var mainContentWidth: CGFloat {
        viewModel.mode == .launcher ? Self.launcherWidth : Self.mainWidth
    }

    private var rootHeight: CGFloat {
        if viewModel.isFollowUpOpen {
            return max(baseRootHeight, Self.followUpMinimumHeight)
        }
        return baseRootHeight
    }

    private var baseRootHeight: CGFloat {
        if viewModel.usesCompactRecoveryPanel { return Self.recoveryHeight }
        return switch viewModel.mode {
        case .setup:
            Self.setupHeight
        case .launcher:
            46
        case .selection:
            if viewModel.action.builtInAction == .grammar, viewModel.grammarResult != nil {
                812
            } else {
                viewModel.isLoading ? 441 : 492
            }
        case .input:
            if viewModel.isLoading {
                287
            } else {
                viewModel.showsResult ? 420 : 72
            }
        }
    }

    private var selectionSourceLabel: String {
        viewModel.selectionSource
    }

    private var selectionDocumentLabel: String {
        switch viewModel.selectionSource {
        case "手动输入": "文本"
        case "入门例句": "示例"
        default: "选区"
        }
    }

    private var translationVariantRows: [LingobarRow] {
        viewModel.presentation.rows
    }

    private var translationNoteRows: [LingobarRow] {
        viewModel.result.rows.filter { row in
            ["重点", "语感", "说明", "备注"].contains(row.label)
        }
    }

    private var shouldShowLearningInsights: Bool {
        viewModel.mode == .selection &&
            !viewModel.visibleLearningInsights.isEmpty &&
            (viewModel.action.builtInAction.map { ![LanguageAction.copy, .collect].contains($0) } ?? true)
    }

    private func collect(_ fragment: LingobarCollectionFragment) {
        _ = viewModel.collectFragment(fragment)
    }

    private func collectableBlock<Content: View>(
        _ fragment: LingobarCollectionFragment,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        CollectableResultBlock(
            fragment: fragment,
            onCollect: collect,
            content: content
        )
    }

    @ViewBuilder
    private var resultBody: some View {
        switch viewModel.action.builtInAction {
        case .translate:
            let expressions = viewModel.readingExpressions
            VStack(spacing: 0) {
                ForEach(Array(translationVariantRows.enumerated()), id: \.offset) { index, row in
                    // Older snapshots sometimes store the same meaning as a separate gloss.
                    if index == 0 || row.label != "释义" || expressions.isEmpty {
                        translationVariant(row, textSize: index == 0 ? 17 : 15)
                    }
                    if index == 0 {
                        expressionRows(expressions)
                    }
                }
                if viewModel.isSingleWordTranslation,
                   let partsOfSpeech = viewModel.result.rows.first(where: { $0.label == "词性" }),
                   !translationVariantRows.contains(partsOfSpeech) {
                    resultRow(partsOfSpeech)
                }
            }
            if !translationNoteRows.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(translationNoteRows.enumerated()), id: \.offset) { _, row in
                        resultRow(row)
                    }
                }
            }
        case .nuance:
            selectableText(viewModel.primaryResultText, size: 17, weight: .semibold, color: .lingoTextColor, lineSpacing: 3)
            expressionRows(viewModel.readingExpressions)
            VStack(spacing: 0) {
                ForEach(Array(viewModel.presentation.rows.enumerated()), id: \.offset) { _, row in
                    resultRow(row)
                }
            }
        case .grammar:
            VStack(spacing: 0) {
                ForEach(viewModel.result.rows, id: \.label) { row in
                    grammarBlock(row)
                }
            }
            if !viewModel.result.defaultCollectionTitle.isEmpty {
                keyCard(title: viewModel.result.defaultCollectionTitle, detail: "可复用句型")
                    .background(Color.lingoAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        case .rewrite:
            collectableBlock(
                LingobarCollectionFragment(
                    title: rewritePrimaryText,
                    note: "主改写",
                    type: "英文",
                    rows: [LingobarRow("主改写", rewritePrimaryText)]
                )
            ) {
                rewritePrimaryCard
            }
            VStack(spacing: 0) {
                ForEach(Array(rewriteVariantRows.enumerated()), id: \.offset) { _, row in
                    rewriteVariant(row)
                }
            }
        case .examples:
            VStack(spacing: 0) {
                ForEach(Array(viewModel.presentation.rows.enumerated()), id: \.offset) { index, row in
                    exampleItem(index: index + 1, row: row)
                }
            }
        case .pronounce:
            let pronounceTitle = viewModel.pronunciationText.isEmpty ? firstChip : viewModel.pronunciationText
            pronunciationControls
            collectableBlock(
                LingobarCollectionFragment(
                    title: pronounceTitle,
                    note: viewModel.result.summary,
                    type: "文本",
                    rows: [LingobarRow("发音", viewModel.result.summary)]
                )
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    selectableText(
                        pronounceTitle,
                        size: 19,
                        weight: .semibold,
                        color: .lingoTextColor
                    )
                    selectableText(
                        viewModel.result.summary,
                        size: 14,
                        color: .lingoAccentTextColor
                    )
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(viewModel.result.rows.enumerated()), id: \.offset) { _, row in
                    resultRow(row)
                }
            }
        case .copy, .collect:
            selectableText(
                viewModel.result.summary,
                size: 15,
                color: .lingoTextColor,
                lineSpacing: 3
            )
        case nil:
            selectableText(
                viewModel.result.summary,
                size: 15,
                color: .lingoTextColor,
                lineSpacing: 3
            )
            VStack(spacing: 0) {
                ForEach(viewModel.result.rows, id: \.label) { row in
                    resultRow(row)
                }
            }
        }
    }

    @ViewBuilder
    private var pronunciationControls: some View {
        if viewModel.canPronounce {
            HStack(spacing: 10) {
                playbackButton(.normal, title: "朗读原文", systemImage: "speaker.wave.2.fill")
                playbackButton(.slow, title: "慢速朗读", systemImage: "tortoise.fill")
                Text("系统英语语音")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.lingoMuted)
            }
            if let message = viewModel.pronunciationError {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(Color.lingoMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pronunciation.unavailable")
            }
        } else {
            Label("请选择英文单词或句子进行朗读。", systemImage: "speaker.slash")
                .font(.callout)
                .foregroundStyle(Color.lingoMuted)
        }
    }

    private func playbackButton(_ speed: PronunciationSpeed, title: String, systemImage: String) -> some View {
        let playing = viewModel.playingPronunciation == speed
        return Button {
            viewModel.togglePronunciation(speed)
        } label: {
            Label(playing ? "停止朗读" : title, systemImage: playing ? "stop.fill" : systemImage)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 102, height: 32)
                .foregroundStyle(Color.lingoAccentText)
                .hoverChrome(
                    fill: playing ? Color.lingoAccent.opacity(0.25) : Color.lingoAccentWeak,
                    hoverFill: Color.lingoAccent.opacity(0.3),
                    stroke: Color.lingoAccent.opacity(0.4),
                    hoverStroke: Color.lingoAccent,
                    cornerRadius: 8
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(speed == .normal ? "pronunciation.normal" : "pronunciation.slow")
    }

    @ViewBuilder
    private func expressionRows(_ expressions: [ReadingExpression]) -> some View {
        if !expressions.isEmpty {
            VStack(spacing: 8) {
                ForEach(expressions) { expression in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 9) {
                                Text(expression.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color.lingoAccentText)
                                Text(expression.meaning)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Color.lingoText)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            if CorpusExpression.key(for: expression.wording) != expression.id {
                                Text("原句中  \(expression.wording)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.lingoMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                        Spacer(minLength: 0)
                        if PronunciationPlayer.canRead(expression.wording) {
                            expressionAudio(expression, .normal)
                            expressionAudio(expression, .slow)
                        }
                        let saved = viewModel.savedReadingID(expression)
                        Button {
                            if let saved {
                                onOpenCollection(saved)
                            } else {
                                viewModel.collectReadingExpression(expression)
                            }
                        } label: {
                            Label(saved == nil ? "收藏" : "已收藏", systemImage: saved == nil ? "star" : "star.fill")
                        }
                        .help(saved == nil ? "收藏 \(expression.title) 和原句" : "在收藏中查看 \(expression.title)")
                        .accessibilityLabel(saved == nil ? "收藏 \(expression.title)" : "在收藏中查看 \(expression.title)")
                        .accessibilityIdentifier("expression.collect.\(expression.id)")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.lingoAccentText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.lingoAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
                }
                if viewModel.speakingExpression != nil, let error = viewModel.pronunciationError {
                    Text(error).font(.callout).foregroundStyle(Color.lingoMuted)
                }
            }
            .padding(.vertical, 3)
        }
    }

    private func expressionAudio(_ expression: ReadingExpression, _ speed: PronunciationSpeed) -> some View {
        let playing = viewModel.speakingExpression == expression.id && viewModel.playingPronunciation == speed
        let label = playing ? "停止" : speed == .slow ? "慢速" : "朗读"
        return Button {
            viewModel.speakExpression(expression, speed: speed)
        } label: {
            Label(label, systemImage: playing ? "stop.fill" : speed == .slow ? "tortoise.fill" : "speaker.wave.2.fill")
        }
        .help("\(label) \(expression.wording)")
        .accessibilityLabel("\(label) \(expression.wording)")
        .accessibilityIdentifier("expression.\(speed == .slow ? "slow" : "normal").\(expression.id)")
    }

    private func resultRow(_ row: LingobarRow) -> some View {
        collectableBlock(
            LingobarCollectionFragment(
                title: row.value,
                note: row.label,
                type: "文本",
                rows: [row]
            )
        ) {
            HStack(alignment: .top, spacing: 12) {
                Text(row.label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.lingoAccentText)
                    .frame(width: 68, alignment: .leading)
                selectableText(
                    row.value,
                    size: 12,
                    color: .lingoMutedColor,
                    lineSpacing: 2
                )
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 8)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.lingoHairline)
                .frame(height: 1)
        }
    }

    private func learningInsightsSection(_ insights: LingobarLearningInsights) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("学习点")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(Color.lingoAccentText)
            .padding(.top, 2)

            HStack(alignment: .top, spacing: 12) {
                learningColumn(
                    icon: "link",
                    title: "固定搭配",
                    rows: insights.collocations.map { collocation in
                        LearningInsightRow(
                            title: collocation.phrase,
                            detail: [collocation.zh, collocation.note].filter { !$0.isEmpty }.joined(separator: " · "),
                            collectionType: "短语",
                            rows: [
                                LingobarRow("释义", collocation.zh),
                                LingobarRow("说明", collocation.note),
                                LingobarRow("例句", collocation.example)
                            ]
                        )
                    }
                )
                learningColumn(
                    icon: "book.closed",
                    title: "常见词组",
                    rows: insights.phrases.map { phrase in
                        LearningInsightRow(
                            title: phrase.en,
                            detail: phrase.zh,
                            collectionType: "短语",
                            rows: [
                                LingobarRow("短语", phrase.en),
                                LingobarRow("释义", phrase.zh)
                            ]
                        )
                    }
                )
                learningColumn(
                    icon: "lightbulb",
                    title: "语法点",
                    rows: insights.grammarPoints.map { point in
                        LearningInsightRow(
                            title: point.title,
                            detail: point.body,
                            collectionType: "句型",
                            rows: [LingobarRow(point.tag, point.body)]
                        )
                    }
                )
            }
        }
        .padding(.top, 2)
        .accessibilityIdentifier("action-learning-insights-\(viewModel.action.id)")
    }

    private func learningColumn(icon: String, title: String, rows: [LearningInsightRow]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Color.lingoMuted)

            if rows.isEmpty {
                Text("暂无")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.lingoSubtle)
            } else {
                ForEach(rows) { row in
                    collectableBlock(
                        LingobarCollectionFragment(
                            title: row.title,
                            note: row.detail,
                            type: row.collectionType,
                            rows: row.rows
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.lingoText)
                                .lineLimit(2)
                            if !row.detail.isEmpty {
                                Text(row.detail)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.lingoSubtle)
                                    .lineLimit(3)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(Color.lingoChip, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func keyCard(title: String, detail: String) -> some View {
        collectableBlock(
            LingobarCollectionFragment(
                title: title,
                note: detail,
                type: "句型",
                rows: [LingobarRow(detail, title)]
            )
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                selectableText(
                    title,
                    size: 14,
                    weight: .semibold,
                    color: .lingoAccentTextColor
                )
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.lingoMuted)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.lingoChip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func grammarBlock(_ row: LingobarRow) -> some View {
        collectableBlock(
            LingobarCollectionFragment(
                title: row.value,
                note: row.label,
                type: "句型",
                rows: [row]
            )
        ) {
            HStack(alignment: .top, spacing: 10) {
                Text(row.label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.lingoAccentText)
                    .frame(width: 56, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    selectableText(
                        row.value,
                        size: 13.5,
                        weight: .medium,
                        color: .lingoTextColor
                    )
                    Text("语法结构")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.lingoSubtle)
                }
            }
        }
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.lingoHairline)
                .frame(height: 1)
        }
    }

    private func rewriteVariant(_ row: LingobarRow) -> some View {
        collectableBlock(
            LingobarCollectionFragment(
                title: row.value,
                note: row.label,
                type: "英文",
                rows: [row]
            )
        ) {
            HStack(alignment: .top, spacing: 10) {
                Text(row.label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.lingoAccentText)
                    .frame(width: 52, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    if let match = viewModel.familiarRewrite, match.row == row {
                        Label("用过的表达 · \(match.expression)", systemImage: "star.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.lingoAccentText)
                            .accessibilityIdentifier("rewrite.familiarExpression")
                    }
                    selectableText(
                        row.value,
                        size: 13.5,
                        color: .lingoMutedColor,
                        lineSpacing: 2
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.lingoHairline)
                .frame(height: 1)
        }
    }

    private var rewritePrimaryCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("推荐")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.lingoAccentText)
            selectableText(
                rewritePrimaryText,
                size: 15,
                weight: .semibold,
                color: .lingoTextColor,
                lineSpacing: 3
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.lingoAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.lingoHairline, lineWidth: 1)
        )
    }

    private var rewritePrimaryText: String { viewModel.primaryResultText }

    private var rewriteVariantRows: [LingobarRow] { viewModel.orderedRewriteVariants }

    private func translationVariant(_ row: LingobarRow, textSize: CGFloat = 15) -> some View {
        let focus = row.label == "释义" ? viewModel.translationFocus : nil
        return collectableBlock(
            LingobarCollectionFragment(
                title: focus?.title ?? row.value,
                note: focus == nil ? row.label : row.value,
                type: focus?.type ?? "文本",
                rows: [row]
            )
        ) {
            HStack(alignment: .top, spacing: 10) {
                Text(focus == nil ? row.label : "本句用法")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.lingoAccentText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.lingoAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                if let focus {
                    Text(focus.title)
                        .font(.system(size: textSize, weight: .semibold))
                        .foregroundStyle(Color.lingoAccentText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                selectableText(
                    row.value,
                    size: textSize,
                    color: .lingoTextColor,
                    lineSpacing: 3
                )
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.lingoHairline)
                .frame(height: 1)
        }
    }

    private func exampleItem(index: Int, row: LingobarRow) -> some View {
        let text = row.value
        return collectableBlock(
            LingobarCollectionFragment(
                title: text,
                note: "例句 \(index)",
                type: "例句",
                rows: [LingobarRow("例句 \(index)", text)]
            )
        ) {
            HStack(alignment: .top, spacing: 9) {
                Text("\(index)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.lingoSubtle)
                    .frame(width: 18, height: 18)
                    .background(Color.lingoChip, in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    if !row.label.isEmpty, !row.label.hasPrefix("例句"), row.label != "结果" {
                        Text(row.label)
                            .font(.caption)
                            .foregroundStyle(Color.lingoAccentText)
                    }
                    selectableText(text, size: 14, color: .lingoTextColor, lineSpacing: 2)
                }
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.lingoHairline)
                .frame(height: 1)
        }
    }

    private func loadingRow(_ text: String) -> some View {
        HStack(spacing: 9) {
            LingobarSpinner()
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Color.lingoSubtle)
            Spacer()
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private var loadingBody: some View {
        if viewModel.action.builtInAction == .grammar {
            grammarLoadingBody
        } else {
            loadingRow("正在生成…")
        }
    }

    private var grammarLoadingBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                LingobarSpinner()
                VStack(alignment: .leading, spacing: 3) {
                    Text("正在解析语法结构…")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color.lingoText)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("通常需要 15-20 秒 · 已等待 \(elapsedLoadingSeconds(now: context.date)) 秒")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.lingoSubtle)
                    }
                }
                Spacer()
            }

            Text("正在生成成分标注、依存关系、层次结构、主干、时态语态和语序对照。你可以直接切换上方动作，旧请求不会覆盖新结果。")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.lingoMuted)
                .lineSpacing(3)

            FlowLayout(items: ["成分标注", "依存关系", "层次结构", "主干提取", "时态语态", "语序对照"], spacing: 7) { item in
                    Text(item)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.lingoAccentText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.lingoAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 4)
    }

    private func elapsedLoadingSeconds(now: Date) -> Int {
        guard let loadingStartedAt = viewModel.loadingStartedAt else {
            return 0
        }
        return max(0, Int(now.timeIntervalSince(loadingStartedAt)))
    }

    private func setupRequirementRow(title: String, detail: String, isComplete: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isComplete ? "checkmark.circle.fill" : "exclamationmark.circle")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isComplete ? Color.green.opacity(0.82) : Color.lingoAccentText)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.lingoText)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.lingoMuted)
            }
            Spacer()
            Text(isComplete ? "已完成" : "待设置")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isComplete ? Color.green.opacity(0.82) : Color.lingoAccentText)
        }
        .padding(12)
        .background(Color.lingoChip, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var surfaceBackground: some View {
        glassBackground(cornerRadius: 16)
    }

    private var surfaceBorder: some View {
        glassBorder(cornerRadius: 16, pinned: viewModel.isPinned)
    }

    private var surfaceShape: some Shape {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }

    private var pillBackground: some View {
        glassBackground(cornerRadius: 13)
    }

    private var pillBorder: some View {
        glassBorder(cornerRadius: 13, pinned: viewModel.isPinned)
    }

    private func glassBackground(cornerRadius: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.lingoGlass)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private func glassBorder(cornerRadius: CGFloat, pinned: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .stroke(pinned ? Color.lingoAccent : Color.lingoHairline, lineWidth: 1)
    }

    private func dragSurface(fill: Color = Color.clear) -> some View {
        ZStack {
            fill
            WindowDragHandle()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func actionForeground(_ action: LingobarActionDescriptor, available: Bool) -> Color {
        guard available else {
            return Color.lingoSubtle.opacity(0.55)
        }
        return viewModel.isActionHighlighted(action) ? Color.lingoAccentText : Color.lingoMuted
    }

    private func actionFill(_ action: LingobarActionDescriptor, available: Bool) -> Color {
        guard available else {
            return Color.clear
        }
        return viewModel.isActionHighlighted(action) ? Color.lingoAccentWeak : Color.clear
    }

    private func actionHoverFill(_ action: LingobarActionDescriptor, available: Bool) -> Color {
        guard available else {
            return Color.clear
        }
        return viewModel.isActionHighlighted(action) ? Color.lingoAccentWeak : Color.lingoChip
    }

    private func actionStroke(_ action: LingobarActionDescriptor, available: Bool) -> Color {
        viewModel.isActionHighlighted(action) || !available ? Color.clear : Color.lingoHairline
    }

    private func actionHoverStroke(_ action: LingobarActionDescriptor, available: Bool) -> Color {
        viewModel.isActionHighlighted(action) || !available ? Color.clear : Color.lingoHairline
    }

    private func actionSymbol(_ action: LingobarActionDescriptor, highlighted: Bool) -> String {
        action.builtInAction == .collect && highlighted ? "bookmark.fill" : action.symbol
    }

    private func iconButton(
        systemName: String,
        help: String,
        foreground: Color = Color.lingoSubtle,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
                .hoverChrome(
                    fill: Color.clear,
                    hoverFill: Color.lingoChipHover,
                    cornerRadius: 7
                )
        }
        .buttonStyle(.plain)
        .foregroundStyle(foreground)
        .help(help)
    }

    private var dragIcon: some View {
        ZStack {
            WindowDragHandle()
            HStack(spacing: 3) {
                ForEach(0..<2, id: \.self) { _ in
                    VStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle()
                                .fill(Color.lingoSubtle)
                                .frame(width: 3, height: 3)
                        }
                    }
                }
            }
                .allowsHitTesting(false)
        }
        .frame(width: 24, height: 24)
        .hoverChrome(fill: Color.clear, hoverFill: Color.lingoChipHover, cornerRadius: 7)
        .help("拖动")
    }

    private func inputIconButton(
        systemName: String,
        highlighted: Bool,
        dimmed: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(highlighted ? Color.white : Color.lingoMuted)
        .hoverChrome(
            fill: highlighted ? Color.lingoAccent : Color.lingoChip,
            hoverFill: highlighted ? Color.lingoAccent.opacity(0.92) : Color.lingoChipHover,
            stroke: Color.clear,
            hoverStroke: highlighted ? Color.clear : Color.white.opacity(0.12),
            cornerRadius: 9
        )
        .opacity(dimmed ? 0.38 : 1)
        .help(help)
    }

    private func inputCloseButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.lingoMuted)
        .hoverChrome(
            fill: Color.clear,
            hoverFill: Color.lingoChipHover,
            cornerRadius: 9
        )
        .help("关闭")
    }

    private func footerButton(
        _ title: String,
        systemName: String,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemName)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
            }
            .frame(height: 30)
            .padding(.horizontal, prominent ? 13 : 11)
            .foregroundStyle(prominent ? Color.white : Color.lingoMuted)
            .hoverChrome(
                fill: prominent ? Color.lingoAccent : Color.lingoChip,
                hoverFill: prominent ? Color.lingoAccent.opacity(0.92) : Color.lingoChipHover,
                stroke: Color.clear,
                hoverStroke: prominent ? Color.clear : Color.white.opacity(0.12),
                cornerRadius: 8
            )
        }
        .buttonStyle(.plain)
    }
}

private extension View {
    func hoverChrome(
        fill: Color,
        hoverFill: Color,
        stroke: Color = Color.clear,
        hoverStroke: Color? = nil,
        cornerRadius: CGFloat
    ) -> some View {
        modifier(
            HoverChrome(
                fill: fill,
                hoverFill: hoverFill,
                stroke: stroke,
                hoverStroke: hoverStroke ?? stroke,
                cornerRadius: cornerRadius
            )
        )
    }
}

private struct LauncherActionIcon: View {
    let action: LingobarActionDescriptor

    @ViewBuilder
    var body: some View {
        switch action.builtInAction {
        case .grammar:
            GrammarLauncherGlyph()
        case .translate:
            TranslationLauncherGlyph()
        case .rewrite:
            RewriteLauncherGlyph()
        case .examples:
            Image(systemName: "quote.bubble")
                .font(.system(size: 14, weight: .semibold))
        case .some:
            Image(systemName: action.symbol)
                .font(.system(size: 13, weight: .semibold))
        case nil:
            PolishLauncherGlyph()
        }
    }
}

private struct GrammarLauncherGlyph: View {
    var body: some View {
        Canvas { context, size in
            let color = Color.lingoText
            var branches = Path()
            branches.move(to: CGPoint(x: size.width / 2, y: 5))
            branches.addLine(to: CGPoint(x: size.width / 2, y: 9))
            branches.addLine(to: CGPoint(x: 4.5, y: 9))
            branches.move(to: CGPoint(x: size.width / 2, y: 9))
            branches.addLine(to: CGPoint(x: size.width - 4.5, y: 9))
            branches.addLine(to: CGPoint(x: size.width - 4.5, y: 13))
            branches.move(to: CGPoint(x: 4.5, y: 9))
            branches.addLine(to: CGPoint(x: 4.5, y: 13))
            context.stroke(
                branches,
                with: .color(color),
                style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
            )

            for rect in [
                CGRect(x: size.width / 2 - 2, y: 1, width: 4, height: 4),
                CGRect(x: 2.5, y: 13, width: 4, height: 4),
                CGRect(x: size.width - 6.5, y: 13, width: 4, height: 4)
            ] {
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 1),
                    with: .color(color)
                )
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

private struct TranslationLauncherGlyph: View {
    var body: some View {
        ZStack {
            languageTile("A")
                .offset(x: -3.5, y: -2.5)
            languageTile("文")
                .offset(x: 3.5, y: 2.5)
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }

    private func languageTile(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 7.5, weight: .bold, design: .rounded))
            .frame(width: 11, height: 11)
            .background(Color.lingoGlass)
            .overlay(
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .stroke(Color.lingoText, lineWidth: 1.25)
            )
    }
}

private struct PolishLauncherGlyph: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            Image(systemName: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .offset(y: -2)
            Capsule()
                .fill(Color.lingoText)
                .frame(width: 13, height: 1.5)
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

private struct RewriteLauncherGlyph: View {
    var body: some View {
        Image(systemName: "pencil.line")
            .font(.system(size: 14, weight: .semibold))
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

private struct HoverChrome: ViewModifier {
    @State private var isHovered = false

    var fill: Color
    var hoverFill: Color
    var stroke: Color
    var hoverStroke: Color
    var cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(isHovered ? hoverFill : fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(isHovered ? hoverStroke : stroke, lineWidth: 1)
            )
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.14), value: isHovered)
    }
}

private struct LingobarSpinner: View {
    @State private var isSpinning = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.lingoChipHover, lineWidth: 2)
            Circle()
                .trim(from: 0.12, to: 0.78)
                .stroke(
                    Color.lingoAccent,
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
        }
        .frame(width: 15, height: 15)
        .onAppear {
            withAnimation(.linear(duration: 0.7).repeatForever(autoreverses: false)) {
                isSpinning = true
            }
        }
    }
}

private struct CollectableResultBlock<Content: View>: View {
    var fragment: LingobarCollectionFragment
    var onCollect: (LingobarCollectionFragment) -> Void
    var content: Content

    @State private var isHovered = false

    init(
        fragment: LingobarCollectionFragment,
        onCollect: @escaping (LingobarCollectionFragment) -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.fragment = fragment
        self.onCollect = onCollect
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)

            ZStack {
                if isHovered {
                    Button {
                        onCollect(fragment)
                    } label: {
                        Image(systemName: "star")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                            .hoverChrome(
                                fill: Color.lingoGlass2,
                                hoverFill: Color.lingoChipHover,
                                stroke: Color.lingoHairline,
                                hoverStroke: Color.lingoAccent.opacity(0.5),
                                cornerRadius: 7
                            )
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.lingoAccentText)
                    .help("收藏")
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
            .frame(width: 28, height: 28, alignment: .top)
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

private struct SelectableTextView: NSViewRepresentable {
    var text: String
    var font: NSFont
    var textColor: NSColor
    var lineSpacing: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> LingobarSelectableNSTextView {
        let textView = LingobarSelectableNSTextView(frame: .zero)
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor(calibratedRed: 0.43, green: 0.55, blue: 1.0, alpha: 0.34),
            .foregroundColor: NSColor.white
        ]
        context.coordinator.applyContent(to: textView)
        return textView
    }

    func updateNSView(_ textView: LingobarSelectableNSTextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.applyContent(to: textView)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView textView: LingobarSelectableNSTextView,
        context: Context
    ) -> CGSize? {
        context.coordinator.parent = self
        context.coordinator.applyContent(to: textView)
        let width = resolvedMeasurementWidth(for: proposal, textView: textView)
        guard let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return CGSize(width: width, height: ceil(font.ascender - font.descender + font.leading))
        }
        if textView.frame.width != width {
            textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
        }
        textContainer.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        let usedHeight = layoutManager.usedRect(for: textContainer).height
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        return CGSize(width: width, height: max(ceil(usedHeight), lineHeight))
    }

    private func resolvedMeasurementWidth(
        for proposal: ProposedViewSize,
        textView: LingobarSelectableNSTextView
    ) -> CGFloat {
        let panelTextWidth = (textView.window?.contentView?.bounds.width).map { contentWidth in
            max(contentWidth - 120, 1)
        }
        let candidates = [
            proposal.width,
            textView.bounds.width,
            panelTextWidth
        ]
        for candidate in candidates {
            if let candidate, candidate.isFinite, candidate > 1 {
                return candidate
            }
        }
        return 600
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: SelectableTextView

        init(_ parent: SelectableTextView) {
            self.parent = parent
        }

        func applyContent(to textView: NSTextView) {
            guard textView.string != parent.text else {
                return
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            paragraph.lineSpacing = parent.lineSpacing
            let attributedText = NSAttributedString(
                string: parent.text,
                attributes: [
                    .font: parent.font,
                    .foregroundColor: parent.textColor,
                    .paragraphStyle: paragraph
                ]
            )
            textView.textStorage?.setAttributedString(attributedText)
        }
    }
}

private final class LingobarSelectableNSTextView: NSTextView {
    override var mouseDownCanMoveWindow: Bool {
        false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

private struct LingobarInputTextView: NSViewRepresentable {
    @Binding var text: String
    var onMarkedTextChanged: (Bool) -> Void
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.autohidesScrollers = true

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(
            containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)

        let textView = LingobarInputNSTextView(frame: .zero, textContainer: textContainer)
        scrollView.documentView = textView

        textView.delegate = context.coordinator
        textView.onMarkedTextChanged = { [weak coordinator = context.coordinator] isMarked in
            coordinator?.setMarkedTextActive(isMarked)
        }
        textView.string = text
        textView.font = .systemFont(ofSize: 15)
        textView.textColor = NSColor(calibratedRed: 0.88, green: 0.88, blue: 0.90, alpha: 1)
        textView.insertionPointColor = NSColor(calibratedRed: 0.55, green: 0.61, blue: 1.0, alpha: 1)
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.textContainerInset = NSSize(width: 0, height: 12)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 46)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self

        guard let textView = scrollView.documentView as? NSTextView else {
            return
        }

        if context.coordinator.shouldApplyExternalText(text, to: textView) {
            textView.string = text
            context.coordinator.didApplyExternalText(text)
        }
        context.coordinator.updateMarkedTextState(textView)
        context.coordinator.centerText(in: textView)

        if !context.coordinator.didFocus {
            context.coordinator.focus(textView)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LingobarInputTextView
        var didFocus = false
        private var markedTextActive = false
        private var isCenteringText = false
        private var lastTextFromTextView: String

        init(_ parent: LingobarInputTextView) {
            self.parent = parent
            self.lastTextFromTextView = parent.text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else {
                return
            }
            syncTextFromTextView(textView)
            centerText(in: textView)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else {
                return
            }
            updateMarkedTextState(textView)
            centerText(in: textView)
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.insertNewline(_:)) else {
                return false
            }
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.shift) || flags.contains(.option) {
                textView.insertText("\n", replacementRange: textView.selectedRange())
                syncTextFromTextView(textView)
                centerText(in: textView)
                return true
            }
            syncTextFromTextView(textView)
            parent.onSubmit()
            return true
        }

        func setMarkedTextActive(_ isActive: Bool) {
            setMarkedTextActive(isActive, forceNotify: true)
        }

        func updateMarkedTextState(_ textView: NSTextView) {
            setMarkedTextActive(textView.hasMarkedText(), forceNotify: textView.string.isEmpty)
        }

        func shouldApplyExternalText(_ text: String, to textView: NSTextView) -> Bool {
            guard !textView.hasMarkedText(), !markedTextActive else {
                return false
            }
            return textView.string != text && text != lastTextFromTextView
        }

        func didApplyExternalText(_ text: String) {
            lastTextFromTextView = text
            setMarkedTextActive(false, forceNotify: text.isEmpty)
        }

        private func syncTextFromTextView(_ textView: NSTextView) {
            let currentText = textView.string
            lastTextFromTextView = currentText
            if parent.text != currentText {
                parent.text = currentText
            }
            updateMarkedTextState(textView)
        }

        private func setMarkedTextActive(_ isActive: Bool, forceNotify: Bool) {
            let changed = markedTextActive != isActive
            markedTextActive = isActive
            if changed || forceNotify {
                parent.onMarkedTextChanged(isActive)
            }
        }

        func centerText(in textView: NSTextView) {
            guard !isCenteringText, textView.bounds.height > 0 else {
                return
            }
            let stableInset = NSSize(width: 0, height: 12)
            guard textView.string.isEmpty else {
                if textView.textContainerInset != stableInset {
                    textView.textContainerInset = stableInset
                }
                return
            }
            guard let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                return
            }

            isCenteringText = true
            defer { isCenteringText = false }

            layoutManager.ensureLayout(for: textContainer)
            let lineHeight = textView.font.map { ceil($0.ascender - $0.descender + $0.leading) } ?? 18
            let usedHeight = max(layoutManager.usedRect(for: textContainer).height, lineHeight)
            let verticalInset = max(4, floor((textView.bounds.height - usedHeight) / 2))
            let currentInset = textView.textContainerInset
            guard abs(currentInset.height - verticalInset) > 0.5 || currentInset.width != 0 else {
                return
            }

            textView.textContainerInset = NSSize(width: 0, height: verticalInset)
        }

        func focus(_ textView: NSTextView, attemptsRemaining: Int = 4) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self, weak textView] in
                guard let self, let textView, !self.didFocus else {
                    return
                }

                if let window = textView.window {
                    self.didFocus = window.makeFirstResponder(textView)
                }

                if !self.didFocus, attemptsRemaining > 0 {
                    self.focus(textView, attemptsRemaining: attemptsRemaining - 1)
                }
            }
        }
    }
}

private struct LearningInsightRow: Identifiable {
    var title: String
    var detail: String
    var collectionType: String
    var rows: [LingobarRow]

    var id: String {
        "\(collectionType)-\(title)-\(detail)"
    }
}

private final class LingobarInputNSTextView: NSTextView {
    var onMarkedTextChanged: ((Bool) -> Void)?

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onMarkedTextChanged?(hasMarkedText())
    }

    override func unmarkText() {
        super.unmarkText()
        onMarkedTextChanged?(hasMarkedText())
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        super.insertText(insertString, replacementRange: replacementRange)
        if hasMarkedText() {
            onMarkedTextChanged?(true)
        }
    }
}

private extension NSColor {
    static let lingoTextColor = NSColor(calibratedWhite: 1.0, alpha: 0.95)
    static let lingoMutedColor = NSColor(calibratedWhite: 1.0, alpha: 0.60)
    static let lingoAccentTextColor = NSColor(calibratedRed: 170 / 255, green: 182 / 255, blue: 1.0, alpha: 1.0)
}
