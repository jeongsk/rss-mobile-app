import Foundation
import SwiftData

/// 글 목록의 조건 하나로 합친 쿼리. 화면(스코프)과 검색어를 한 Predicate 로 만든다.
struct ArticleQuery: Equatable, Sendable {
    /// nil 이면 피드 제한 없음
    var feedIDs: [UUID]?
    var starredOnly = false
    var savedOnly = false
    var unreadOnly = false
    /// 읽음 처리했지만 이 화면을 떠날 때까지는 목록에 남겨 둘 글
    var keepVisible: Set<String> = []
    /// 검색창에 입력한 그대로의 말
    var search = ""
    /// 검색 단어 → 지금 이름이 그 단어와 맞는 피드. 글에 저장된 피드 이름은 구독 이름을 바꾸기 전 것일 수 있어서 따로 넣는다.
    var nameMatchedFeedIDs: [String: [UUID]] = [:]
    /// 검색 결과로 이미 찾은 글의 키 (ArticleSearcher). 있으면 본문을 다시 훑지 않고 이 글들만 고른다.
    var matchKeys: [String]?

    /// 검색 단어들 (정규화함). 모든 단어가 순서와 상관없이 들어 있는 글을 찾는다. 비어 있으면 검색하지 않는다.
    var terms: [String] { SearchText.terms(search) }
    var isSearching: Bool { !terms.isEmpty }

    /// 검색어는 정규화한 단어로 비교한다 (공백만 다른 입력은 같은 검색)
    static func == (l: ArticleQuery, r: ArticleQuery) -> Bool {
        l.feedIDs == r.feedIDs && l.starredOnly == r.starredOnly && l.savedOnly == r.savedOnly
            && l.unreadOnly == r.unreadOnly && l.keepVisible == r.keepVisible && l.terms == r.terms
            && l.nameMatchedFeedIDs == r.nameMatchedFeedIDs && l.matchKeys == r.matchKeys
    }

    /// 검색 단어마다 `feeds` 중 지금 이름에 그 단어가 들어 있는 피드
    static func feedIDs(matching search: String, in feeds: [Feed]) -> [String: [UUID]] {
        let terms = SearchText.terms(search)
        guard !terms.isEmpty else { return [:] }
        let titles = feeds.map { ($0.id, SearchText.fold($0.title)) }
        var map: [String: [UUID]] = [:]
        for term in terms {
            let ids = titles.filter { $0.1.contains(term) }.map(\.0)
            if !ids.isEmpty { map[term] = ids }
        }
        return map
    }

    var predicate: Predicate<Article> {
        let useFeeds = feedIDs != nil
        let ids = feedIDs ?? []
        let starred = starredOnly
        let saved = savedOnly
        let unread = unreadOnly
        // 컴파일러가 한 번에 못 풀 만큼 커지지 않도록 조건을 쪼갠 변형 중 하나를 고르고, 검색 단어는 단어마다 따로 만들어 잇는다.
        if let keys = matchKeys {
            // 화면 조건도 함께 걸어서, 검색 결과에서 별표를 끄면 별표 화면에서 바로 빠지게 한다
            if useFeeds {
                return #Predicate<Article> { a in
                    keys.contains(a.key) && ids.contains(a.feedID) && (!unread || a.isRead == false)
                }
            }
            return #Predicate<Article> { a in
                keys.contains(a.key)
                    && (!starred || a.isStarred) && (!saved || a.savedAt != nil) && (!unread || a.isRead == false)
            }
        }
        let terms = terms
        if terms.isEmpty {
            let keep = Array(keepVisible)
            if useFeeds {
                return #Predicate<Article> { a in
                    keep.contains(a.key) || (ids.contains(a.feedID) && (!unread || a.isRead == false))
                }
            }
            return #Predicate<Article> { a in
                keep.contains(a.key)
                    || ((!starred || a.isStarred) && (!saved || a.savedAt != nil) && (!unread || a.isRead == false))
            }
        }
        // 검색 중에는 남겨 둘 글(keepVisible) 없이 결과만 보여준다
        var combined: Predicate<Article> = useFeeds
            ? #Predicate<Article> { a in ids.contains(a.feedID) && (!unread || a.isRead == false) }
            : #Predicate<Article> { a in
                (!starred || a.isStarred) && (!saved || a.savedAt != nil) && (!unread || a.isRead == false)
            }
        for term in terms {
            // searchText 는 SearchText.fold 로 접어 둔 값이라 대소문자·공백 구분 없는 contains 로 충분하다
            let named = nameMatchedFeedIDs[term] ?? []
            let termPredicate = #Predicate<Article> { a in a.searchText.contains(term) || named.contains(a.feedID) }
            let previous = combined
            combined = #Predicate<Article> { a in previous.evaluate(a) && termPredicate.evaluate(a) }
        }
        return combined
    }
}
