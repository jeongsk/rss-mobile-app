import Foundation
import SwiftData

/// 검색어로 글을 찾는 일을 메인 스레드 밖에서 한다.
/// 검색용 평문 전체를 훑는 쿼리는 글이 많으면 수백 ms 가 걸려서, 메인에서 하면 목록과 입력이 멈춘다.
/// 찾은 글의 키만 돌려주고, 목록은 그 키로 메인 컨텍스트에서 다시 읽는다 (읽기 전용이라 쓰기 규칙과 충돌하지 않음).
@ModelActor
actor ArticleSearcher {
    /// `query` 에 맞는 글의 키를 목록과 같은 순서로 최대 `limit` 개
    func keys(for query: ArticleQuery, savedFirst: Bool, limit: Int) -> [String] {
        var q = query
        q.matchKeys = nil
        let order = savedFirst ? SortDescriptor(\Article.savedAt, order: .reverse)
                               : SortDescriptor(\Article.publishedAt, order: .reverse)
        var descriptor = FetchDescriptor<Article>(predicate: q.predicate, sortBy: [order])
        descriptor.fetchLimit = limit
        descriptor.propertiesToFetch = [\.key]
        return ((try? modelContext.fetch(descriptor)) ?? []).map(\.key)
    }
}
