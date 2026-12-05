// 英単語の辞書引き：ある綴りが英単語の辞書に載っているかを調べる（英単語の自動判定の材料。docs/english-word-judgement/design.md）

/// 英単語の辞書引き。アプリでは英単語の語彙（`LayeredEnglishWordChecker`）を使う
public protocol EnglishWordChecker: Sendable {
    /// 小文字にした語を受け取る
    func isEnglishWord(_ word: String) -> Bool
}

/// 英単語の辞書引きを語ごとに覚えて使い回す。打つたびに同じ語を何度も調べないため
final class CachingEnglishWordChecker: EnglishWordChecker, @unchecked Sendable {
    private let base: any EnglishWordChecker
    private var results: [String: Bool] = [:]

    init(base: any EnglishWordChecker) {
        self.base = base
    }

    func isEnglishWord(_ word: String) -> Bool {
        if let cached = self.results[word] {
            return cached
        }
        let result = self.base.isEnglishWord(word)
        // 覚えすぎないよう、ある程度たまったら捨てる
        if self.results.count > 10_000 {
            self.results.removeAll(keepingCapacity: true)
        }
        self.results[word] = result
        return result
    }
}

/// 覚えた判定の直しを、英単語の辞書引きより先に当てる
struct OverridingEnglishWordChecker<Base: EnglishWordChecker>: EnglishWordChecker {
    let base: Base
    let overrides: MixedInputOverrides

    func isEnglishWord(_ word: String) -> Bool {
        switch self.overrides.language(of: word) {
        case .english:
            true
        case .japanese:
            false
        case nil:
            self.base.isEnglishWord(word)
        }
    }
}
