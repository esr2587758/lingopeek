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
        case .settings: AppDistribution.isStore ? "偏好与隐私" : "偏好与权限"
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
    struct Deletion {
        let item: LingobarHubLibraryItem
        let cardCount: Int
        let eventCount: Int

        var title: String { item.kind == .history ? "删除这条历史？" : "删除这条收藏？" }
        var message: String {
            let sample = item.title.prefix(60) + (item.title.count > 60 ? "…" : "")
            var lines = ["「\(sample)」"]
            if cardCount > 0 || eventCount > 0 {
                let impact = [
                    cardCount > 0 ? "\(cardCount) 张复习卡" : nil,
                    eventCount > 0 ? "\(eventCount) 次自评" : nil
                ].compactMap { $0 }.joined(separator: "和")
                lines.append("同时删除使用这条资料的\(impact)，包括关联的其他语境。")
            }
            lines.append(item.kind == .history ? "收藏的原文仍会保留。此操作无法撤销。" : "历史记录仍会保留。此操作无法撤销。")
            return lines.joined(separator: "\n")
        }
    }

    @Published var pendingDeletion: Deletion?
    @Published var entryDraft: StudyEntryDraft?
    @Published private(set) var retainedDraft: StudyEntryDraft?
    @Published private(set) var starterIndex = 0
    @Published private(set) var lessonTrack: StarterLesson.Track = .everyday
    var currentLesson: StarterLesson { lessonTrack.lessons[starterIndex] }

    func chooseLessons(_ track: StarterLesson.Track) {
        guard track != lessonTrack else { return }
        starterIndex = 0
        lessonTrack = track
    }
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
    @Published var recordsHistory = AppSettings.recordsHistory
    @Published var toastMessage: String?

    let learning: LearningSharedData
    var onDeleteLearningContent: ((String?) -> Void)?
    var onCheckForUpdates: (() -> Void)?
    var onLanguageAction: ((String, LanguageAction) -> Void)?

    var serviceHost: String {
        AIProviderConfiguration.baseURL(from: settings.baseURLString)?.host ?? ""
    }

    var canRequestLanguageAction: Bool {
        onLanguageAction != nil && settings.setupGateStatus.aiAccessConfigured && !AppSettings.isLearningPreview
    }

    @discardableResult
    func beginEntry(_ selection: String = "") -> Bool {
        guard entryDraft == nil, pendingDeletion == nil else { return false }
        if let draft = retainedDraft {
            guard selection.isEmpty else { return false }
            entryDraft = draft
            retainedDraft = nil
        } else {
            entryDraft = StudyEntryDraft(selection: selection)
        }
        return true
    }

    func editManualEntry(_ item: LingobarHubLibraryItem) {
        guard entryDraft == nil, pendingDeletion == nil, item.isManualEntry else { return }
        guard retainedDraft == nil else {
            flash("请先点「继续编辑」，保存或取消上次的草稿。")
            return
        }
        let source = ReviewSourceKey(kind: .collection, id: item.id)
        let linked = learning.review.cards.contains { $0.material.sourceKeys.contains(source) } ||
            learning.review.events.contains { $0.sourceKeys.contains(source) }
        entryDraft = StudyEntryDraft(editing: item, fixedExpression: linked)
    }

    @discardableResult
    func collect(_ draft: StudyEntryDraft) -> Bool {
        guard draft.canCollect, entryDraft?.id == draft.id else { return false }
        do {
            let saved: SavedPhrase
            if let id = draft.editingID {
                let current = try learning.phrases.load()
                guard let index = current.firstIndex(where: { $0.id == id }),
                      current[index].sourceAppName == "手动添加", current[index].sourceActionTitle == "手动"
                else { return false }
                var edited = draft.phrase
                edited.id = id
                edited.createdAt = current[index].createdAt
                guard !current.contains(where: {
                    $0.id != id && $0.title == edited.title && $0.sourceText == edited.sourceText && $0.note == edited.note
                }) else { return false }
                var replacement = current
                replacement[index] = edited
                try learning.correct(edited, replacing: replacement)
                saved = edited
                refreshLibrary()
            } else {
                saved = try saveIfNeeded(draft.phrase)
            }
            entryDraft = nil
            browseCollection(saved.id)
            return true
        } catch {
            return false
        }
    }

    func requestAction(_ action: LanguageAction, for draft: StudyEntryDraft) {
        guard draft.id == entryDraft?.id, canRequestLanguageAction, !draft.textForAI.isEmpty,
              draft.textForAI.count <= 2_000, action.isAvailable(for: draft.textForAI),
              [.nuance, .grammar, .translate, .rewrite].contains(action) else { return }
        // Restoring a draft should not silently opt the next request into
        // including a sentence when both fields are present.
        var retained = draft
        retained.useOriginalForAI = false
        retainedDraft = retained
        entryDraft = nil
        flash("草稿已保留，可继续编辑")
        onLanguageAction?(draft.textForAI, action)
    }
    private var toastToken = UUID()
    private var libraryRevision: [LearningSharedData.Revision?]?
    private var cachedDashboard: (review: ReviewSnapshot, day: Date, dashboard: GrowthDashboard)?
    var isVisible = true

    init(learning: LearningSharedData = LearningSharedData()) {
        self.learning = learning
        refresh()
    }

    var growthDashboard: GrowthDashboard {
        let today = Calendar.current.startOfDay(for: .now)
        let review = learning.review.snapshot
        if let cachedDashboard, cachedDashboard.day == today, cachedDashboard.review == review {
            return cachedDashboard.dashboard
        }
        let dashboard = learning.dashboard(corpus: corpus, lookups: lookups, collection: collectionItems, history: historyItems)
        cachedDashboard = (review, today, dashboard)
        return dashboard
    }

    private static func initialSettingsSectionID() -> LingobarSettingsSectionID {
        #if LINGOPEEK_APP_STORE
        return .general
        #else
        let rawValue = ProcessInfo.processInfo.environment["LINGOPEEK_OPEN_HUB_SETTINGS_SECTION"] ?? ""
        return LingobarSettingsSectionID(rawValue: rawValue) ?? .general
        #endif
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

    func refresh() {
        refreshLibrary()
        refreshSettings()
    }

    func refreshLibrary() {
        do {
            let revision = try? learning.libraryRevision()
            if let revision, revision == libraryRevision { return }
            let phrases = try learning.phrases.load()
            let records = try learning.history.load()
            let loadedLookups = try learning.lookups.load()
            cachedDashboard = nil
            collectionItems = LingobarHubLibrary.collectionItems(from: phrases)
                .sorted { $0.createdAt > $1.createdAt }
            historyItems = LingobarHubLibrary.historyItems(from: records)
                .sorted { $0.updatedAt > $1.updatedAt }
            if lookups != loadedLookups { lookups = loadedLookups }
            corpus = CorpusIndex(history: records, collection: phrases, lookups: loadedLookups)
            learning.updatePracticeContexts(from: corpus)
            libraryRevision = revision
            if selectedCollectionID == nil || !collectionItems.contains(where: { $0.id == selectedCollectionID }) {
                selectedCollectionID = collectionItems.first?.id
            }
            if selectedHistoryID == nil || !historyItems.contains(where: { $0.id == selectedHistoryID }) {
                selectedHistoryID = historyItems.first?.id
            }
        } catch {
            libraryRevision = nil
            flash("部分资料暂时无法读取，请检查本机资料后重试")
        }
    }

    func refreshSettings() {
        let updated = AppSettings.makeSettingsSnapshot()
        if updated != settings { settings = updated }
        if recordsHistory != AppSettings.recordsHistory { recordsHistory = AppSettings.recordsHistory }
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

    func requestDeletion(_ item: LingobarHubLibraryItem) {
        let source = ReviewSourceKey(kind: item.kind == .history ? .history : .collection, id: item.id)
        pendingDeletion = Deletion(
            item: item,
            cardCount: learning.review.cards.filter { $0.material.sourceKeys.contains(source) }.count,
            eventCount: learning.review.events.filter { $0.sourceKeys.contains(source) }.count
        )
    }

    func delete(_ item: LingobarHubLibraryItem) {
        pendingDeletion = nil
        do {
            try learning.delete(item)
            if retainedDraft?.editingID == item.id { retainedDraft = nil }
            onDeleteLearningContent?(item.sourceText)
            refreshLibrary()
            flash("已删除")
        } catch LearningSharedDeletionError.restoreFailed {
            refreshLibrary()
            flash("有资料未能恢复，请检查本机存储空间和权限")
        } catch {
            refreshLibrary()
            flash("未能完成删除，请检查本地资料后重试")
        }
    }

    func clearLearningData() {
        retainedDraft = nil
        entryDraft = nil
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

    func showSettings(_ section: LingobarSettingsSectionID) {
        selectedSettingsSectionID = section
        selectedSection = .settings
    }

    func browseCollection(_ id: UUID? = nil) {
        collectionQuery = ""
        collectionFilter = .all
        selectedCollectionID = id ?? collectionItems.first?.id
        selectedSection = .collection
    }

    var materialsSection: LingobarHubSection {
        if !corpus.entries.isEmpty { return .corpus }
        return collectionItems.isEmpty ? .home : .collection
    }

    func browseMaterials() {
        switch materialsSection {
        case .corpus: showCorpus(nil)
        case .collection: browseCollection()
        default: selectedSection = .home
        }
    }

    private func saveIfNeeded(_ phrase: SavedPhrase) throws -> SavedPhrase {
        var phrases = try learning.phrases.load()
        if let existing = phrases.first(where: {
            $0.title == phrase.title && $0.note == phrase.note &&
                $0.sourceText == phrase.sourceText && $0.sourceAppName == phrase.sourceAppName
        }) {
            refreshLibrary()
            return existing
        }
        phrases.insert(phrase, at: 0)
        try learning.phrases.save(phrases)
        refreshLibrary()
        return phrase
    }

    func collectStarterPhrase(_ lesson: StarterLesson = .first) {
        do {
            let phrase = try saveIfNeeded(lesson.phrase())
            browseCollection(phrase.id)
            if let index = lessonTrack.lessons.firstIndex(of: lesson) {
                starterIndex = index
                nextLesson(preferUnsaved: true)
            }
        } catch {
            flash("收藏失败，请重试")
        }
    }

    func nextLesson(preferUnsaved: Bool = false) {
        let lessons = lessonTrack.lessons
        if !preferUnsaved {
            starterIndex = (starterIndex + 1) % lessons.count
            return
        }
        let saved = Set(collectionItems.filter { $0.source == currentLesson.source }.map(\.sourceText))
        for step in 1...lessons.count {
            let index = (starterIndex + step) % lessons.count
            if !saved.contains(lessons[index].sentence) {
                starterIndex = index
                return
            }
        }
        starterIndex = 0
    }

    func startReview() {
        selectedSection = .review
        learning.review.startPractice()
    }

    func openQueuedCard(_ card: ReviewCard) {
        if learning.review.isDue(card) {
            startReview()
        } else {
            if learning.review.phase != .queue { learning.review.endPractice() }
            selectedSection = .review
        }
    }

    func openGrowthSource(_ source: GrowthSource) {
        switch source.id.kind {
        case .corpus:
            showCorpus(source.id.recordID)
        case .collection:
            browseCollection(source.id.recordID)
        case .history:
            selectedHistoryID = source.id.recordID
            selectedSection = .history
        }
    }

    func addCorpusToReview(_ entry: CorpusEntry, _ context: CorpusContext?) {
        let material = learning.material(for: entry, selected: context)
        if let card = learning.review.snapshot.card(for: material) {
            flash(card.isPaused ? "此卡已暂停，可在「复习」中恢复" : "此表达已在复习队列")
            return
        }
        if learning.review.enqueue(material) {
            flash("已加入复习")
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
        let family = normalizedQuery.contains(" ") ? CorpusExpression.familyKey(for: normalizedQuery) : nil
        return items.filter { item in
            let matchesFilter = filter.matches(item)
            guard matchesFilter, !normalizedQuery.isEmpty else {
                return matchesFilter
            }
            if let family, item.kind == .collection, CorpusExpression.familyKey(for: item.title) == family {
                return true
            }
            return [
                item.title,
                item.visibleText,
                item.note,
                item.sourceText,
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

    private let sidebarWidth: CGFloat = 188
    private let detailWidth: CGFloat = 320
    private let libraryRefreshTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    private let permissionRefreshTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        let windowShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return ZStack(alignment: .topTrailing) {
            HStack(spacing: 0) {
                HubSidebar(
                    selectedSection: $state.selectedSection,
                    collectionCount: state.collectionItems.count,
                    historyCount: state.historyItems.count,
                    reviewCount: state.learning.review.dueCount,
                    isSetupReady: onPreviewSelection != nil || state.settings.settingsSetupGate.isReady,
                    onClose: onClose
                )
                .frame(width: sidebarWidth)
                .id(state.settings.appearanceScheme)

                Rectangle()
                    .fill(HubColor.hairline)
                    .frame(width: 1)
                    .padding(.vertical, 10)
                    .accessibilityHidden(true)

                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(10)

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
        .background(HubColor.window)
        .tint(state.settings.appearanceScheme.highlight)
        .environment(\.colorScheme, .dark)
        .sheet(item: $state.entryDraft) { draft in
            StudyEntrySheet(state: state, draft: draft)
        }
        .alert(
            state.pendingDeletion?.title ?? "删除资料？",
            isPresented: Binding(
                get: { state.pendingDeletion != nil },
                set: { if !$0 { state.pendingDeletion = nil } }
            ),
            presenting: state.pendingDeletion
        ) { deletion in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { state.delete(deletion.item) }
        } message: { deletion in
            Text(deletion.message)
        }
        .clipShape(windowShape)
        .overlay {
            windowShape
                .strokeBorder(HubColor.hairline)
                .allowsHitTesting(false)
        }
        .onAppear {
            state.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: AppSettings.settingsDidChangeNotification)) { _ in
            state.refreshSettings()
        }
        .onReceive(libraryRefreshTimer) { _ in
            guard state.isVisible, state.selectedSection != .settings, state.entryDraft == nil else { return }
            state.refreshLibrary()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            if state.selectedSection != .review && state.learning.review.errorMessage == nil {
                state.learning.review.reload()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.refreshSettings()
        }
        .onReceive(permissionRefreshTimer) { _ in
            guard !AppDistribution.isStore, state.selectedSection == .settings,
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
                #if !LINGOPEEK_APP_STORE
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
                #endif
                GrowthHomeView(
                    state: state,
                    dashboard: state.growthDashboard,
                    isPreview: onPreviewSelection != nil
                )
            }
        case .review:
            ReviewView(
                model: state.learning.review,
                collection: state.collectionItems,
                onBrowseMaterials: state.browseMaterials,
                browseTitle: state.materialsSection == .home ? "去练例句" : "前往\(state.materialsSection.title)",
                browseHint: state.materialsSection == .home
                    ? "在学习首页试读一条例句。收藏后点「加入复习」，就能在这里练习。"
                    : "在「\(state.materialsSection.title)」里选一个想记住的表达，点击「加入复习」。",
                onReturnHome: { state.selectedSection = .home }
            )
        case .corpus:
            CorpusView(
                index: state.corpus,
                selectedEntryID: state.selectedCorpusID,
                onRevisit: revisit,
                reviewButton: { entry, context in
                    ReviewEnqueueButton(
                        model: state.learning.review,
                        material: state.learning.material(for: entry, selected: context),
                        identifier: "corpus.addToReview",
                        onEnqueue: { state.addCorpusToReview(entry, context) },
                        onViewQueue: state.openQueuedCard,
                        compact: true
                    )
                }
            )
        case .collection:
            LibraryPane(
                title: "收藏",
                subtitle: "选一个表达加入复习。",
                query: $state.collectionQuery,
                selectedFilter: $state.collectionFilter,
                filters: state.collectionTypeOptions,
                items: state.filteredCollectionItems,
                selectedID: state.selectedCollectionID,
                emptyTitle: state.collectionItems.isEmpty ? "还没有收藏" : "没有匹配的收藏",
                emptySubtitle: state.collectionItems.isEmpty
                    ? "手动添加一个表达，或在学习首页试读例句。"
                    : "试试其他关键词，或清除筛选条件。",
                onBrowseExample: state.collectionItems.isEmpty ? { state.selectedSection = .home } : nil,
                detailWidth: detailWidth,
                onSelect: state.select,
                onCopy: state.copy,
                onDelete: state.requestDeletion,
                onRelaunch: { item in
                    if item.isManualEntry { state.editManualEntry(item) }
                    else { onRelaunch(item) }
                },
                onCollect: nil,
                reviewButton: { item in
                    ReviewEnqueueButton(
                        model: state.learning.review,
                        material: state.learning.material(for: item, in: state.corpus),
                        onViewQueue: state.openQueuedCard
                    )
                },
                trailingToolbar: AnyView(
                    Button { state.beginEntry() } label: {
                        if state.retainedDraft != nil {
                            Text("继续编辑")
                        } else {
                            Image(systemName: "plus").frame(width: 16, height: 16)
                        }
                    }
                    .buttonStyle(HubSecondaryButtonStyle())
                    .help(state.retainedDraft == nil ? "添加表达" : "继续编辑")
                    .accessibilityLabel(state.retainedDraft == nil ? "添加表达" : "继续编辑")
                    .accessibilityIdentifier("collection.add")
                )
            )
        case .history:
            HubHistoryPane(
                items: state.historyItems,
                selectedID: state.selectedHistoryID,
                onSelect: state.select,
                onCopy: state.copy,
                onOpen: onRelaunch,
                onSave: state.saveHistoryItem,
                onDelete: state.requestDeletion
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

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Circle()
                    .fill(HubColor.accent)
                    .frame(width: 28, height: 28)
                    .overlay(
                        Text("L")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppDistribution.isStore ? "LingoPeek" : "Lingobar")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(HubColor.primaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(AppDistribution.isStore ? "英语学习" : "Hub")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(HubColor.secondaryText)
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                HubIconButton(systemName: "xmark", help: "关闭", action: onClose)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)

            VStack(alignment: .leading, spacing: 7) {
                HubSectionLabel("学习")
                ForEach([LingobarHubSection.home, .review, .corpus]) { section in
                    HubSidebarButton(
                        section: section,
                        count: section == .review && reviewCount > 0 ? reviewCount : nil,
                        isSelected: selectedSection == section
                    ) {
                        selectedSection = section
                    }
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                HubSectionLabel("我的内容")
                HubSidebarButton(
                    section: .collection,
                    count: collectionCount,
                    isSelected: selectedSection == .collection
                ) {
                    selectedSection = .collection
                }
                HubSidebarButton(
                    section: .history,
                    count: historyCount,
                    isSelected: selectedSection == .history
                ) {
                    selectedSection = .history
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                HubSectionLabel("应用")
                HubSidebarButton(
                    section: .settings,
                    count: nil,
                    isSelected: selectedSection == .settings
                ) {
                    selectedSection = .settings
                }
            }

            Spacer()

            HStack(spacing: 8) {
                Circle()
                    .fill(isSetupReady || AppDistribution.isStore ? HubColor.ok : HubColor.warn)
                    .frame(width: 8, height: 8)
                Text(AppDistribution.isStore ? (isSetupReady ? "AI 已配置" : "本机学习") : (isSetupReady ? "已就绪" : "划词待设置"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(HubColor.secondaryText)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
    }
}

private struct HubSidebarButton: View {
    var section: LingobarHubSection
    var count: Int?
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: section.symbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isSelected ? HubColor.accentText : HubColor.secondaryText)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HubColor.primaryText)
                    Text(section.subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(HubColor.tertiaryText)
                }
                Spacer(minLength: 4)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isSelected ? HubColor.accentText : HubColor.secondaryText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(HubColor.chip))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? HubColor.selectedFill : .clear)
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

    private var statefulHistoryLabel: String {
        AppSettings.recordsHistory
            ? "自动保留最近 \(LingobarHistoryLimits.defaultRecordLimit) 条成功查询，已保存的记录另行保留。"
            : "自动记录已关闭。已有历史和手动保存的记录仍会保留。"
    }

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
                    Text(statefulHistoryLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(HubColor.secondaryText)
                }
                Spacer()
            }
            .padding(.top, 16)
            .padding(.horizontal, 18)

            if items.isEmpty {
                HubEmptyState(title: "暂无历史", subtitle: AppSettings.recordsHistory ? "完成一次 AI 操作后，原文和结果会出现在这里。" : "结果页点「保存」可保留一条记录。可在设置的「收藏」页开启自动记录。")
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
                HubIconButton(systemName: "arrow.up.forward.square", help: "查看原结果") {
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
    var onBrowseExample: (() -> Void)?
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
        onBrowseExample: (() -> Void)? = nil,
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
        self.onBrowseExample = onBrowseExample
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
                    VStack(spacing: 16) {
                        HubEmptyState(title: emptyTitle, subtitle: emptySubtitle)
                        if let onBrowseExample {
                            Button("前往学习首页", action: onBrowseExample)
                                .buttonStyle(HubSecondaryButtonStyle())
                        } else {
                            Button("清除筛选") {
                                query = ""
                                selectedFilter = .all
                            }
                            .buttonStyle(HubSecondaryButtonStyle())
                        }
                    }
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

            if let selectedItem {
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

extension LingobarHubLibraryItem {
    var isManualEntry: Bool { kind == .collection && source == "手动添加" && actionTitle == "手动" }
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
                        if item.visibleText != item.title {
                            HubDetailBlock(title: "内容", value: item.visibleText)
                        }
                        if !item.note.isEmpty {
                            HubDetailBlock(title: "释义与笔记", value: item.note)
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
                        if item.isManualEntry {
                            Label("编辑表达…", systemImage: "pencil").frame(maxWidth: .infinity)
                        } else {
                            Label(item.resultSnapshots.isEmpty ? "用此文本新建…" : "查看原结果", systemImage: "arrow.up.forward.square")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(HubSecondaryButtonStyle())

                    if let reviewButton {
                        reviewButton(item)
                            .buttonStyle(HubPrimaryButtonStyle())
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

    private var sections: [LingobarSettingsSectionDescriptor] {
        let all = LingobarSettingsSectionDescriptor.all
        guard AppDistribution.isStore else { return all }
        return all.filter { $0.id != .trigger }.map { section in
            var item = section
            if item.id == .permissions { item.title = "隐私" }
            item.requiresSetupGate = false
            return item
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("设置")
                    .font(.system(size: 23, weight: .bold))
                    .foregroundStyle(HubColor.primaryText)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(sections) { section in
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
                AISettingsSection(
                    onNext: {
                        if state.settings.accessibilityPermissionGranted {
                            state.selectedSection = .home
                        } else {
                            state.showSettings(.permissions)
                        }
                    },
                    nextTitle: state.settings.accessibilityPermissionGranted ? "返回学习首页" : "下一步 · 允许读取选区"
                )
            }
        case .permissions:
            if AppDistribution.isStore {
                LearningPrivacyView(state: state)
            } else if AppSettings.isLearningPreview {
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
                HubToggleRow(
                    title: "自动记录历史和遇见次数",
                    subtitle: "开启后将成功查询的原文和结果存在本机。关闭后仍可手动收藏和保存。",
                    isOn: Binding(
                        get: { state.recordsHistory },
                        set: { value in
                            state.recordsHistory = value
                            AppSettings.saveRecordsHistory(value)
                        }
                    )
                )
                HubDivider()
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
            AboutSettingsSection(onCheckForUpdates: state.onCheckForUpdates)
            if AppDistribution.isStore {
                Button("隐私与反馈") { state.showSettings(.permissions) }
                    .buttonStyle(HubSecondaryButtonStyle())
            }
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
        if AppDistribution.isStore {
            HubSettingsGroup(title: "收集英语表达") {
                Label("按 ⌘N，手动添加一个单词或短语。", systemImage: "plus.square")
                HubDivider()
                Text("也可以在其他应用选中英文，打开「服务」菜单，选择「在 LingoPeek 中学习」。如果应用未提供此菜单，可复制文字后手动粘贴。")
                    .fixedSize(horizontal: false, vertical: true)
                Button("添加表达…") { state.beginEntry() }
                    .buttonStyle(HubSecondaryButtonStyle())
            }
            .font(.callout)
            .foregroundStyle(HubColor.secondaryText)
        } else {
            HubSettingsGroup(title: "启动") {
                #if !LINGOPEEK_APP_STORE
                LoginItemToggle()
                #endif
                HubDivider()
                HubToggleRow(
                    title: "显示菜单栏图标",
                    subtitle: "从菜单栏打开 Lingobar Hub 和设置。",
                    isOn: Binding(
                        get: { state.settings.showMenuBarIcon },
                        set: { value in state.saveShowMenuBarIcon(value) }
                    )
                )
            }
        }

        HubSettingsGroup(title: "学习窗口强调色") {
            LazyVGrid(columns: Self.schemeGridColumns, spacing: 10) {
                ForEach(LingobarAppearanceScheme.allCases) { scheme in
                    HubAccentChoice(
                        scheme: scheme,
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

struct AISettingsSection: View {
    @ObservedObject private var store = AIServiceStore.shared
    @StateObject private var state = AIServiceEditor(store: .shared)
    @State private var confirmRemove = false
    @State private var confirmDiscard = false
    var onNext: (() -> Void)? = nil
    var nextTitle = "返回学习首页"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if store.hasLegacyCredential && !store.isManaged {
                legacyKey
            }
            HubSettingsGroup(title: store.isManaged ? "由环境变量提供" : "连接你的 AI 服务") {
                if store.isManaged {
                    Text(store.configuration.isUsable ? "此配置只在当前启动期间生效。" : "启动参数不完整，请在同一组环境变量中提供密钥、地址和模型。")
                        .foregroundStyle(HubColor.secondaryText)
                    Text(state.profile.address + " · " + state.profile.model)
                        .textSelection(.enabled)
                } else {
                    serviceFields
                }
                if store.loadFailed {
                    HStack {
                        Text("无法读取密钥。请检查钥匙串，或重新输入密钥。")
                            .foregroundStyle(HubColor.warn)
                        Button("重新读取") { Task { await store.prepare() } }
                            .buttonStyle(HubSecondaryButtonStyle())
                    }
                }
                if !store.isManaged {
                    consent
                }
                controls
                feedback
            }
            HubSettingsGroup(title: "使用与隐私") {
                Text("测试只向上方地址发送 ping 和身份验证信息，不发送学习资料。服务商可能按用量收费。")
                HubDivider()
                Text(AppSettings.aiSendingDescription)
                Text(AppSettings.recordsHistory
                    ? "自动记录已开启，原文和结果会保存在本机。\(AppSettings.localHistoryDescription)"
                    : "自动记录已关闭，仅保留你手动收藏、保存和复习的资料。\(AppSettings.localHistoryDescription)")
                if store.configuration.isUsable, let onNext {
                    Button(nextTitle, action: onNext)
                        .buttonStyle(HubSecondaryButtonStyle())
                }
            }
            .foregroundStyle(HubColor.secondaryText)
        }
        .font(.system(size: 12))
        .foregroundStyle(HubColor.primaryText)
        .environment(\.colorScheme, .dark)
        .disabled(store.busy)
        .onDisappear { state.reload() }
    }

    private var serviceFields: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                Text("服务商").fontWeight(.semibold)
                // Explicit setters avoid a Swift optimizer crash when a main-actor
                // method reference is converted to SwiftUI's generic Binding setter.
                Picker("服务商", selection: Binding(get: { state.profile.provider }, set: { state.selectProvider($0) })) {
                    ForEach(LingobarAIProvider.allCases) { provider in
                        Text(provider.title).tag(provider)
                    }
                }
                .labelsHidden()
                .accessibilityIdentifier("service.provider")
            }
            GridRow {
                Text("接口地址").fontWeight(.semibold)
                if state.profile.provider.showsBaseURLField {
                    HStack(spacing: 6) {
                        TextField("https://…", text: Binding(get: { state.profile.address }, set: { state.updateAddress($0) }))
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("service.address")
                        if !store.savedCustomProfiles.isEmpty {
                            Menu("已保存") {
                                ForEach(store.savedCustomProfiles, id: \.address) { profile in
                                    Button(profile.address) { state.switchProfile(profile) }
                                }
                            }
                            .fixedSize()
                        }
                    }
                } else {
                    Text(state.profile.address).textSelection(.enabled)
                }
            }
            GridRow {
                Text("模型").fontWeight(.semibold)
                HStack(spacing: 6) {
                    TextField(state.profile.provider.defaultModel,
                              text: Binding(get: { state.profile.model }, set: { state.updateModel($0) }))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("service.model")
                    Menu("常用模型") {
                        ForEach(state.profile.provider.modelOptions, id: \.self) { model in
                            Button(model) { state.updateModel(model) }
                        }
                    }
                    .fixedSize()
                }
            }
            GridRow {
                Text("API Key").fontWeight(.semibold)
                HStack(spacing: 8) {
                    HubTokenInputField(
                        placeholder: state.tokenFieldPlaceholder,
                        text: Binding(get: { state.tokenDraft }, set: { state.updateToken($0) }),
                        revealToken: state.revealToken,
                        onSubmit: { Task { await state.save() } }
                    )
                    .accessibilityIdentifier("service.credential")
                    if state.hasPendingTokenDraft {
                        Button(state.revealToken ? "隐藏" : "显示") { state.revealToken.toggle() }
                            .buttonStyle(HubSecondaryButtonStyle())
                            .fixedSize()
                    }
                    if state.hasKey {
                        Button("移除…") { confirmRemove = true }
                            .buttonStyle(HubSecondaryButtonStyle())
                            .fixedSize()
                            .alert("移除这个地址的密钥？", isPresented: $confirmRemove) {
                                Button("取消", role: .cancel) {}
                                Button("移除", role: .destructive) { Task { await state.clear() } }
                            } message: { Text(state.profile.address) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var consent: some View {
        if let base = state.profile.baseURL {
            if base.host == "api.deepseek.com", ["deepseek-chat", "deepseek-reasoner"].contains(state.profile.model.lowercased()) {
                Text("这是旧模型名。可在「常用模型」中选择 deepseek-flash。")
                    .foregroundStyle(HubColor.warn)
            }
            Toggle(isOn: Binding(
                get: { state.allowsSending },
                set: { allowed in
                    if !allowed && state.profile.account == store.profile.account && store.configuration.isUsable {
                        state.resetTest()
                        store.pause()
                    }
                    state.allowsSending = allowed
                }
            )) {
                Text("允许在我使用 AI 功能时，将原文或问题发送到 \(base.host ?? base.absoluteString)。")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("service.consent")
        } else {
            Text("请输入 HTTPS 接口地址，不含密钥、查询参数或片段。本机服务可用 http://localhost。")
                .foregroundStyle(HubColor.warn)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            if !store.isManaged {
                Button("保存") { Task { await state.save() } }
                    .buttonStyle(HubPrimaryButtonStyle())
                    .disabled(!state.canSave)
                    .opacity(state.canSave ? 1 : 0.48)
                    .accessibilityIdentifier("service.save")
            }
            Button(state.feedback == .testing ? "测试中…" : "测试连接") { state.testConnection() }
                .buttonStyle(HubSecondaryButtonStyle())
                .disabled(!state.canTest)
                .opacity(state.canTest ? 1 : 0.5)
                .accessibilityIdentifier("service.test")
            if store.busy {
                ProgressView().controlSize(.small)
            } else if state.hasPendingTokenDraft || state.profile != store.profile {
                Button("放弃修改") { state.reload() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(HubColor.accentText)
                Spacer()
                Text("尚未保存").foregroundStyle(HubColor.warn)
            } else {
                Spacer()
                Text(store.paused ? "已停用" : (store.configuration.isUsable ? "已配置" : "未配置"))
                    .foregroundStyle(store.configuration.isUsable ? HubColor.ok : HubColor.secondaryText)
            }
        }
    }

    @ViewBuilder
    private var feedback: some View {
        switch state.feedback {
        case .success(let message):
            Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(HubColor.ok)
        case .failure(let message):
            Label(message, systemImage: "exclamationmark.circle.fill").foregroundStyle(HubColor.warn)
        case .idle, .testing:
            if !store.isManaged {
                Text("密钥用于向此地址验证身份，保存在 Mac 钥匙串中。修改地址会清空未保存的密钥。")
                    .foregroundStyle(HubColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var legacyKey: some View {
        HubSettingsGroup(title: "确认旧版密钥的服务地址") {
            Text("旧密钥尚未使用。请确认它属于下方地址，再允许发送并转存。转存本身不会联网。")
                .fixedSize(horizontal: false, vertical: true)
            Text(store.legacyProfile.baseURL?.absoluteString ?? "旧地址无效，请移除旧密钥并重新配置。")
                .foregroundStyle(HubColor.accentText)
                .textSelection(.enabled)
            HStack {
                if state.canMigrate {
                    Button("转存到钥匙串") { Task { await state.save(migrate: true) } }
                        .disabled(!state.allowsSending)
                } else if store.legacyProfile.baseURL != nil {
                    Button("返回旧版配置") { state.switchProfile(store.legacyProfile) }
                }
                Button("移除旧密钥…") { confirmDiscard = true }
                    .alert("移除旧版密钥？", isPresented: $confirmDiscard) {
                        Button("取消", role: .cancel) {}
                        Button("移除", role: .destructive) { store.discardLegacy() }
                    } message: { Text("不会移除已保存在钥匙串中的其他密钥。") }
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
                    subtitle: AppDistribution.isStore ? "显示在语言工具栏和历史里。" : "显示在 Lingobar、浮标和历史里。",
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

        if !AppDistribution.isStore {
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
        if !AppDistribution.isStore {
                HubDivider()
                HubToggleRow(
                    title: "输入框自动填入剪贴板",
                    subtitle: "打开空白输入框时，自动填入剪贴板中的文字。",
                    isOn: Binding(
                        get: { state.settings.autoReadClipboard },
                        set: { value in state.saveAutoReadClipboard(value) }
                    )
                )
        }
        }
    }
}

private struct AboutSettingsSection: View {
    let onCheckForUpdates: (() -> Void)?
    private var aboutText: String {
        if AppSettings.isLearningPreview { return "在学习首页模拟划词，用内置示例体验语料和复习功能。" }
        if AppDistribution.isStore { return "记录英语表达，在原句中理解词义，通过间隔复习巩固记忆。通过 Mac App Store 获取更新。" }
        return "用 Lingobar 划词翻译、输入改写。在语料中回看原句，把常用表达加入复习。"
    }

    var body: some View {
        HubSettingsGroup(title: "关于") {
            HStack(spacing: 12) {
                Text("L")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(HubColor.accent, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("LingoPeek")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(HubColor.primaryText)
                    Text(AppVersion.displayString)
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(HubColor.secondaryText)
                        .accessibilityIdentifier("settings.about.version")
                }
                if let onCheckForUpdates {
                    Spacer(minLength: 8)
                    Button("检查更新…", action: onCheckForUpdates)
                        .buttonStyle(HubSecondaryButtonStyle())
                        .fixedSize()
                        .accessibilityIdentifier("settings.about.checkForUpdates")
                }
            }
            Text(aboutText)
                .font(.system(size: 12))
                .foregroundStyle(HubColor.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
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

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(HubColor.secondaryText)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(HubColor.chip)
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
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

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(HubColor.tertiaryText)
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
                    .fill(AppSettings.appearanceScheme.actionFill.opacity(configuration.isPressed ? 0.88 : 1))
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

enum HubColor {
    static let window = Color(red: 0.055, green: 0.059, blue: 0.075).opacity(0.96)
    static let card = Color.white.opacity(0.055)
    static let chip = Color.white.opacity(0.07)
    static var selectedFill: Color { accent.opacity(0.16) }
    static let hairline = Color.white.opacity(0.09)
    static let strongHairline = Color.white.opacity(0.15)
    static var accent: Color { AppSettings.appearanceScheme.highlight }
    static var accentText: Color { AppSettings.appearanceScheme.highlightText }
    static let ok = Color(red: 0.31, green: 0.816, blue: 0.627)
    static let warn = Color(red: 0.878, green: 0.569, blue: 0.361)
    static let primaryText = Color.white.opacity(0.94)
    static let secondaryText = Color.white.opacity(0.66)
    static let tertiaryText = Color.white.opacity(0.58)
    static let chipHover = Color.white.opacity(0.11)
}

private extension Date {
    var hubRelativeString: String {
        if abs(timeIntervalSinceNow) < 45 { return "刚刚" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh-Hans")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: self, relativeTo: Date())
    }
}
