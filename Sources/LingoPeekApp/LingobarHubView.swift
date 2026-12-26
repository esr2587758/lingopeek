import AppKit
import Combine
import Carbon.HIToolbox
import LingobarCore
import SwiftUI

enum LingobarHubSection: String, CaseIterable, Identifiable {
    case home
    case review
    case corpus
    case collection
    case history
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "学习首页"
        case .review: "复习"
        case .corpus: "语料"
        case .collection: "收藏"
        case .history: "历史"
        case .settings: "设置"
        }
    }

    var subtitle: String {
        switch self {
        case .home: "今日与近七天"
        case .review: "间隔练习"
        case .corpus: "词与原句"
        case .collection: "保存的表达"
        case .history: "近期处理"
        case .settings: "偏好与权限"
        }
    }

    var symbolName: String {
        switch self {
        case .home: "house.fill"
        case .review: "rectangle.on.rectangle"
        case .corpus: "text.book.closed"
        case .collection: "star.fill"
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape.fill"
        }
    }
}

@MainActor
final class LingobarHubState: ObservableObject {
    @Published var selectedSection: LingobarHubSection = .home {
        didSet {
            if selectedSection != oldValue {
                toastToken = UUID()
                toastMessage = nil
            }
        }
    }
    @Published var selectedCorpusID: UUID?
    @Published private(set) var corpus = CorpusIndex(history: [], collection: [])
    @Published private(set) var lookups: [CorpusLookup] = []
    @Published var collectionItems: [LingobarHubLibraryItem] = []
    @Published var historyItems: [LingobarHubLibraryItem] = []
    @Published var selectedCollectionID: UUID?
    @Published var selectedHistoryID: UUID?
    @Published var collectionQuery = ""
    @Published var collectionFilter = LingobarHubItemFilter.all
    @Published var selectedSettingsSectionID: LingobarSettingsSectionID = LingobarHubState.initialSettingsSectionID()
    @Published var settings = AppSettings.makeSettingsSnapshot()
    @Published var tokenDraft = ""
    @Published var revealToken = false
    @Published var toastMessage: String?

    let learning: LearningSharedData
    var onDeleteLearningContent: ((String?) -> Void)?
    private var toastToken = UUID()

    init(learning: LearningSharedData = LearningSharedData()) {
        self.learning = learning
        refresh()
    }

    var growthDashboard: GrowthDashboard {
        learning.dashboard(corpus: corpus, lookups: lookups, collection: collectionItems, history: historyItems)
    }

    private static func initialSettingsSectionID() -> LingobarSettingsSectionID {
        let rawValue = ProcessInfo.processInfo.environment["LINGOPEEK_OPEN_HUB_SETTINGS_SECTION"] ?? ""
        return LingobarSettingsSectionID(rawValue: rawValue) ?? .general
    }

    var selectedItem: LingobarHubLibraryItem? {
        switch selectedSection {
        case .collection:
            filteredCollectionItems.first { $0.id == selectedCollectionID } ?? filteredCollectionItems.first
        case .home, .review, .corpus, .history, .settings:
            nil
        }
    }

    var filteredCollectionItems: [LingobarHubLibraryItem] {
        filtered(collectionItems, filter: collectionFilter, query: collectionQuery)
    }

    var collectionTypeOptions: [LingobarHubItemFilter] {
        filterOptions(for: collectionItems)
    }

    var trimmedTokenDraft: String {
        tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasPendingTokenDraft: Bool {
        !trimmedTokenDraft.isEmpty
    }

    var isSavedTokenConfigured: Bool {
        !settings.apiToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var tokenFieldPlaceholder: String {
        isSavedTokenConfigured ? "已配置，输入新 API Key 可替换" : "sk-..."
    }

    var tokenStatusTitle: String {
        if hasPendingTokenDraft && isSavedTokenConfigured {
            return "待替换"
        }
        if hasPendingTokenDraft {
            return "待保存"
        }
        return isSavedTokenConfigured ? "已配置" : "未配置"
    }

    func refresh() {
        refreshLibrary()
        refreshSettings()
    }

    func refreshLibrary() {
        do {
            let phrases = try learning.phrases.load()
            let records = try learning.history.load()
            collectionItems = LingobarHubLibrary.collectionItems(from: phrases)
                .sorted { $0.createdAt > $1.createdAt }
            historyItems = LingobarHubLibrary.historyItems(from: records)
                .sorted { $0.updatedAt > $1.updatedAt }
            let loadedLookups = (try? learning.lookups.load()) ?? []
            if lookups != loadedLookups { lookups = loadedLookups }
            corpus = CorpusIndex(history: records, collection: phrases, lookups: loadedLookups)
            if selectedCollectionID == nil || !collectionItems.contains(where: { $0.id == selectedCollectionID }) {
                selectedCollectionID = collectionItems.first?.id
            }
            if selectedHistoryID == nil || !historyItems.contains(where: { $0.id == selectedHistoryID }) {
                selectedHistoryID = historyItems.first?.id
            }
        } catch {
            flash("读取资料失败")
        }
    }

    func refreshSettings() {
        settings = AppSettings.makeSettingsSnapshot()
    }

    func select(_ item: LingobarHubLibraryItem) {
        switch item.kind {
        case .collection:
            selectedCollectionID = item.id
        case .history:
            selectedHistoryID = item.id
        }
    }

    func copy(_ item: LingobarHubLibraryItem) {
        let pasteboard = AppSettings.actionPasteboard
        pasteboard.clearContents()
        pasteboard.setString(item.copyText.isEmpty ? item.visibleText : item.copyText, forType: .string)
        flash("已复制")
    }

    func delete(_ item: LingobarHubLibraryItem) {
        do {
            try learning.delete(item)
            onDeleteLearningContent?(item.sourceText)
            refreshLibrary()
            flash("已删除")
        } catch {
            refreshLibrary()
            flash("删除失败")
        }
    }

    func clearLearningData() {
        do {
            try learning.clear()
            onDeleteLearningContent?(nil)
            selectedCorpusID = nil
            flash("已清空本地学习资料")
        } catch {
            onDeleteLearningContent?(nil)
            flash("未能清空全部资料，请重试")
        }
        refreshLibrary()
    }

    func showCorpus(_ id: UUID?) {
        selectedCorpusID = id
        selectedSection = .corpus
    }

    func startReview() {
        selectedSection = .review
        learning.review.startPractice()
    }

    func openGrowthSource(_ source: GrowthSource) {
        switch source.id.kind {
        case .corpus:
            showCorpus(source.id.recordID)
        case .collection:
            collectionQuery = ""
            collectionFilter = .all
            selectedCollectionID = source.id.recordID
            selectedSection = .collection
        case .history:
            selectedHistoryID = source.id.recordID
            selectedSection = .history
        }
    }

    func addCorpusToReview(_ entry: CorpusEntry, _ context: CorpusContext?) {
        let material = learning.material(for: entry, selected: context)
        let queued = learning.review.snapshot.card(for: material) != nil
        if learning.review.enqueue(material) {
            flash(queued ? "此表达已在复习队列" : "已加入复习")
        } else {
            flash("加入复习失败，可重试")
        }
    }

    func saveHistoryItem(_ item: LingobarHubLibraryItem) {
        do {
            _ = try learning.history.setSaved(id: item.id)
            selectedHistoryID = item.id
            refreshLibrary()
            flash("已保存")
        } catch {
            flash("保存失败")
        }
    }

    func saveLaunchAtLogin(_ value: Bool) {
        settings.launchAtLogin = value
        AppSettings.saveLaunchAtLogin(value)
        refreshSettings()
    }

    func saveShowMenuBarIcon(_ value: Bool) {
        settings.showMenuBarIcon = value
        AppSettings.saveShowMenuBarIcon(value)
        refreshSettings()
    }

    func saveAppearanceScheme(_ scheme: LingobarAppearanceScheme) {
        settings.appearanceScheme = scheme
        AppSettings.saveAppearanceScheme(scheme)
        refreshSettings()
    }

    func saveAIProvider(_ provider: LingobarAIProvider) {
        settings.selectAIProvider(provider)
        AppSettings.saveAIProvider(provider)
        AppSettings.saveModel(settings.model)
        AppSettings.saveBaseURL(settings.baseURLString)
        refreshSettings()
    }

    func saveModel(_ model: String) {
        settings.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        AppSettings.saveModel(settings.model)
        refreshSettings()
    }

    func saveBaseURL(_ baseURL: String) {
        settings.baseURLString = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        AppSettings.saveBaseURL(settings.baseURLString)
        refreshSettings()
    }

    func saveTokenDraft() {
        guard hasPendingTokenDraft else {
            return
        }
        AppSettings.saveAPIToken(trimmedTokenDraft)
        tokenDraft = ""
        refreshSettings()
        flash("API Key 已保存")
    }

    func clearToken() {
        AppSettings.deleteAPIToken()
        tokenDraft = ""
        refreshSettings()
        flash("API Key 已清除")
    }

    func saveTriggerOnSelection(_ value: Bool) {
        settings.triggerOnSelection = value
        AppSettings.saveTriggerOnSelection(value)
        refreshSettings()
    }

    func saveShowSelectionFloatButton(_ value: Bool) {
        settings.showSelectionFloatButton = value
        AppSettings.saveShowSelectionFloatButton(value)
        refreshSettings()
    }

    func resetHotKey() {
        AppSettings.resetInputHotKey()
        refreshSettings()
        flash("快捷键已重置")
    }

    func saveHotKey(_ hotKey: LingobarHotKey) {
        AppSettings.saveInputHotKey(hotKey)
        refreshSettings()
        flash("快捷键已保存")
    }

    func resetSelectionHotKey() {
        AppSettings.resetSelectionHotKey()
        refreshSettings()
        flash("选择模式快捷键已重置")
    }

    func saveSelectionHotKey(_ hotKey: LingobarHotKey) {
        AppSettings.saveSelectionHotKey(hotKey)
        refreshSettings()
        flash("选择模式快捷键已保存")
    }

    func moveAction(_ action: LanguageAction, offset: Int) {
        guard let index = settings.actionOrder.firstIndex(of: action) else {
            return
        }
        let newIndex = index + offset
        guard settings.actionOrder.indices.contains(newIndex) else {
            return
        }
        settings.actionOrder.swapAt(index, newIndex)
        AppSettings.saveActionOrder(settings.actionOrder)
        refreshSettings()
    }

    func moveAction(_ action: LingobarActionDescriptor, offset: Int) {
        guard let index = settings.actionOrderIDs.firstIndex(of: action.id) else {
            return
        }
        let newIndex = index + offset
        guard settings.actionOrderIDs.indices.contains(newIndex) else {
            return
        }
        settings.actionOrderIDs.swapAt(index, newIndex)
        AppSettings.saveActionOrderIDs(settings.actionOrderIDs)
        refreshSettings()
    }

    func saveDefaultEnglishAction(_ action: LanguageAction) {
        guard settings.selectDefaultEnglishAction(action) else {
            return
        }
        AppSettings.saveDefaultEnglishAction(action)
        refreshSettings()
    }

    func saveDefaultChineseMixedAction(_ action: LanguageAction) {
        guard settings.selectDefaultChineseMixedAction(action) else {
            return
        }
        AppSettings.saveDefaultChineseMixedAction(action)
        refreshSettings()
    }

    func saveDefaultEnglishActionID(_ actionID: String) {
        guard settings.selectDefaultEnglishActionID(actionID) else {
            return
        }
        AppSettings.saveDefaultEnglishActionID(actionID)
        refreshSettings()
    }

    func saveDefaultChineseMixedActionID(_ actionID: String) {
        guard settings.selectDefaultChineseMixedActionID(actionID) else {
            return
        }
        AppSettings.saveDefaultChineseMixedActionID(actionID)
        refreshSettings()
    }

    func saveCustomPromptAction(_ action: CustomPromptAction) -> Bool {
        guard AppSettings.saveCustomPromptAction(action) else {
            flash("动作名称和 Prompt 不能为空，且名称不能重复")
            return false
        }
        refreshSettings()
        flash("自定义动作已保存")
        return true
    }

    func deleteCustomPromptAction(id: UUID) {
        AppSettings.deleteCustomPromptAction(id: id)
        refreshSettings()
        flash("自定义动作已删除")
    }

    func saveCollectionTarget(_ target: LingobarCollectionTarget) {
        settings.collectionTarget = target
        AppSettings.saveCollectionTarget(target)
        refreshSettings()
    }

    func saveAutoReadClipboard(_ value: Bool) {
        settings.autoReadClipboard = value
        AppSettings.saveAutoReadClipboard(value)
        refreshSettings()
    }

    private func filtered(
        _ items: [LingobarHubLibraryItem],
        filter: LingobarHubItemFilter,
        query: String
    ) -> [LingobarHubLibraryItem] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { item in
            let matchesFilter = filter.matches(item)
            guard matchesFilter, !normalizedQuery.isEmpty else {
                return matchesFilter
            }
            return [
                item.title,
                item.visibleText,
                item.note,
                item.itemType,
                item.source,
                item.actionTitle
            ].contains { $0.lowercased().contains(normalizedQuery) }
        }
    }

    private func filterOptions(for items: [LingobarHubLibraryItem]) -> [LingobarHubItemFilter] {
        let typeOptions = Array(Set(items.map(\.itemType)))
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted()
            .map(LingobarHubItemFilter.type)
        return [.all] + typeOptions
    }

    private func flash(_ message: String) {
        let token = UUID()
        toastToken = token
        toastMessage = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if toastToken == token {
                toastMessage = nil
            }
        }
    }
}

enum LingobarHubItemFilter: Equatable, Identifiable {
    case all
    case type(String)

    var id: String {
        switch self {
        case .all: "all"
        case let .type(type): "type-\(type)"
        }
    }

    var title: String {
        switch self {
        case .all: "全部"
        case let .type(type): type
        }
    }

    func matches(_ item: LingobarHubLibraryItem) -> Bool {
        switch self {
        case .all:
            true
        case let .type(type):
            item.itemType == type
        }
    }
}

struct LingobarHubView: View {
    @ObservedObject var state: LingobarHubState
    var onClose: () -> Void
    var onOpenAccessibility: () -> Void
    var onRelaunch: (LingobarHubLibraryItem) -> Void
    var onPreviewSelection: ((String) -> Void)?

    @Environment(\.colorScheme) private var scheme

    private let sidebarWidth: CGFloat = 188
    private let detailWidth: CGFloat = 320
    private let libraryRefreshTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    private let permissionRefreshTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        let readingPalette = state.selectedSection == .corpus ? HubReadingPalette(scheme: scheme) : nil
        let windowShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return ZStack(alignment: .topTrailing) {
            HStack(spacing: 0) {
                HubSidebar(
                    selectedSection: $state.selectedSection,
                    collectionCount: state.collectionItems.count,
                    historyCount: state.historyItems.count,
                    reviewCount: state.learning.review.dueCount,
                    isSetupReady: onPreviewSelection != nil || state.settings.settingsSetupGate.isReady,
                    onClose: onClose,
                    readingPalette: readingPalette
                )
                .frame(width: readingPalette == nil ? sidebarWidth : sidebarWidth + 10)
                .padding(.top, 10)
                .padding(.bottom, 10)
                .padding(.leading, readingPalette == nil ? 10 : 0)

                Rectangle()
                    .fill(readingPalette?.line ?? HubColor.hairline)
                    .frame(width: 1)
                    .padding(.vertical, readingPalette == nil ? 20 : 0)
                    .accessibilityHidden(true)

                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(readingPalette == nil ? [.top, .bottom, .trailing] : [], 10)
            }

            if let toastMessage = state.toastMessage {
                Text(toastMessage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(0.72))
                    )
                    .padding(.top, 18)
                    .padding(.trailing, 22)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(readingPalette?.sidebar ?? HubColor.window)
        .clipShape(windowShape)
        .overlay {
            windowShape
                .strokeBorder(readingPalette?.line ?? HubColor.hairline)
                .allowsHitTesting(false)
        }
        .onAppear {
            state.refresh()
        }
        .onReceive(libraryRefreshTimer) { _ in
            state.refreshLibrary()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.refreshSettings()
        }
        .onReceive(permissionRefreshTimer) { _ in
            guard state.selectedSection == .settings,
                  state.selectedSettingsSectionID == .permissions else {
                return
            }
            state.refreshSettings()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state.selectedSection {
        case .home:
            VStack(spacing: 0) {
                if let onPreviewSelection {
                    HStack {
                        Text("离线预览")
                            .font(.caption)
                            .foregroundStyle(HubColor.secondaryText)
                        Spacer()
                        Menu {
                            ForEach(LearningSharedPreview.examples, id: \.self) { example in
                                Button(example) { onPreviewSelection(example) }
                            }
                        } label: {
                            Label("模拟划词", systemImage: "cursorarrow.rays")
                        }
                        .fixedSize()
                        .accessibilityIdentifier("learning.preview.selection")
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                }
                GrowthHomeView(
                    dashboard: state.growthDashboard,
                    onStartReview: state.startReview,
                    onOpenSource: state.openGrowthSource,
                    onBrowseCollection: { state.selectedSection = .collection },
                    onBrowseCorpus: { state.showCorpus(nil) }
                )
            }
        case .review:
            ReviewView(model: state.learning.review)
                .environment(\.colorScheme, .dark)
        case .corpus:
            CorpusView(
                index: state.corpus,
                selectedEntryID: state.selectedCorpusID,
                onRevisit: revisit,
                onAddToReview: state.addCorpusToReview
            )
        case .collection:
            LibraryPane(
                title: "收藏",
                subtitle: "把常用表达沉淀成可复用素材。",
                query: $state.collectionQuery,
                selectedFilter: $state.collectionFilter,
                filters: state.collectionTypeOptions,
                items: state.filteredCollectionItems,
                selectedID: state.selectedCollectionID,
                emptyTitle: "还没有收藏",
                emptySubtitle: "在 Lingobar 里点收藏后会出现在这里。",
                detailWidth: detailWidth,
                onSelect: state.select,
                onCopy: state.copy,
                onDelete: state.delete,
                onRelaunch: onRelaunch,
                onCollect: nil,
                reviewButton: { item in
                    ReviewEnqueueButton(
                        model: state.learning.review,
                        material: state.learning.material(for: item, in: state.corpus)
                    )
                }
            )
        case .history:
            HubHistoryPane(
                items: state.historyItems,
                selectedID: state.selectedHistoryID,
                onSelect: state.select,
                onCopy: state.copy,
                onOpen: onRelaunch,
                onSave: state.saveHistoryItem,
                onDelete: state.delete
            )
        case .settings:
            HubSettingsPane(
                state: state,
                onOpenAccessibility: onOpenAccessibility
            )
        }
    }

    private func revisit(_ reference: CorpusReference) {
        state.refreshLibrary()
        let item: LingobarHubLibraryItem? = switch reference {
        case .history(let id): state.historyItems.first { $0.id == id }
        case .collection(let id): state.collectionItems.first { $0.id == id }
        }
        guard let item else { return }
        if item.resultSnapshots.isEmpty {
            state.openGrowthSource(
                GrowthSource(id: .init(kind: item.kind == .history ? .history : .collection, recordID: item.id), text: item.title)
            )
        } else {
            onRelaunch(item)
        }
    }
}

private struct HubSidebar: View {
    @Binding var selectedSection: LingobarHubSection
    var collectionCount: Int
    var historyCount: Int
    var reviewCount: Int
    var isSetupReady: Bool
    var onClose: () -> Void
    var readingPalette: HubReadingPalette?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Circle()
                    .fill(readingPalette?.emphasis ?? HubColor.accent)
                    .frame(width: 28, height: 28)
                    .overlay(
                        Text("L")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lingobar")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(readingPalette == nil ? HubColor.primaryText : .primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text("Hub")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(readingPalette == nil ? HubColor.secondaryText : .secondary)
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                HubIconButton(
                    systemName: "xmark", help: "关闭", action: onClose, readingPalette: readingPalette
                )
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)

            VStack(alignment: .leading, spacing: 7) {
                HubSectionLabel("学习", readingPalette: readingPalette)
                ForEach([LingobarHubSection.home, .review, .corpus]) { section in
                    HubSidebarButton(
                        section: section,
                        count: section == .review && reviewCount > 0 ? reviewCount : nil,
                        isSelected: selectedSection == section,
                        readingPalette: readingPalette
                    ) {
                        selectedSection = section
                    }
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                HubSectionLabel("我的内容", readingPalette: readingPalette)
                HubSidebarButton(
                    section: .collection,
                    count: collectionCount,
                    isSelected: selectedSection == .collection,
                    readingPalette: readingPalette
                ) {
                    selectedSection = .collection
                }
                HubSidebarButton(
                    section: .history,
                    count: historyCount,
                    isSelected: selectedSection == .history,
                    readingPalette: readingPalette
                ) {
                    selectedSection = .history
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                HubSectionLabel("应用", readingPalette: readingPalette)
                HubSidebarButton(
                    section: .settings,
                    count: nil,
                    isSelected: selectedSection == .settings,
                    readingPalette: readingPalette
                ) {
                    selectedSection = .settings
                }
            }

            Spacer()

            HStack(spacing: 8) {
                Circle()
                    .fill(isSetupReady ? HubColor.ok : HubColor.warn)
                    .frame(width: 8, height: 8)
                Text(isSetupReady ? "已就绪" : "需完成必填项")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(readingPalette == nil ? HubColor.secondaryText : .secondary)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, readingPalette == nil ? 6 : 13)
    }
}

private struct HubSidebarButton: View {
    var section: LingobarHubSection
    var count: Int?
    var isSelected: Bool
    var readingPalette: HubReadingPalette?
    var action: () -> Void

    private var secondaryText: Color { readingPalette == nil ? HubColor.secondaryText : .secondary }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: section.symbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isSelected ? (readingPalette?.accent ?? HubColor.accentText) : secondaryText)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(readingPalette == nil ? HubColor.primaryText : .primary)
                    Text(section.subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(readingPalette == nil ? HubColor.tertiaryText : .secondary)
                }
                Spacer(minLength: 4)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isSelected ? (readingPalette?.accent ?? HubColor.accentText) : secondaryText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(readingPalette?.paper ?? HubColor.chip))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? (readingPalette?.selection ?? HubColor.selectedFill) : .clear)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .padding(.horizontal, 2)
    }
}

private struct HubHistoryPane: View {
    var items: [LingobarHubLibraryItem]
    var selectedID: UUID?
    var onSelect: (LingobarHubLibraryItem) -> Void
    var onCopy: (LingobarHubLibraryItem) -> Void
    var onOpen: (LingobarHubLibraryItem) -> Void
    var onSave: (LingobarHubLibraryItem) -> Void
    var onDelete: (LingobarHubLibraryItem) -> Void

    private var historyRows: [HubHistoryDisplayRow] {
        items.map(HubHistoryDisplayRow.init)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("历史")
                        .font(.system(size: 23, weight: .bold))
                        .foregroundStyle(HubColor.primaryText)
                    Text("自动记录选中过的句子，最近 50 条完整快照。")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(HubColor.secondaryText)
                }
                Spacer()
            }
            .padding(.top, 16)
            .padding(.horizontal, 18)

            if items.isEmpty {
                HubEmptyState(title: "暂无历史", subtitle: "完成一次 AI 动作后会自动记录。")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(historyRows) { item in
                            HubHistoryRow(
                                item: item,
                                isSelected: selectedID == item.id,
                                onSelect: select,
                                onCopy: copy,
                                onOpen: open,
                                onSave: save,
                                onDelete: delete
                            )
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func item(with id: UUID) -> LingobarHubLibraryItem? {
        items.first { $0.id == id }
    }

    private func select(_ id: UUID) {
        guard let item = item(with: id) else {
            return
        }
        onSelect(item)
    }

    private func copy(_ id: UUID) {
        guard let item = item(with: id) else {
            return
        }
        onCopy(item)
    }

    private func open(_ id: UUID) {
        guard let item = item(with: id) else {
            return
        }
        onOpen(item)
    }

    private func save(_ id: UUID) {
        guard let item = item(with: id) else {
            return
        }
        onSave(item)
    }

    private func delete(_ id: UUID) {
        guard let item = item(with: id) else {
            return
        }
        onDelete(item)
    }
}

private struct HubHistoryDisplayRow: Identifiable {
    var id: UUID
    var displayTitle: String
    var updatedAtText: String
    var source: String
    var isSaved: Bool

    init(item: LingobarHubLibraryItem) {
        id = item.id
        displayTitle = [
            item.sourceText,
            item.title,
            item.visibleText
        ]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "历史记录"
        updatedAtText = item.updatedAt.hubRelativeString
        source = item.source
        isSaved = item.isSaved
    }
}

private struct HubHistoryRow: View {
    var item: HubHistoryDisplayRow
    var isSelected: Bool
    var onSelect: (UUID) -> Void
    var onCopy: (UUID) -> Void
    var onOpen: (UUID) -> Void
    var onSave: (UUID) -> Void
    var onDelete: (UUID) -> Void

    @State private var isHovered = false

    private var rowFill: Color {
        return isHovered ? HubColor.selectedFill : HubColor.card
    }

    private var rowStroke: Color {
        return isHovered ? HubColor.accent.opacity(0.5) : HubColor.hairline
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if item.isSaved {
                        HubBadge(title: "已保存", tint: HubColor.ok)
                    }
                    Text(item.updatedAtText)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(HubColor.tertiaryText)
                    Text(item.source)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(HubColor.tertiaryText)
                    Spacer(minLength: 8)
                }

                Text(item.displayTitle)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(HubColor.primaryText)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 7) {
                HubIconButton(systemName: "doc.on.doc", help: "复制") {
                    onCopy(item.id)
                }
                HubIconButton(systemName: "arrow.up.forward.square", help: "打开完整快照") {
                    onOpen(item.id)
                }
                HubIconButton(systemName: item.isSaved ? "bookmark.fill" : "bookmark", help: item.isSaved ? "已保存" : "保存") {
                    onSave(item.id)
                }
                .disabled(item.isSaved)
                HubIconButton(systemName: "trash", help: "删除") {
                    onDelete(item.id)
                }
            }
            .frame(minWidth: 124, alignment: .trailing)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(rowFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(rowStroke, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .simultaneousGesture(TapGesture().onEnded {
            onSelect(item.id)
        })
        .onHover { isHovered = $0 }
    }
}

private struct HubHistoryBlock: View {
    var title: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(HubColor.tertiaryText)
            Text(value)
                .font(.system(size: 12.5))
                .foregroundStyle(HubColor.secondaryText)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct LibraryPane: View {
    var title: String
    var subtitle: String
    @Binding var query: String
    @Binding var selectedFilter: LingobarHubItemFilter
    var filters: [LingobarHubItemFilter]
    var items: [LingobarHubLibraryItem]
    var selectedID: UUID?
    var emptyTitle: String
    var emptySubtitle: String
    var detailWidth: CGFloat
    var onSelect: (LingobarHubLibraryItem) -> Void
    var onCopy: (LingobarHubLibraryItem) -> Void
    var onDelete: (LingobarHubLibraryItem) -> Void
    var onRelaunch: (LingobarHubLibraryItem) -> Void
    var onCollect: ((LingobarHubLibraryItem) -> Void)?
    var reviewButton: ((LingobarHubLibraryItem) -> ReviewEnqueueButton)?
    var trailingToolbar: AnyView

    init(
        title: String,
        subtitle: String,
        query: Binding<String>,
        selectedFilter: Binding<LingobarHubItemFilter>,
        filters: [LingobarHubItemFilter],
        items: [LingobarHubLibraryItem],
        selectedID: UUID?,
        emptyTitle: String,
        emptySubtitle: String,
        detailWidth: CGFloat,
        onSelect: @escaping (LingobarHubLibraryItem) -> Void,
        onCopy: @escaping (LingobarHubLibraryItem) -> Void,
        onDelete: @escaping (LingobarHubLibraryItem) -> Void,
        onRelaunch: @escaping (LingobarHubLibraryItem) -> Void,
        onCollect: ((LingobarHubLibraryItem) -> Void)?,
        reviewButton: ((LingobarHubLibraryItem) -> ReviewEnqueueButton)? = nil,
        trailingToolbar: AnyView = AnyView(EmptyView())
    ) {
        self.title = title
        self.subtitle = subtitle
        _query = query
        _selectedFilter = selectedFilter
        self.filters = filters
        self.items = items
        self.selectedID = selectedID
        self.emptyTitle = emptyTitle
        self.emptySubtitle = emptySubtitle
        self.detailWidth = detailWidth
        self.onSelect = onSelect
        self.onCopy = onCopy
        self.onDelete = onDelete
        self.onRelaunch = onRelaunch
        self.onCollect = onCollect
        self.reviewButton = reviewButton
        self.trailingToolbar = trailingToolbar
    }

    private var selectedItem: LingobarHubLibraryItem? {
        items.first { $0.id == selectedID } ?? items.first
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.system(size: 23, weight: .bold))
                            .foregroundStyle(HubColor.primaryText)
                        Text(subtitle)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(HubColor.secondaryText)
                    }
                    Spacer()
                    trailingToolbar
                }
                .padding(.top, 16)
                .padding(.horizontal, 18)

                HubSearchField(text: $query)
                    .padding(.horizontal, 18)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(filters) { filter in
                            HubFilterChip(
                                title: filter.title,
                                isSelected: filter == selectedFilter
                            ) {
                                selectedFilter = filter
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 2)
                }

                if items.isEmpty {
                    HubEmptyState(title: emptyTitle, subtitle: emptySubtitle)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 9) {
                            ForEach(items) { item in
                                HubLibraryCard(
                                    item: item,
                                    isSelected: selectedItem?.id == item.id
                                ) {
                                    onSelect(item)
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 18)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle()
                .fill(HubColor.hairline)
                .frame(width: 1)
                .padding(.vertical, 12)

            HubItemDetailPane(
                item: selectedItem,
                emptyTitle: emptyTitle,
                width: detailWidth,
                onCopy: onCopy,
                onDelete: onDelete,
                onRelaunch: onRelaunch,
                onCollect: onCollect,
                reviewButton: reviewButton
            )
        }
    }
}

private struct HubLibraryCard: View {
    var item: LingobarHubLibraryItem
    var isSelected: Bool
    var onSelect: () -> Void

    @State private var isHovered = false

    private var cardFill: Color {
        return isHovered ? HubColor.selectedFill : HubColor.card
    }

    private var cardStroke: Color {
        return isHovered ? HubColor.accent.opacity(0.5) : HubColor.hairline
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                HubBadge(title: item.itemType)
                if !item.actionTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HubBadge(title: item.actionTitle, tint: HubColor.accent)
                }
                if item.kind == .history, item.isSaved {
                    HubBadge(title: "已保存", tint: HubColor.ok)
                }
                Spacer(minLength: 8)
                Text(item.createdAt.hubRelativeString)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(HubColor.tertiaryText)
            }
            Text(item.title.isEmpty ? item.visibleText : item.title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(2)
                .foregroundStyle(HubColor.primaryText)
            if !item.note.isEmpty {
                Text(item.note)
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .foregroundStyle(HubColor.secondaryText)
            }
            HStack(spacing: 6) {
                Image(systemName: "app.connected.to.app.below.fill")
                    .font(.system(size: 10))
                Text(item.source)
                    .lineLimit(1)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(HubColor.tertiaryText)
        }
        .textSelection(.enabled)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(cardStroke, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .simultaneousGesture(TapGesture().onEnded(onSelect))
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(.isButton)
    }
}

private struct HubItemDetailPane: View {
    var item: LingobarHubLibraryItem?
    var emptyTitle: String
    var width: CGFloat
    var onCopy: (LingobarHubLibraryItem) -> Void
    var onDelete: (LingobarHubLibraryItem) -> Void
    var onRelaunch: (LingobarHubLibraryItem) -> Void
    var onCollect: ((LingobarHubLibraryItem) -> Void)?
    var reviewButton: ((LingobarHubLibraryItem) -> ReviewEnqueueButton)?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let item {
                HStack(alignment: .center, spacing: 8) {
                    HubBadge(title: item.kind == .collection ? "收藏" : "历史", tint: HubColor.accent)
                    HubBadge(title: item.itemType)
                    Spacer()
                    HubIconButton(systemName: "doc.on.doc", help: "复制") {
                        onCopy(item)
                    }
                    HubIconButton(systemName: "trash", help: "删除") {
                        onDelete(item)
                    }
                }
                .padding(.top, 16)

                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title.isEmpty ? item.visibleText : item.title)
                        .font(.system(size: 19, weight: .bold))
                        .lineLimit(3)
                        .foregroundStyle(HubColor.primaryText)
                    HStack(spacing: 8) {
                        Text(item.source)
                        Text(item.createdAt.hubRelativeString)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(HubColor.tertiaryText)
                }

                Divider().overlay(HubColor.hairline)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HubDetailBlock(title: "内容", value: item.visibleText)
                        if !item.note.isEmpty {
                            HubDetailBlock(title: "备注", value: item.note)
                        }
                        if !item.sourceText.isEmpty, item.sourceText != item.visibleText {
                            HubDetailBlock(title: "原文", value: item.sourceText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 10)
                }

                VStack(spacing: 8) {
                    Button {
                        onRelaunch(item)
                    } label: {
                        Label("继续处理", systemImage: "arrow.up.forward.square")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(HubPrimaryButtonStyle())

                    if let reviewButton {
                        reviewButton(item)
                            .buttonStyle(HubSecondaryButtonStyle())
                    }

                    if let onCollect, item.kind == .history {
                        Button {
                            onCollect(item)
                        } label: {
                            Label(item.isSaved ? "已保存" : "保存", systemImage: item.isSaved ? "bookmark.fill" : "bookmark")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(HubSecondaryButtonStyle())
                        .disabled(item.isSaved)
                    }
                }
                .padding(.bottom, 14)
            } else {
                Spacer()
                HubEmptyState(title: emptyTitle, subtitle: "选择左侧条目查看详情。")
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .frame(width: width)
        .frame(maxHeight: .infinity)
    }
}

private struct HubSettingsPane: View {
    @ObservedObject var state: LingobarHubState
    var onOpenAccessibility: () -> Void
    @State private var confirmsLearningClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("设置")
                    .font(.system(size: 23, weight: .bold))
                    .foregroundStyle(HubColor.primaryText)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(LingobarSettingsSectionDescriptor.all) { section in
                            HubSettingsSubnavButton(
                                title: section.title,
                                needsAttention: section.requiresSetupGate && state.settings.settingsSetupGate.sectionIDsNeedingAttention.contains(section.id),
                                isSelected: state.selectedSettingsSectionID == section.id
                            ) {
                                state.selectedSettingsSectionID = section.id
                            }
                        }
                    }
                }
            }
            .padding(.top, 16)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(HubColor.hairline)
                    .frame(height: 1)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    settingsContent
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 26)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var settingsContent: some View {
        switch state.selectedSettingsSectionID {
        case .general:
            GeneralSettingsSection(state: state)
        case .ai:
            if AppSettings.isLearningPreview {
                Text("离线预览使用内置示例，无需连接 AI 服务。")
                    .foregroundStyle(HubColor.secondaryText)
            } else {
                AISettingsSection(state: state)
            }
        case .permissions:
            if AppSettings.isLearningPreview {
                Text("请从学习首页模拟划词。离线预览无需辅助功能权限。")
                    .foregroundStyle(HubColor.secondaryText)
            } else {
                PermissionsSettingsSection(state: state, onOpenAccessibility: onOpenAccessibility)
            }
        case .trigger:
            TriggerSettingsSection(state: state)
        case .actions:
            ActionsSettingsSection(state: state)
        case .collection:
            CollectionSettingsSection(state: state)
            HubSettingsGroup(title: "本地学习资料") {
                Text("可清空此应用中的历史、收藏、语料遇见记录、复习卡片和评分。")
                    .font(.system(size: 12))
                    .foregroundStyle(HubColor.secondaryText)
                Button("清空本地学习资料…", role: .destructive) {
                    confirmsLearningClear = true
                }
                .accessibilityIdentifier("learning.clear")
                .alert("清空本地学习资料？", isPresented: $confirmsLearningClear) {
                    Button("取消", role: .cancel) {}
                    Button("清空", role: .destructive, action: state.clearLearningData)
                } message: {
                    Text("历史、收藏、查词记录、复习卡片及评分都会删除。此操作无法撤销。")
                }
            }
        case .about:
            AboutSettingsSection()
        }
    }
}

private struct HubSettingsSubnavButton: View {
    var title: String
    var needsAttention: Bool
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? HubColor.accentText : HubColor.secondaryText)
                    .lineLimit(1)
                if needsAttention {
                    Circle()
                        .fill(HubColor.warn)
                        .frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? HubColor.selectedFill : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct GeneralSettingsSection: View {
    @ObservedObject var state: LingobarHubState

    var body: some View {
        HubSettingsGroup(title: "启动") {
            HubToggleRow(
                title: "开机时启动",
                subtitle: "登录 macOS 后自动运行 Lingobar。",
                isOn: Binding(
                    get: { state.settings.launchAtLogin },
                    set: { value in state.saveLaunchAtLogin(value) }
                )
            )
            HubDivider()
            HubToggleRow(
                title: "显示菜单栏图标",
                subtitle: "常驻入口，打开收藏 / 历史 / 设置。",
                isOn: Binding(
                    get: { state.settings.showMenuBarIcon },
                    set: { value in state.saveShowMenuBarIcon(value) }
                )
            )
        }

        HubSettingsGroup(title: "外观") {
            LazyVGrid(columns: Self.schemeGridColumns, spacing: 10) {
                ForEach(LingobarAppearanceScheme.allCases) { scheme in
                    HubChoiceTile(
                        title: scheme.title,
                        subtitle: scheme.subtitle,
                        isSelected: state.settings.appearanceScheme == scheme
                    ) {
                        state.saveAppearanceScheme(scheme)
                    }
                }
            }
        }
    }

    private static let schemeGridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]
}

private struct AISettingsSection: View {
    @ObservedObject var state: LingobarHubState

    var body: some View {
        HubSettingsGroup(title: "模型服务") {
            HubAIProviderPickerRow(
                title: "服务商",
                subtitle: "兼容 OpenAI 的服务可自定义 Base URL。",
                selection: Binding(
                    get: { state.settings.aiProvider },
                    set: { value in state.saveAIProvider(value) }
                )
            )
            HubDivider()
            HubTextFieldRow(
                title: "模型",
                subtitle: "例如 deepseek-v4-flash。",
                text: Binding(
                    get: { state.settings.model },
                    set: { value in state.saveModel(value) }
                )
            )
            if state.settings.aiProvider.showsBaseURLField {
                HubDivider()
                HubTextFieldRow(
                    title: "Base URL",
                    subtitle: "兼容 OpenAI 的接口地址。",
                    text: Binding(
                        get: { state.settings.baseURLString },
                        set: { value in state.saveBaseURL(value) }
                    )
                )
            }
        }

        HubSettingsGroup(title: "发送与本地历史") {
            Text("发送给 AI：\(AppSettings.aiSendingDescription)")
                .font(.system(size: 12))
                .foregroundStyle(HubColor.secondaryText)
            HubDivider()
            Text("本地历史：\(AppSettings.localHistoryDescription)")
                .font(.system(size: 12))
                .foregroundStyle(HubColor.secondaryText)
        }

        HubSettingsGroup(title: "API Key") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("API Key")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HubColor.primaryText)
                    Text("密钥仅保存在本地，输入新 Key 后点击保存。")
                        .font(.system(size: 12))
                        .foregroundStyle(HubColor.secondaryText)
                }

                HStack(spacing: 8) {
                    HubTokenInputField(
                        placeholder: state.tokenFieldPlaceholder,
                        text: $state.tokenDraft,
                        revealToken: state.revealToken,
                        onSubmit: state.saveTokenDraft
                    )
                    .frame(maxWidth: .infinity)

                    Button(state.revealToken ? "隐藏" : "显示") {
                        state.revealToken.toggle()
                    }
                    .buttonStyle(HubSecondaryButtonStyle())
                    .fixedSize()

                    Button("保存") {
                        state.saveTokenDraft()
                    }
                    .buttonStyle(HubPrimaryButtonStyle())
                    .disabled(!state.hasPendingTokenDraft)
                    .fixedSize()

                    Button("清除") {
                        state.clearToken()
                    }
                    .buttonStyle(HubSecondaryButtonStyle())
                    .disabled(!state.isSavedTokenConfigured)
                    .fixedSize()
                }

                HStack(spacing: 8) {
                    HubBadge(
                        title: state.tokenStatusTitle,
                        tint: state.hasPendingTokenDraft ? HubColor.warn : (state.isSavedTokenConfigured ? HubColor.ok : HubColor.tertiaryText)
                    )
                    Text(state.settings.setupGateStatus.aiAccessConfigured ? "AI 服务已配置。" : "需要 API Key、Base URL 和模型才能使用 AI 功能。")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(state.settings.setupGateStatus.aiAccessConfigured ? HubColor.ok : HubColor.warn)
                }
            }
        }
    }
}

private struct HubTokenInputField: View {
    var placeholder: String
    @Binding var text: String
    var revealToken: Bool
    var onSubmit: () -> Void

    var body: some View {
        Group {
            if revealToken {
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .onSubmit(onSubmit)
            } else {
                SecureField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .onSubmit(onSubmit)
            }
        }
        .font(.system(size: 13, design: .monospaced))
        .foregroundStyle(HubColor.primaryText)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.24))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(HubColor.strongHairline, lineWidth: 1)
        )
    }
}

private struct PermissionsSettingsSection: View {
    @ObservedObject var state: LingobarHubState
    var onOpenAccessibility: () -> Void

    var body: some View {
        HubSettingsGroup(title: "系统权限") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: state.settings.accessibilityPermissionGranted ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(state.settings.accessibilityPermissionGranted ? HubColor.ok : HubColor.warn)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.settings.accessibilityPermissionGranted ? "辅助功能已授权" : "需要辅助功能授权")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(HubColor.primaryText)
                        Text("授权后，Lingobar 才能从前台 App 读取选中文本。")
                            .font(.system(size: 12))
                            .foregroundStyle(HubColor.secondaryText)
                    }
                    Spacer()
                    Button("打开系统设置", action: onOpenAccessibility)
                        .buttonStyle(HubSecondaryButtonStyle())
                }

                if !AppSettings.accessibilityRuntimeIdentityNote.isEmpty {
                    Text(AppSettings.accessibilityRuntimeIdentityNote)
                        .font(.system(size: 11.5))
                        .foregroundStyle(HubColor.warn)
                        .lineSpacing(3)
                }
            }
        }
    }
}

private struct TriggerSettingsSection: View {
    @ObservedObject var state: LingobarHubState

    var body: some View {
        HubSettingsGroup(title: "划词唤起") {
            HubToggleRow(
                title: "划词后自动触发",
                subtitle: "选中文本后自动准备动作面板。",
                isOn: Binding(
                    get: { state.settings.triggerOnSelection },
                    set: { value in state.saveTriggerOnSelection(value) }
                )
            )
            HubDivider()
            HubToggleRow(
                title: "显示悬浮按钮",
                subtitle: "在选区旁显示一个轻量入口。",
                isOn: Binding(
                    get: { state.settings.showSelectionFloatButton },
                    set: { value in state.saveShowSelectionFloatButton(value) }
                )
            )
        }

        HubSettingsGroup(title: "快捷键") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("输入模式")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HubColor.primaryText)
                    Text("直接打开输入框，把想法改写成自然英文。")
                        .font(.system(size: 12))
                        .foregroundStyle(HubColor.secondaryText)
                }
                Spacer()
                HubHotKeyRecorder(
                    hotKey: Binding(
                        get: { AppSettings.hotKey },
                        set: { hotKey in state.saveHotKey(hotKey) }
                    )
                )
                .frame(width: 168, height: 30)
                Button("重置") {
                    state.resetHotKey()
                }
                .buttonStyle(HubSecondaryButtonStyle())
            }
            HubDivider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("选择模式")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HubColor.primaryText)
                    Text("优先处理当前选区；没有选区时打开最近一次选择历史。")
                        .font(.system(size: 12))
                        .foregroundStyle(HubColor.secondaryText)
                }
                Spacer()
                HubHotKeyRecorder(
                    hotKey: Binding(
                        get: { AppSettings.selectionHotKey },
                        set: { hotKey in state.saveSelectionHotKey(hotKey) }
                    )
                )
                .frame(width: 168, height: 30)
                Button("重置") {
                    state.resetSelectionHotKey()
                }
                .buttonStyle(HubSecondaryButtonStyle())
            }
        }
    }
}

private struct ActionsSettingsSection: View {
    @ObservedObject var state: LingobarHubState
    @State private var customTitle = ""
    @State private var customPrompt = ""
    @State private var editingCustomID: UUID?

    var body: some View {
        HubSettingsGroup(title: "动作顺序") {
            VStack(spacing: 8) {
                ForEach(state.settings.actionDescriptors, id: \.id) { action in
                    HStack(spacing: 10) {
                        Image(systemName: action.symbol)
                            .frame(width: 18)
                            .foregroundStyle(HubColor.accentText)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(action.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(HubColor.primaryText)
                            Text(actionSubtitle(action))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(HubColor.tertiaryText)
                        }
                        Spacer()
                        HubIconButton(systemName: "chevron.up", help: "上移") {
                            state.moveAction(action, offset: -1)
                        }
                        HubIconButton(systemName: "chevron.down", help: "下移") {
                            state.moveAction(action, offset: 1)
                        }
                        if let customAction = action.customPromptAction {
                            HubIconButton(systemName: "pencil", help: "编辑") {
                                beginEditing(customAction)
                            }
                            HubIconButton(systemName: "trash", help: "删除") {
                                state.deleteCustomPromptAction(id: customAction.id)
                                if editingCustomID == customAction.id {
                                    clearCustomDraft()
                                }
                            }
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(HubColor.card)
                    )
                }
            }
        }

        HubSettingsGroup(title: editingCustomID == nil ? "自定义 Prompt 动作" : "编辑自定义动作") {
            VStack(alignment: .leading, spacing: 12) {
                HubTextFieldRow(
                    title: "名称",
                    subtitle: "显示在 Lingobar、浮标和历史里。",
                    text: $customTitle
                )
                HubDivider()
                VStack(alignment: .leading, spacing: 7) {
                    Text("Prompt")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HubColor.primaryText)
                    Text("写自然语言指令即可；可使用 {text} 指定文本插入位置，不写也会自动附上当前文本。")
                        .font(.system(size: 12))
                        .foregroundStyle(HubColor.secondaryText)
                    TextEditor(text: $customPrompt)
                        .font(.system(size: 12.5))
                        .foregroundStyle(HubColor.primaryText)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 90)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.black.opacity(0.24))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(HubColor.strongHairline, lineWidth: 1)
                        )
                }

                HStack(spacing: 8) {
                    Button(editingCustomID == nil ? "新增动作" : "保存修改") {
                        saveCustomAction()
                    }
                    .buttonStyle(HubPrimaryButtonStyle())
                    .disabled(customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        customPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if editingCustomID != nil || !customTitle.isEmpty || !customPrompt.isEmpty {
                        Button("清空") {
                            clearCustomDraft()
                        }
                        .buttonStyle(HubSecondaryButtonStyle())
                    }
                }
            }
        }

        HubSettingsGroup(title: "默认动作") {
            HubSegmentedDescriptorRow(
                title: "英文选区",
                actions: state.settings.resultProducingActionDescriptors,
                selectedActionID: state.settings.defaultEnglishActionID,
                onSelect: state.saveDefaultEnglishActionID
            )
            HubDivider()
            HubSegmentedDescriptorRow(
                title: "中英混合",
                actions: state.settings.resultProducingActionDescriptors,
                selectedActionID: state.settings.defaultChineseMixedActionID,
                onSelect: state.saveDefaultChineseMixedActionID
            )
        }
    }

    private func actionSubtitle(_ action: LingobarActionDescriptor) -> String {
        let shortcut = LingobarActionCatalog.shortcut(for: action, in: state.settings.actionDescriptors)
        let kind = action.isCustomPrompt ? "自定义 Prompt" : "内置动作"
        return shortcut.isEmpty ? kind : "\(shortcut) · \(kind)"
    }

    private func beginEditing(_ action: CustomPromptAction) {
        editingCustomID = action.id
        customTitle = action.title
        customPrompt = action.promptTemplate
    }

    private func clearCustomDraft() {
        editingCustomID = nil
        customTitle = ""
        customPrompt = ""
    }

    private func saveCustomAction() {
        let existing = editingCustomID.flatMap { id in
            state.settings.customPromptActions.first { $0.id == id }
        }
        let id = editingCustomID ?? UUID()
        let createdAt = existing?.createdAt ?? Date()
        let action = CustomPromptAction(
            id: id,
            title: customTitle,
            promptTemplate: customPrompt,
            createdAt: createdAt
        )
        if state.saveCustomPromptAction(action) {
            clearCustomDraft()
        }
    }
}

private struct CollectionSettingsSection: View {
    @ObservedObject var state: LingobarHubState

    var body: some View {
        HubSettingsGroup(title: "收藏内容") {
            VStack(spacing: 8) {
                ForEach(LingobarCollectionTarget.allCases) { target in
                    HubChoiceTile(
                        title: target.title,
                        subtitle: target.description,
                        isSelected: state.settings.collectionTarget == target
                    ) {
                        state.saveCollectionTarget(target)
                    }
                }
            }
            HubDivider()
            HubToggleRow(
                title: "自动读取剪贴板兜底",
                subtitle: "选区读取失败时尝试读取剪贴板。",
                isOn: Binding(
                    get: { state.settings.autoReadClipboard },
                    set: { value in state.saveAutoReadClipboard(value) }
                )
            )
        }
    }
}

private struct AboutSettingsSection: View {
    var body: some View {
        HubSettingsGroup(title: "关于") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Circle()
                        .fill(HubColor.accent)
                        .frame(width: 46, height: 46)
                        .overlay(
                            Text("L")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.white)
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Lingobar Hub")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(HubColor.primaryText)
                        Text("收藏、历史与设置")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(HubColor.secondaryText)
                        Text("版本 \(AppVersion.displayString)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(HubColor.tertiaryText)
                    }
                }
                Text("面向划词优先工作流的 macOS 原生 Hub。")
                    .font(.system(size: 12))
                    .foregroundStyle(HubColor.secondaryText)
            }
        }
    }
}

private struct HubSegmentedActionRow: View {
    var title: String
    var actions: [LanguageAction]
    var selectedAction: LanguageAction
    var onSelect: (LanguageAction) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(HubColor.primaryText)
                .frame(width: 86, alignment: .leading)
            HStack(spacing: 6) {
                ForEach(actions) { action in
                    Button {
                        onSelect(action)
                    } label: {
                        Text(action.title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(selectedAction == action ? HubColor.accentText : HubColor.secondaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(selectedAction == action ? HubColor.selectedFill : HubColor.chip)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct HubSegmentedDescriptorRow: View {
    var title: String
    var actions: [LingobarActionDescriptor]
    var selectedActionID: String
    var onSelect: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(HubColor.primaryText)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                ForEach(actions, id: \.id) { action in
                    Button {
                        onSelect(action.id)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: action.symbol)
                                .font(.system(size: 11, weight: .semibold))
                            Text(action.title)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(selectedActionID == action.id ? HubColor.accentText : HubColor.secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(selectedActionID == action.id ? HubColor.selectedFill : HubColor.chip)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct HubHotKeyRecorder: NSViewRepresentable {
    @Binding var hotKey: LingobarHotKey

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> HubHotKeyRecorderButton {
        let button = HubHotKeyRecorderButton()
        button.bezelStyle = .rounded
        button.isBordered = false
        button.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        button.target = context.coordinator
        button.action = #selector(Coordinator.startRecording(_:))
        button.onKeyDown = { [weak coordinator = context.coordinator] event in
            coordinator?.handleKeyDown(event) ?? false
        }
        context.coordinator.updateAppearance(button)
        return button
    }

    func updateNSView(_ button: HubHotKeyRecorderButton, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updateTitle(button)
        context.coordinator.updateAppearance(button)
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: HubHotKeyRecorder
        private var isRecording = false
        private weak var activeButton: HubHotKeyRecorderButton?
        private var keyMonitor: Any?

        init(_ parent: HubHotKeyRecorder) {
            self.parent = parent
        }

        @objc func startRecording(_ sender: HubHotKeyRecorderButton) {
            isRecording = true
            activeButton = sender
            installKeyMonitor()
            updateTitle(sender)
            updateAppearance(sender)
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

        func updateTitle(_ button: HubHotKeyRecorderButton) {
            button.title = isRecording ? "按下快捷键..." : parent.hotKey.displayString
        }

        func updateAppearance(_ button: HubHotKeyRecorderButton) {
            button.wantsLayer = true
            button.layer?.cornerRadius = 8
            button.layer?.borderWidth = 1
            button.layer?.borderColor = NSColor.white.withAlphaComponent(isRecording ? 0.32 : 0.15).cgColor
            button.layer?.backgroundColor = isRecording
                ? NSColor(calibratedRed: 0.431, green: 0.545, blue: 1.0, alpha: 0.18).cgColor
                : NSColor.white.withAlphaComponent(0.11).cgColor
            button.contentTintColor = NSColor.white.withAlphaComponent(0.92)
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
            activeButton.map {
                updateTitle($0)
                updateAppearance($0)
            }
        }
    }
}

@MainActor
private final class HubHotKeyRecorderButton: NSButton {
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

private struct HubSettingsHeader: View {
    var title: String
    var subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(HubColor.primaryText)
            Text(subtitle)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(HubColor.secondaryText)
        }
    }
}

private struct HubSettingsGroup<Content: View>: View {
    var title: String?
    @ViewBuilder var content: () -> Content

    init(title: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(HubColor.tertiaryText)
                    .textCase(.uppercase)
            }
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(HubColor.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(HubColor.hairline, lineWidth: 1)
            )
        }
    }
}

private struct HubToggleRow: View {
    var title: String
    var subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(HubColor.primaryText)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(HubColor.secondaryText)
            }
        }
        .toggleStyle(.switch)
    }
}

private struct HubAIProviderPickerRow: View {
    var title: String
    var subtitle: String
    @Binding var selection: LingobarAIProvider

    init(
        title: String,
        subtitle: String,
        selection: Binding<LingobarAIProvider>
    ) {
        self.title = title
        self.subtitle = subtitle
        _selection = selection
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(HubColor.primaryText)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(HubColor.secondaryText)
            }
            Spacer()
            Picker("", selection: $selection) {
                ForEach(LingobarAIProvider.allCases) { provider in
                    Text(provider.title).tag(provider)
                }
            }
            .labelsHidden()
            .frame(width: 210)
        }
    }
}

private struct HubTextFieldRow: View {
    var title: String
    var subtitle: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HubColor.primaryText)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(HubColor.secondaryText)
                }
                Spacer()
            }
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(HubColor.primaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.black.opacity(0.2))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(HubColor.strongHairline, lineWidth: 1)
                )
        }
    }
}

private struct HubChoiceTile: View {
    var title: String
    var subtitle: String
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isSelected ? HubColor.accentText : HubColor.tertiaryText)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HubColor.primaryText)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(HubColor.secondaryText)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? HubColor.selectedFill : HubColor.chip)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? HubColor.accent.opacity(0.5) : HubColor.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct HubSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(HubColor.tertiaryText)
            TextField("搜索", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(HubColor.primaryText)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(HubColor.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(HubColor.hairline, lineWidth: 1)
        )
    }
}

private struct HubFilterChip: View {
    var title: String
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isSelected ? HubColor.accentText : HubColor.secondaryText)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(isSelected ? HubColor.selectedFill : HubColor.chip)
                )
                .overlay(
                    Capsule()
                        .stroke(isSelected ? HubColor.accent.opacity(0.5) : HubColor.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}

private struct HubBadge: View {
    var title: String
    var tint: Color = HubColor.secondaryText

    var body: some View {
        Text(title)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(HubColor.chip))
    }
}

private struct HubIconButton: View {
    var systemName: String
    var help: String
    var action: () -> Void
    var readingPalette: HubReadingPalette? = nil

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(readingPalette == nil ? HubColor.secondaryText : .secondary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(readingPalette?.paper ?? HubColor.chip)
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct HubDetailBlock: View {
    var title: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(HubColor.tertiaryText)
                .textCase(.uppercase)
            Text(value.isEmpty ? "无内容" : value)
                .font(.system(size: 13))
                .lineSpacing(3)
                .textSelection(.enabled)
                .foregroundStyle(HubColor.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct HubEmptyState: View {
    var title: String
    var subtitle: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(HubColor.tertiaryText)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(HubColor.primaryText)
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(HubColor.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 240)
        }
    }
}

private struct HubSectionLabel: View {
    var title: String
    var readingPalette: HubReadingPalette?

    init(_ title: String, readingPalette: HubReadingPalette? = nil) {
        self.title = title
        self.readingPalette = readingPalette
    }

    var body: some View {
        Text(title)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(readingPalette == nil ? HubColor.tertiaryText : .secondary)
            .textCase(.uppercase)
            .padding(.horizontal, 12)
    }
}

private struct HubDivider: View {
    var body: some View {
        Rectangle()
            .fill(HubColor.hairline)
            .frame(height: 1)
    }
}

private struct HubPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(HubColor.accent.opacity(configuration.isPressed ? 0.75 : 1))
            )
    }
}

private struct HubSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(HubColor.secondaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(HubColor.chip.opacity(configuration.isPressed ? 0.7 : 1))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(HubColor.hairline, lineWidth: 1)
            )
    }
}

private enum HubColor {
    static let window = Color(red: 0.055, green: 0.059, blue: 0.075).opacity(0.96)
    static let card = Color.white.opacity(0.055)
    static let chip = Color.white.opacity(0.07)
    static let selectedFill = Color(red: 0.431, green: 0.545, blue: 1.0).opacity(0.16)
    static let hairline = Color.white.opacity(0.09)
    static let strongHairline = Color.white.opacity(0.15)
    static let accent = Color(red: 0.431, green: 0.545, blue: 1.0)
    static let accentText = Color(red: 0.667, green: 0.714, blue: 1.0)
    static let ok = Color(red: 0.31, green: 0.816, blue: 0.627)
    static let warn = Color(red: 0.878, green: 0.569, blue: 0.361)
    static let primaryText = Color.white.opacity(0.94)
    static let secondaryText = Color.white.opacity(0.66)
    static let tertiaryText = Color.white.opacity(0.42)
    static let chipHover = Color.white.opacity(0.11)
}

private extension Date {
    var hubRelativeString: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh-Hans")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: self, relativeTo: Date())
    }
}
