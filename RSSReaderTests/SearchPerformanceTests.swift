import Testing
import Foundation
import SwiftData
@testable import RSSReader

/// 글이 많을 때 검색 쿼리 시간 점검 (디스크 저장소, 글 2만 개, 본문 평문 약 6천 자).
/// 실행: TEST_RUNNER_SEARCH_PERF=1 ./test.sh -only-testing:RSSReaderTests/SearchPerformanceTests
@MainActor
struct SearchPerformanceTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SEARCH_PERF"] != nil))
    func searchTwentyThousandArticles() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = ModelConfiguration(schema: Persistence.schema, url: dir.appendingPathComponent("perf.store"))
        let container = try ModelContainer(for: Persistence.schema, configurations: [config])
        let ctx = container.mainContext

        let words = ["스위프트", "동시성", "액터", "검색", "기능", "한국어", "개발", "블로그", "서버", "데이터",
                     "swift", "server", "cloud", "release", "update", "performance", "아이폰", "아이패드", "뉴스", "보안"]
        var rng = SystemRandomNumberGenerator()
        let feeds = (0..<50).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))! }
        let start = Date()
        for i in 0..<20_000 {
            let body = (0..<900).map { _ in words[Int(rng.next() % UInt64(words.count))] }.joined(separator: " ")
            let a = Article(key: "f|\(i)", feedID: feeds[i % feeds.count], feedTitle: "피드 \(i % 50)", guid: "\(i)",
                            title: "글 \(i)", link: "https://e/\(i)", author: nil, feedHTML: "", publishedAt: Date(timeIntervalSince1970: Double(i)))
            a.searchText = SearchText.formatMark + SearchText.fold(a.title + " " + body + (i == 7777 ? " 우아한 형제들" : ""))
            ctx.insert(a)
            if i % 2000 == 1999 { try ctx.save() }
        }
        try ctx.save()
        print("[perf] seeded 20000 in \(Date().timeIntervalSince(start))s")

        let searcher = await Task.detached { ArticleSearcher(modelContainer: container) }.value
        for (label, query) in [("rare", "우아한형제들"), ("common", "스위프트"), ("none", "없는검색어"), ("twoWords", "동시성 스위프트"), ("twoWordsNone", "스위프트 없는검색어"),
                               ("feedScoped", "동시성")] {
            var q = ArticleQuery(search: query)
            if label == "feedScoped" { q.feedIDs = [feeds[3]] }
            // 백그라운드: 본문을 훑어 키를 찾는다
            let t0 = Date()
            let keys = await searcher.keys(for: q, savedFirst: false, limit: ArticleListView.fetchLimit)
            let searchMS = Int(Date().timeIntervalSince(t0) * 1000)
            // 메인: 목록이 찾아 둔 키로 다시 읽는다
            q.matchKeys = keys
            var d = FetchDescriptor<Article>(predicate: q.predicate, sortBy: [SortDescriptor(\.publishedAt, order: .reverse)])
            d.fetchLimit = ArticleListView.fetchLimit
            d.propertiesToFetch = [\.key, \.feedID, \.feedTitle, \.title, \.snippet, \.publishedAt, \.isRead]
            let t1 = Date()
            let n = try ModelContext(container).fetch(d).count
            let listMS = Int(Date().timeIntervalSince(t1) * 1000)
            print("[perf] \(label) '\(query)': \(keys.count) keys, background \(searchMS) ms, main list \(n) rows \(listMS) ms")
            #expect(n == keys.count)
        }
    }
}
