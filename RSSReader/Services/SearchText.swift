import Foundation

/// 검색용 글자 정규화. 저장하는 검색용 평문과 검색어를 같은 규칙으로 접어서 `contains` 로 비교한다.
/// - 대소문자, 악센트(é → e), 전각/반각(Ｓ → s)을 무시한다
/// - 공백을 모두 지운다: "기술 블로그"와 "기술블로그"가 서로 찾힌다 (한국어 띄어쓰기가 제각각이라서)
/// - 조합형(NFD)으로 들어온 한글도 완성형(NFC)으로 맞춘다
enum SearchText {
    /// 저장하는 검색용 평문 맨 앞에 붙이는 표시. 검색어로는 칠 수 없는 글자다.
    /// 접는 규칙을 바꾸면 다른 글자(U+0002 …)로 바꾼다. 표시가 다른 글은 실행할 때 다시 만든다.
    static let formatMark = "\u{1}"

    static func fold(_ text: String) -> String {
        let folded = text.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .precomposedStringWithCanonicalMapping
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: folded.unicodeScalars.lazy.filter { !$0.properties.isWhitespace && !ignorable.contains($0) })
        return String(scalars)
    }

    /// 검색창 입력을 찾을 말로 바꾼다. 빈 문자열이면 검색하지 않는다.
    /// 한글을 치는 도중 끝에 붙은 낱자("스위ㅍ"의 ㅍ)는 빼고 찾는다. 낱자만 있으면 그대로 둔다.
    static func needle(_ query: String) -> String {
        var scalars = Array(fold(query).unicodeScalars)
        while let last = scalars.last, isJamo(last), scalars.count > 1 { scalars.removeLast() }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// 검색창 입력을 공백으로 나눈 검색 단어들. 단어마다 `needle` 과 같은 규칙을 쓴다.
    /// 글은 모든 단어를 순서와 상관없이 포함해야 맞는다. 같은 단어나 다른 단어에 들어 있는 단어는 뺀다(결과가 같으므로).
    static func terms(_ query: String) -> [String] {
        var unique: [String] = []
        for part in query.split(whereSeparator: { $0.isWhitespace }) {
            let term = needle(String(part))
            if !term.isEmpty && !unique.contains(term) { unique.append(term) }
        }
        return unique.filter { term in !unique.contains { $0 != term && $0.contains(term) } }
    }

    /// 화면에서 바로 거르는 짧은 글자(피드 이름 등)용: 모든 검색 단어가 들어 있는가
    static func matches(_ text: String, terms: [String]) -> Bool {
        let folded = fold(text)
        return terms.allSatisfy { folded.contains($0) }
    }

    /// 낱자(초성·중성·종성). 호환용 자모(ㄱ)는 fold 에서 조합용 자모(ᄀ)로 바뀐다.
    private static func isJamo(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xD7B0...0xD7FF: true
        default: false
        }
    }

    /// 보이지 않는 글자 (zero-width space, joiner, BOM)
    private static let ignorable: Set<Unicode.Scalar> = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}"]
}

/// 검색어 입력을 바로 쿼리에 넣지 않고 잠깐 기다렸다가 넣는다 (치는 동안 매번 전체 글을 훑지 않도록).
enum SearchDebounce {
    static let delay = Duration.milliseconds(300)

    /// 이 입력을 쿼리에 넣기 전에 기다릴 시간. nil 이면 바로 넣는다 (검색어를 지운 경우).
    static func wait(before typed: String) -> Duration? {
        SearchText.terms(typed).isEmpty ? nil : delay
    }
}
