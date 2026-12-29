import SwiftUI
import BackgroundTasks
import UniformTypeIdentifiers

@main
struct DayEchoApp: App {
    @StateObject private var store: JournalStore
    @Environment(\.scenePhase) private var phase
    init() {
        let model = JournalStore()
        _store = StateObject(wrappedValue: model)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: JournalStore.taskID, using: .main) { task in
            let operation = Task { @MainActor in
                model.schedule()
                await model.catchUp()
                task.setTaskCompleted(success: model.ready && !Task.isCancelled && model.message == nil)
            }
            task.expirationHandler = {
                operation.cancel()
                Task { @MainActor in model.cancelBackground() }
            }
        }
    }
    var body: some Scene {
        WindowGroup {
            Root().environmentObject(store).tint(Palette.ink)
                .modifier(AppPreviewPrivacy())
                // A manual Wi-Fi address refresh keeps the paired flag true. Restart the
                // foreground monitor so approved work need not wait for its old retry timer.
                .task(id: phase == .active && store.connected && !store.demo ? store.routeRevision : nil) {
                    guard phase == .active, store.connected, !store.demo else { return }
                    await store.monitorMac()
                }
                .task(id: phase == .active ? store.foregroundScheduleID : nil) {
                    guard phase == .active else { return }
                    await store.waitForDigestTime()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    store.releaseCaches()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    store.clockChanged()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                    if store.archiveIssue == .unavailable { store.retryOpening() }
                }
                .onChange(of: phase, initial: true) { _, status in
                    guard store.ready else { return }
                    if status == .active {
                        store.checkDay()
                        Task { await store.catchUp() }
                    } else if status == .background { store.schedule() }
                }
        }
    }
}

struct Root: View {
    @EnvironmentObject var book: JournalStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var detail: Clip?
    @State private var adding = false
    @State private var files = false
    @State private var selection: AudioSelection?
    @State private var picker = false
    @State private var results = false
    @State private var agenda = false
    @State private var draftDay = Date()
    @State private var scrolledTabs = Set<Int>()
    @State private var narrowBar = false
    @State private var shortScreen = false
    @Namespace private var clips

    var body: some View {
        if let issue = book.archiveIssue {
            ArchiveRecovery(issue: issue)
        } else {
            tabs
        }
    }

    private var tabs: some View {
        TabView(selection: $book.tab) {
            Tab("时间线", systemImage: "waveform", value: 0) { screen(false) }
            Tab("日志", systemImage: "book.pages", value: 1) { screen(true) }
            Tab("设置", systemImage: "gearshape", value: 2) { Preferences() }
        }
        .tabBarMinimizeBehavior(allowMinimizing ? .onScrollDown : .never)
        // Leave space for the journal's third toolbar action on narrower iPhones.
        .onGeometryChange(for: Bool.self) { $0.size.width < 395 } action: { narrowBar = $0 }
        .onGeometryChange(for: Bool.self) { $0.size.height < 710 } action: { shortScreen = $0 }
        .sheet(item: $detail) { row in
            if !reduceMotion, book.tab == 0 {
                ClipEditor(clip: row).navigationTransition(.zoom(sourceID: row.id, in: clips))
            } else {
                ClipEditor(clip: row)
            }
        }
        .sheet(isPresented: $adding) { ClipEditor(clip: nil) }
        .sheet(isPresented: $results) { RecordSearch() }
        .sheet(isPresented: $agenda) { AgendaPage() }
        .sheet(isPresented: $picker) { DayBrowser(day: $draftDay) }
        .fileImporter(isPresented: $files, allowedContentTypes: AudioImport.Format.fileTypes) {
            do { selection = AudioSelection(source: try $0.get(), day: book.day) }
            catch where (error as NSError).code == NSUserCancelledError { }
            catch { book.message = "无法打开文件，请选择可读取的 M4A、MP3、WAV 或 CAF 录音。" }
        }
        .sheet(item: $selection) { ImportReview(selection: $0) }
        .alert("拾声", isPresented: Binding(get: {book.message != nil}, set: { if !$0 {book.message = nil} })) {
            Button("好") { book.message = nil }
        } message: { Text(book.message ?? "") }
    }

    // A programmatic return to the top may otherwise leave only the current tab visible.
    private var allowMinimizing: Bool {
        !typeSize.isAccessibilitySize && (book.tab == 2 || scrolledTabs.contains(book.tab))
    }

    private enum DayAnchor { case heading }

    private func screen(_ journal: Bool) -> some View {
        ScrollViewReader { proxy in
            dailyNavigation(journal)
                .onChange(of: book.key) { _, _ in
                    // Date selection resets both tabs. A newly saved note can still take focus below.
                    proxy.scrollTo(DayAnchor.heading, anchor: .top)
                }
                .onChange(of: book.lastManualInsert) { _, id in
                    guard !journal, book.tab == 0, let id else { return }
                    // Allow the timeline to clear a filter that hid the new row.
                    Task { @MainActor in
                        await Task.yield()
                        guard book.lastManualInsert == id, book.tab == 0 else { return }
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
        }
    }

    private func dailyNavigation(_ journal: Bool) -> some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    DayHeading(journal: journal, shortScreen: shortScreen).id(DayAnchor.heading)
                    dayControls(journal)
                    if !journal && !book.demo && Calendar.current.isDateInToday(book.day) &&
                        !book.archive.entries.isEmpty {
                        UpcomingAgenda { agenda = true }
                            .padding(.horizontal, 18)
                    }
                    Group {
                        if journal { DigestPage(detail: $detail) }
                        else {
                            TimelinePage(detail: $detail, adding: $adding, files: $files, namespace: clips)
                        }
                    }
                    .padding(.horizontal, 18).padding(.bottom, 24)
                    .id(book.key)
                    .transition(.opacity)
                }
                .frame(maxWidth: 680).frame(maxWidth: .infinity)
            }
            .scrollIndicators(typeSize.isAccessibilitySize ? .visible : .hidden)
            // The system glass needs a stronger edge only as text passes underneath it.
            .scrollEdgeEffectStyle(scrolledTabs.contains(journal ? 1 : 0) ? .hard : .automatic, for: .top)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 12
            } action: { _, scrolled in
                let page = journal ? 1 : 0
                if scrolled { scrolledTabs.insert(page) } else { scrolledTabs.remove(page) }
            }
            .background(Palette.paper)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        draftDay = book.day
                        picker = true
                    } label: {
                        let short = narrowBar && journal && !book.demo
                        HStack(spacing: short ? 4 : 7) {
                            Image(systemName: "calendar").font(.subheadline)
                            Text(Clock.format(book.day, "M月d日") + (short || typeSize.isAccessibilitySize ? "" : " " + weekday))
                                .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                            Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
                        }.padding(.horizontal, short ? 1 : 13)
                    }
                    .tint(Palette.title)
                    .accessibilityLabel("选择日期")
                    .accessibilityValue(Clock.format(book.day, "yyyy年M月d日") + " " + weekday)
                }
                if book.demo {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("退出示例") { book.demo = false }.font(.subheadline.weight(.medium)).tint(Palette.title)
                    }
                } else {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if journal {
                            Button("待办与日程", systemImage: "checklist") { agenda = true }
                                .tint(Palette.title).accessibilityIdentifier("openAgenda")
                        }
                        Button("查找记录", systemImage: "magnifyingglass") { results = true }.tint(Palette.title)
                        Menu {
                            Button(book.draft == nil ? "添加手记" : "继续写手记", systemImage: "square.and.pencil") { adding = true }
                            Button("导入录音", systemImage: "square.and.arrow.down") { files = true }
                        } label: { Image(systemName: "plus") }.tint(Palette.title).accessibilityLabel("添加记录")
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: book.key)
        }
    }

    private var weekday: String {
        book.day.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "zh_CN")))
    }

    private func dayControls(_ journal: Bool) -> some View {
        let heading = Text(journal ? "一天回顾" : "时间线").font(.title2.bold()).accessibilityAddTraits(.isHeader)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                heading.fixedSize()
                Spacer(minLength: 3)
                dayButtons.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                heading
                HStack {
                    Spacer(minLength: 0)
                    dayButtons
                }
            }
        }.padding(.leading, 23).padding(.trailing, 17).padding(.bottom, 12)
    }

    private var dayButtons: some View {
        HStack(spacing: 10) {
            if !Calendar.current.isDateInToday(book.day) {
                Button { changeDay(.now) } label: {
                    Text("今天").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                        .frame(minWidth: 48, minHeight: 44).contentShape(.rect)
                }
            }
            GlassEffectContainer(spacing: 4) {
                HStack(spacing: 9) {
                    ForEach([-1,1], id: \.self) { n in
                        Button {
                            changeDay(Calendar.current.date(byAdding: .day, value: n, to: book.day) ?? book.day)
                        } label: {
                            Image(systemName: n > 0 ? "chevron.right" : "chevron.left")
                                .font(.subheadline.bold()).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(!reduceMotion), in: .circle)
                        .accessibilityLabel(n > 0 ? "后一天" : "前一天")
                    }
                }
            }
            .foregroundStyle(.primary)
        }
    }

    private func changeDay(_ day: Date) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.32)) { book.day = day }
    }
}

private struct RecordSearch: View {
    @EnvironmentObject var book: JournalStore
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var filter = RecordFilter.all
    @State private var detail: Clip?
    @State private var rows = [Clip]()
    @State private var matches = JournalSearch()
    @State private var displayed: Query?
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Query: Equatable {
        let text: String
        let filter: RecordFilter
        let revision: UInt
    }

    var body: some View {
        let query = Query(text: search, filter: filter, revision: book.archiveRevision)
        NavigationStack {
            VStack(spacing: 0) {
                if typeSize >= .xxLarge {
                    HStack {
                        if typeSize.isAccessibilitySize {
                            Image(systemName: "line.3.horizontal.decrease")
                                .font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true)
                        } else {
                            Text("记录类型")
                        }
                        Spacer()
                        types.pickerStyle(.menu)
                            .accessibilityIdentifier("searchTypes")
                    }.padding(.horizontal).padding(.vertical, 6)
                } else {
                    types.pickerStyle(.segmented)
                    .padding(.horizontal).padding(.vertical, 10)
                }
                List {
                    if filter == .all {
                        if !matches.entries.isEmpty || !matches.tasks.isEmpty {
                            Section {
                                if !matches.entries.isEmpty {
                                    NavigationLink {
                                        JournalResults(kind: .entries, query: search, open: openJournal)
                                    } label: {
                                        LabeledContent {
                                            Text("\(matches.entries.count) 篇")
                                        } label: { Label("日志与纪要", systemImage: "book.pages") }
                                    }.accessibilityIdentifier("findJournals")
                                }
                                if !matches.tasks.isEmpty {
                                    NavigationLink {
                                        JournalResults(kind: .tasks, query: search, open: openJournal)
                                    } label: {
                                        LabeledContent {
                                            Text("\(matches.remaining) 项未完成")
                                        } label: { Label("待办事项", systemImage: "checklist") }
                                    }.accessibilityIdentifier("findTasks")
                                }
                            }
                        }
                    }
                    ForEach(rows) { row in record(row) }
                }
                .disabled(displayed != query)
                .overlay {
                    if displayed != query {
                        ProgressView().accessibilityLabel("正在查找")
                    } else if rows.isEmpty && matches.entries.isEmpty && matches.tasks.isEmpty {
                        if !search.isEmpty { ContentUnavailableView.search(text: search) }
                        else if filter == .favorites {
                            ContentUnavailableView("还没有收藏", systemImage: "star", description: Text("在记录详情中轻点星标，便于以后回看。"))
                        } else if filter == .marked {
                            ContentUnavailableView("还没有录音重点", systemImage: "bookmark",
                                                   description: Text("手表录音或手机回听时，点书签标记此刻。"))
                        } else if filter == .resume {
                            ContentUnavailableView("没有听到一半的录音", systemImage: "play.circle",
                                                   description: Text("时长至少一分钟的录音，暂停或退出后可以继续听。"))
                        } else if filter == .pending {
                            ContentUnavailableView("没有待转写的录音", systemImage: "checkmark.circle")
                        } else { ContentUnavailableView("还没有记录", systemImage: "waveform") }
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: typeSize.isAccessibilitySize ? "查找" : "原文、纪要、待办或日期")
            .searchFocused($searchFocused)
            .navigationTitle("查找记录")
            .navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .automatic)
            .toolbar {
                if !book.demo && book.ready {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink {
                            RecallPage(question: search)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "text.bubble").accessibilityHidden(true)
                                Text("问记录")
                            }
                        }.accessibilityIdentifier("askRecords")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("recordSearchClose")
                }
            }
            .sheet(item: $detail) { row in ClipEditor(clip: row, search: search) }
            .task(id: query) {
                if !query.text.isEmpty {
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                }
                let archive = book.archive
                let work = Task.detached(priority: .userInitiated) {
                    let records = archive.search(query.text, filter: query.filter)
                    let extra = query.filter == .all ? JournalSearch(query.text, in: archive) : JournalSearch()
                    return (records, extra)
                }
                let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
                guard !Task.isCancelled, query.revision == book.archiveRevision else { return }
                rows = found.0
                matches = found.1
                displayed = query
            }
        }
    }

    private func openJournal(_ date: Date) {
        searchFocused = false
        book.day = date
        book.tab = 1
        dismiss()
    }

    private var types: some View {
        Picker("记录类型", selection: $filter) {
            ForEach(RecordFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private func record(_ row: Clip) -> some View {
        Button {
            searchFocused = false
            detail = row
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(Clock.format(row.start, "yyyy年M月d日  HH:mm"))
                    if !row.markedSeconds.isEmpty {
                        Label("\(row.markedSeconds.count)", systemImage: "bookmark.fill")
                            .foregroundStyle(.orange).accessibilityLabel("\(row.markedSeconds.count) 处重点")
                    }
                    if row.favorite == true {
                        Image(systemName: "star.fill").foregroundStyle(.orange).accessibilityLabel("已收藏")
                    }
                }.font(.caption.monospacedDigit()).foregroundStyle(Palette.detail)
                if !row.participates {
                    Label("不参与整理", systemImage: "minus.circle")
                        .font(.footnote).foregroundStyle(Palette.detail)
                }
                if let second = row.resumeAt {
                    Label("续听 " + AudioMarks.time(second), systemImage: "play.circle")
                        .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(Palette.ink)
                }
                Text(row.ready ? row.preview(matching: search) : (row.problem ?? row.origin)).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
            }.padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }.buttonStyle(.plain)
        .accessibilityIdentifier("recordSearchResult")
        .swipeActions(edge: .leading) {
            Button(row.favorite == true ? "取消收藏" : "收藏",
                   systemImage: row.favorite == true ? "star.slash" : "star.fill") {
                book.toggleFavorite(row.id)
            }.tint(.orange)
        }
    }
}
