import SwiftUI
import SwiftData

enum ListLayout: String, CaseIterable, Identifiable {
    case list, magazine, grid, titles
    var id: String { rawValue }
    var label: String {
        switch self {
        case .list: "리스트"
        case .magazine: "매거진"
        case .grid: "그리드"
        case .titles: "제목만"
        }
    }
    var icon: String {
        switch self {
        case .list: "list.bullet.below.rectangle"
        case .magazine: "rectangle.grid.1x2"
        case .grid: "square.grid.2x2"
        case .titles: "list.bullet"
        }
    }
}

/// 화면(스코프)별 레이아웃과 "읽지 않은 글만" 설정을 기억하고 목록을 만든다.
struct ArticleListContainer: View {
    let scope: SidebarItem
    @Binding var selection: PersistentIdentifier?
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query private var folders: [Folder]
    @Query private var feeds: [Feed]
    @AppStorage("listLayouts") private var layoutsJSON = "{}"
    @AppStorage("unreadOnly") private var unreadOnly = false
    @State private var confirmMarkAll = false
    #if DEBUG
    @State private var searchText = DemoData.argument("-search") ?? ""
    #else
    @State private var searchText = ""
    #endif
    /// 검색 결과를 받은 검색어와 조건. 입력이 바뀌면 잠깐 기다렸다(SearchDebounce) 백그라운드에서 찾은 뒤 바꾼다.
    @State private var appliedSearch = ""
    @State private var searchedRequest: ArticleQuery?
    @State private var matchKeys: [String]?
    @State private var searchScope = SearchScope.current
    /// 진행 중인 검색. 조건이 바뀌면 취소하고 새로 시작한다.
    @State private var searchTask: Task<Void, Never>?

    enum SearchScope: String, CaseIterable, Identifiable {
        case current = "현재 화면", everything = "전체 글"
        var id: String { rawValue }
    }

    private var layouts: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(layoutsJSON.utf8))) ?? [:]
    }

    /// 피드는 기기마다 id 가 달라 주소로 저장해야 다른 기기와 레이아웃이 맞춰진다
    private var layoutKey: String {
        if case .feed(let id) = scope, let feed = feeds.first(where: { $0.id == id }) {
            return "feed." + URLNormalizer.normalize(feed.feedURL)
        }
        return scope.storageKey
    }

    private var layout: ListLayout {
        ListLayout(rawValue: layouts[layoutKey] ?? layouts["default"] ?? "") ?? .list
    }

    private func setLayout(_ value: ListLayout) {
        var map = layouts
        map[layoutKey] = value.rawValue
        map["default"] = value.rawValue
        layoutsJSON = String(decoding: (try? JSONEncoder().encode(map)) ?? Data(), as: UTF8.self)
    }

    private var title: String {
        switch scope {
        case .all: "전체"
        case .unread: "읽지 않음"
        case .saved: "나중에 읽기"
        case .starred: "별표"
        case .highlights: "하이라이트"
        case .folder(let id): folders.first { $0.id == id }?.name ?? "폴더"
        case .feed(let id): feeds.first { $0.id == id }?.title ?? "피드"
        }
    }

    private var feedIDs: [UUID] {
        switch scope {
        case .folder(let id): (folders.first { $0.id == id }?.feeds ?? []).map(\.id)
        case .feed(let id): [id]
        default: []
        }
    }

    private var isSearching: Bool { !SearchText.terms(appliedSearch).isEmpty }
    /// 검색 중이고 "전체 글" 범위를 골랐는가
    private var widened: Bool { isSearching && searchScope == .everything }

    /// 목록 쿼리: 검색 중이면 백그라운드에서 찾아 둔 글(matchKeys)만 고른다
    private var query: ArticleQuery {
        var q = makeQuery(search: appliedSearch)
        // 읽지 않음 / 나중에 읽기 화면은 방금 읽은 글을 화면을 떠날 때까지 남겨 둔다
        q.keepVisible = app.sessionReadKeys
        if q.isSearching { q.matchKeys = matchKeys }
        return q
    }

    /// 지금 입력한 말로 찾을 조건. 바뀌면 다시 찾는다.
    private var searchRequest: ArticleQuery { makeQuery(search: searchText) }

    /// 입력한 검색어의 결과를 아직 받지 못함 (기다리거나 찾는 중)
    private var searchPending: Bool {
        searchRequest.isSearching && searchRequest != searchedRequest
    }

    private func savedFirst(_ q: ArticleQuery) -> Bool {
        scope == .saved && !(q.isSearching && searchScope == .everything)
    }

    private func makeQuery(search: String) -> ArticleQuery {
        var q = ArticleQuery(search: search, nameMatchedFeedIDs: ArticleQuery.feedIDs(matching: search, in: feeds))
        let isSearching = q.isSearching
        guard !(isSearching && searchScope == .everything) else { return q }
        switch scope {
        case .all: q.unreadOnly = unreadOnly && !isSearching
        case .unread: q.unreadOnly = true
        case .saved: q.savedOnly = true
        case .starred, .highlights: q.starredOnly = true
        case .folder, .feed:
            q.feedIDs = feedIDs
            q.unreadOnly = unreadOnly && !isSearching
        }
        return q
    }

    /// 검색 조건이 바뀌거나, 검색 중 글이 새로 들어오거나 바뀌면(articlesVersion) 다시 찾는다
    private struct SearchTaskID: Equatable {
        var request: ArticleQuery
        var articlesVersion: Int
    }

    private var searchTaskID: SearchTaskID {
        let request = searchRequest
        return SearchTaskID(request: request, articlesVersion: request.isSearching ? app.articlesVersion : 0)
    }

    /// 치는 동안은 기다렸다가 백그라운드에서 찾는다. 지울 때는 바로 반영한다.
    /// 검색어는 그대로이고 글만 바뀐 경우는 기다리지 않고 다시 찾는다(이때는 "검색 중" 표시 없이 결과만 바뀐다).
    private func runSearch() async {
        let request = searchRequest
        let text = searchText
        guard request.isSearching else {
            appliedSearch = text
            matchKeys = nil
            searchedRequest = nil
            return
        }
        if request != searchedRequest, let wait = SearchDebounce.wait(before: text) {
            do { try await Task.sleep(for: wait) } catch { return }
        }
        let keys = await app.searcher().keys(for: request, savedFirst: savedFirst(request), limit: ArticleListView.fetchLimit)
        guard !Task.isCancelled else { return }
        // 같은 결과면 그대로 두어 목록을 다시 그리지 않는다. 목록은 글 id 로 그리므로 새 글이 끼어도 선택은 유지된다.
        if keys != matchKeys { matchKeys = keys }
        if appliedSearch != text { appliedSearch = text }
        searchedRequest = request
    }

    var body: some View {
        ArticleListView(query: query, savedFirst: savedFirst(query), layout: layout,
                        searchPending: searchPending, selection: $selection)
            .navigationTitle(title)
            // .task(id:) 를 쓰지 않는다: 아이폰에서 사이드바로 돌아갔다 화면을 다시 고르면 새 목록이 나타나자마자
            // onDisappear 를 받는데, 그러면 .task 가 취소된 채 검색어가 바뀌어도 다시 돌지 않아 결과가 그대로 남는다.
            .onChange(of: searchTaskID, initial: true) {
                searchTask?.cancel()
                searchTask = Task { await runSearch() }
            }
            .onChange(of: appliedSearch, initial: true) { app.searchQuery = appliedSearch.trimmingCharacters(in: .whitespaces) }
            .searchable(text: $searchText, prompt: "제목·본문·피드 이름 검색")
            .searchScopes($searchScope) {
                if scope != .all {
                    ForEach(SearchScope.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Picker("레이아웃", selection: Binding(get: { layout }, set: setLayout)) {
                            ForEach(ListLayout.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                        }
                        if scope != .unread && scope != .starred && scope != .saved {
                            Toggle(isOn: $unreadOnly) { Label("읽지 않은 글만", systemImage: "circle.inset.filled") }
                        }
                        Divider()
                        Button { listenUnread() } label: {
                            Label("읽지 않은 글 연속 듣기", systemImage: "headphones")
                        }
                        Button { confirmMarkAll = true } label: {
                            Label("모두 읽음으로 표시", systemImage: "checkmark.circle")
                        }
                    } label: {
                        Image(systemName: layout.icon)
                    }
                }
            }
            .confirmationDialog("'\(title)'의 글을 모두 읽음으로 표시할까요?", isPresented: $confirmMarkAll,
                                titleVisibility: .visible) {
                Button("모두 읽음") { markAllRead() }
            }
            .onChange(of: scope) {
                app.sessionReadKeys.removeAll()
                searchText = ""
                searchScope = .current
            }
    }

    /// 이 목록의 읽지 않은 글을 최신순으로 이어서 읽는다
    private func listenUnread() {
        let ids = feedIDs
        var descriptor: FetchDescriptor<Article> = switch scope {
        case .folder, .feed: FetchDescriptor(predicate: #Predicate { $0.isRead == false && ids.contains($0.feedID) })
        case .starred: FetchDescriptor(predicate: #Predicate { $0.isStarred })
        case .saved: FetchDescriptor(predicate: #Predicate { $0.savedAt != nil && $0.isRead == false })
        default: FetchDescriptor(predicate: #Predicate { $0.isRead == false })
        }
        descriptor.sortBy = [SortDescriptor(\.publishedAt, order: .reverse)]
        descriptor.fetchLimit = 50
        let articles = (try? context.fetch(descriptor)) ?? []
        guard let first = articles.first else { app.message = "읽지 않은 글이 없습니다."; return }
        first.setRead(true)
        SpeechPlayer.shared.play(first, queue: articles.dropFirst().map(\.key))
    }

    private func markAllRead() {
        let ids = feedIDs
        let descriptor: FetchDescriptor<Article> = switch scope {
        case .folder, .feed: FetchDescriptor(predicate: #Predicate { $0.isRead == false && ids.contains($0.feedID) })
        case .starred: FetchDescriptor(predicate: #Predicate { $0.isRead == false && $0.isStarred })
        case .saved: FetchDescriptor(predicate: #Predicate { $0.isRead == false && $0.savedAt != nil })
        default: FetchDescriptor(predicate: #Predicate { $0.isRead == false })
        }
        for article in (try? context.fetch(descriptor)) ?? [] { article.setRead(true) }
        try? context.save()
    }
}

struct ArticleListView: View {
    let layout: ListLayout
    @Binding var selection: PersistentIdentifier?
    @Query private var articles: [Article]
    @Query private var feeds: [Feed]
    /// 검색 중일 때 하이라이트·메모 후보 (단어 거르기는 highlightMatches 에서. 하이라이트는 많지 않다)
    @Query private var highlightCandidates: [Highlight]
    private let searchTerms: [String]
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    private let isSavedScope: Bool
    private let isSearching: Bool
    /// 입력한 검색어가 아직 쿼리에 들어가지 않음 (기다리는 중)
    private let searchPending: Bool
    private let searchTerm: String
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(query: ArticleQuery, savedFirst: Bool, layout: ListLayout, searchPending: Bool = false,
         selection: Binding<PersistentIdentifier?>) {
        self.layout = layout
        isSavedScope = savedFirst
        isSearching = query.isSearching
        self.searchPending = searchPending
        searchTerm = query.search.trimmingCharacters(in: .whitespacesAndNewlines)
        _selection = selection
        let order = savedFirst ? SortDescriptor(\Article.savedAt, order: .reverse)
                               : SortDescriptor(\Article.publishedAt, order: .reverse)
        var descriptor = FetchDescriptor<Article>(predicate: query.predicate, sortBy: [order])
        descriptor.fetchLimit = Self.fetchLimit
        // 목록에 필요 없는 큰 본문 컬럼(본문, 검색용 평문)은 읽지 않는다
        descriptor.propertiesToFetch = [\.key, \.feedID, \.feedTitle, \.title, \.snippet, \.imageURL,
                                        \.publishedAt, \.isRead, \.isStarred, \.contentStatusRaw,
                                        \.imagesCached, \.link, \.translatedTitle, \.savedAt]
        _articles = Query(descriptor)
        searchTerms = query.terms
        let searching = query.isSearching
        var hd = FetchDescriptor<Highlight>(predicate: #Predicate { _ in searching },
                                            sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        hd.fetchLimit = 500
        _highlightCandidates = Query(hd)
    }

    /// 인용문이나 메모에 모든 검색 단어가 들어 있는 하이라이트 (글 검색과 같은 규칙)
    private var highlightMatches: [Highlight] {
        guard !searchTerms.isEmpty else { return [] }
        return Array(highlightCandidates.lazy.filter {
            let quote = SearchText.fold($0.quote), note = SearchText.fold($0.note)
            return self.searchTerms.allSatisfy { quote.contains($0) || note.contains($0) }
        }.prefix(20))
    }

    static let fetchLimit = 1000

    private var feedsByID: [UUID: Feed] {
        Dictionary(feeds.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    var body: some View {
        let highlights = highlightMatches
        return Group {
            if articles.isEmpty && highlights.isEmpty {
                if searchPending {
                    // 한글을 치는 도중의 글자는 아무것도 맞지 않으므로 "결과 없음"을 바로 보이지 않는다
                    ProgressView("검색 중…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isSearching {
                    ContentUnavailableView.search(text: searchTerm)
                } else if isSavedScope {
                    ContentUnavailableView("나중에 읽을 글이 없습니다", systemImage: "clock",
                                           description: Text("글을 왼쪽으로 밀거나 길게 눌러 담아 두세요."))
                } else {
                    ContentUnavailableView("글이 없습니다", systemImage: "tray",
                                           description: Text("아래로 당겨 새로고침하세요."))
                }
            } else if layout == .grid && highlights.isEmpty {
                grid
            } else {
                list(highlights: highlights)
            }
        }
        .overlay(alignment: .top) {
            if searchPending && !(articles.isEmpty && highlights.isEmpty) {
                ProgressView()
                    .controlSize(.small)
                    .padding(8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 4)
                    .accessibilityLabel("검색 중")
            }
        }
        .refreshable { await app.refreshAll() }
    }

    private func list(highlights: [Highlight]) -> some View {
        let feedMap = feedsByID
        return List(selection: $selection) {
            if !highlights.isEmpty {
                Section("하이라이트·메모") {
                    ForEach(highlights) { h in
                        Button { open(h) } label: { HighlightRow(highlight: h) }
                            .buttonStyle(.plain)
                    }
                }
            }
            if isSearching && !searchPending {
                Text(articles.count >= Self.fetchLimit ? "글 \(Self.fetchLimit)개 이상" : "글 \(articles.count)개")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("searchResultCount")
            }
            ForEach(articles) { article in
                Group {
                    switch layout {
                    case .magazine: MagazineCard(article: article, feed: feedMap[article.feedID])
                    case .titles: TitleRow(article: article, feed: feedMap[article.feedID])
                    default: ListRow(article: article, feed: feedMap[article.feedID])
                    }
                }
                .tag(article.persistentModelID)
                .listRowSeparator(layout == .magazine ? .hidden : .automatic)
                .articleActions(article)
            }
        }
        .listStyle(.plain)
    }

    /// 하이라이트가 있는 글을 열고 그 위치로 이동한다
    private func open(_ h: Highlight) {
        let key = h.articleKey
        if let article = try? context.fetch(FetchDescriptor<Article>(predicate: #Predicate { $0.key == key })).first {
            app.pendingHighlightID = h.id.uuidString
            selection = article.persistentModelID
        } else if let url = URL(string: h.articleLink) {
            openURL(url)
        }
    }

    private var grid: some View {
        let feedMap = feedsByID
        let columns = [GridItem(.adaptive(minimum: sizeClass == .compact ? 150 : 220), spacing: 12)]
        return ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(articles) { article in
                    Button {
                        selection = article.persistentModelID
                    } label: {
                        GridCard(article: article, feed: feedMap[article.feedID],
                                 isSelected: selection == article.persistentModelID)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { ArticleMenu(article: article) }
                }
            }
            .padding(12)
        }
    }
}

// MARK: - 공통 동작

struct ArticleMenu: View {
    let article: Article
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { article.setRead(!article.isRead) } label: {
            Label(article.isRead ? "읽지 않음으로 표시" : "읽음으로 표시",
                  systemImage: article.isRead ? "circle.inset.filled" : "checkmark.circle")
        }
        Button { article.setStarred(!article.isStarred) } label: {
            Label(article.isStarred ? "별표 해제" : "별표", systemImage: article.isStarred ? "star.slash" : "star")
        }
        Button { article.setSaved(!article.isSaved) } label: {
            Label(article.isSaved ? "나중에 읽기 해제" : "나중에 읽기", systemImage: article.isSaved ? "clock.badge.xmark" : "clock")
        }
        if let url = URL(string: article.link) {
            Button { openURL(url) } label: { Label("Safari에서 열기", systemImage: "safari") }
            ShareLink(item: url) { Label("공유", systemImage: "square.and.arrow.up") }
        }
    }
}

extension View {
    func articleActions(_ article: Article) -> some View {
        self
            .swipeActions(edge: .leading) {
                Button { article.setRead(!article.isRead) } label: {
                    Label(article.isRead ? "안 읽음" : "읽음",
                          systemImage: article.isRead ? "circle.inset.filled" : "checkmark.circle")
                }
                .tint(.blue)
            }
            .swipeActions(edge: .trailing) {
                Button { article.setStarred(!article.isStarred) } label: {
                    Label("별표", systemImage: article.isStarred ? "star.slash" : "star")
                }
                .tint(.orange)
                Button { article.setSaved(!article.isSaved) } label: {
                    Label("나중에", systemImage: article.isSaved ? "clock.badge.xmark" : "clock")
                }
                .tint(.teal)
            }
            .contextMenu { ArticleMenu(article: article) }
    }
}
