import KanaKanjiConverterModuleWithDefaultDictionary

// 英単語の自動判定のドメインモデル（docs/english-word-judgement/design.md）
//
// 目的は「英単語を英字のまま入れる」こと。英単語の自動判定は、打ったキーのどこを英字のまま残すかを決める手段で、
// 規則（`MixedInputDetector`）とモデル（`MixedInputTagger`）の 2 つのやり方がある。
// 判定は副作用のない関数の組み合わせにし、エンジンでの変換・ファイルへの保存などの副作用は呼ぶ側（`SegmentsManager`）に置く。

/// 打ったキーの並び
public struct TypedKeys: Equatable, Sendable {
    public var characters: [Character]
    /// 並びの頭が語の頭（入力の先頭か空白の直後）か。末尾だけを調べるとき、頭が語の途中なら `false`
    public var startsAtWordBoundary: Bool

    public init(_ characters: [Character], startsAtWordBoundary: Bool = true) {
        self.characters = characters
        self.startsAtWordBoundary = startsAtWordBoundary
    }

    public init(_ text: String, startsAtWordBoundary: Bool = true) {
        self.init(Array(text), startsAtWordBoundary: startsAtWordBoundary)
    }

    public var count: Int {
        self.characters.count
    }

    public subscript(range: Range<Int>) -> String {
        String(self.characters[range])
    }
}

/// 英単語の自動判定のやり方（判定の手段）
public enum JudgementStrategy: Sendable {
    /// 規則で判定する。日本語としての読み（エンジンでの変換）があれば、辞書の当てはまり方も使う
    case rules
    /// 学習したモデルで判定する（試験中）。日本語としての読みは使わない
    case model(MixedInputTagger)
}

/// 英字のまま残す理由
public enum EnglishReason: Hashable, Sendable {
    /// 語の頭に `/` `$` `@` を打った語（`/review`・`$skill`・`@src/app.ts`）
    case prefixedWord
    /// 覚えた判定の直しで「英語」と覚えた語
    case learned
    /// 規則で英単語と判定した
    case rules
    /// モデルで英単語と判定した
    case model
}

/// 英字のまま残す範囲と、その理由。理由が複数あるのは、別の理由の範囲がつながってまとまったとき
public struct EnglishSpan: Equatable, Sendable {
    /// 打ったキーの位置の範囲
    public var range: Range<Int>
    public var reasons: Set<EnglishReason>

    public init(range: Range<Int>, reasons: Set<EnglishReason>) {
        self.range = range
        self.reasons = reasons
    }
}

/// 英単語の自動判定の結果。範囲は重ならず、前から順に並ぶ（作るときにまとめるので、崩れた結果は作れない）
public struct Judgement: Equatable, Sendable {
    public let spans: [EnglishSpan]

    /// 範囲をまとめて結果を作る。重なる範囲・つながる範囲は 1 つにまとめ、理由も合わせる
    public init(merging candidates: [(range: Range<Int>, reason: EnglishReason)]) {
        var spans: [EnglishSpan] = []
        for candidate in candidates.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) where !candidate.range.isEmpty {
            if let last = spans.last, last.range.upperBound >= candidate.range.lowerBound {
                spans[spans.count - 1] = EnglishSpan(
                    range: last.range.lowerBound..<max(last.range.upperBound, candidate.range.upperBound),
                    reasons: last.reasons.union([candidate.reason])
                )
            } else {
                spans.append(EnglishSpan(range: candidate.range, reasons: [candidate.reason]))
            }
        }
        self.spans = spans
    }

    /// 英字のまま残す範囲（打ったキーの位置）。重ならず前から順
    public var englishRanges: [Range<Int>] {
        self.spans.map(\.range)
    }

    /// `index` 番目のキーを英字のまま残すか
    public func isEnglish(at index: Int) -> Bool {
        self.spans.contains { $0.range.contains(index) }
    }

    /// 判定の結果に合わせた、キーごとの入力方式。英字のまま残すキーと空白は `.direct`、それ以外は `japanese`
    public func inputStyles(for keys: TypedKeys, japanese: InputStyle) -> [InputStyle] {
        keys.characters.indices.map { index in
            keys.characters[index] == " " || self.isEnglish(at: index) ? .direct : japanese
        }
    }
}

/// 覚える判定の直し：語（小文字）と、英語か日本語か
public struct JudgementCorrection: Equatable, Sendable {
    public let word: String
    public let language: InputLanguage

    public init(word: String, language: InputLanguage) {
        self.word = word.lowercased()
        self.language = language
    }
}

public enum EnglishWordJudgement {
    /// 英単語の自動判定。打ったキーのどこを英字のまま残すかを決める
    ///
    /// 1. 記号で始まる語（`/` `$` `@`）
    /// 2. 覚えた判定の直しで「英語」と覚えた語
    /// 3. 判定の手段（規則かモデル）で、1. と 2. に重ならない英単語
    /// 4. まとめる
    ///
    /// - Parameters:
    ///   - keys: 打ったキーの並び
    ///   - inputStyle: 日本語として打った部分のローマ字かな変換
    ///   - strategy: 判定の手段
    ///   - learned: 覚えた判定の直し
    ///   - dictionary: 英単語の辞書引き
    ///   - japaneseReading: 打ったキーを全部日本語として読んだときの語の並びを求める。規則のときだけ呼ぶ。`nil` を返すと辞書の当てはまり方は使わない
    public static func judge(
        _ keys: TypedKeys,
        inputStyle: InputStyle,
        strategy: JudgementStrategy = .rules,
        learned: MixedInputOverrides = .init(),
        dictionary: some EnglishWordChecker,
        japaneseReading: () -> MixedInputDetector.JapaneseReading? = { nil }
    ) -> Judgement {
        // 覚えた判定の直しを、英単語の辞書引きより先に当てる
        let dictionary = OverridingEnglishWordChecker(base: dictionary, overrides: learned)
        let prefixed = MixedInputDetector.passthroughRanges(in: keys.characters, startsAtWordBoundary: keys.startsAtWordBoundary)
        let learnedEnglish = MixedInputDetector.learnedEnglishRanges(in: keys.characters, avoiding: prefixed, inputStyle: inputStyle, overrides: learned)
        let fixed = Judgement(merging: prefixed.map { ($0, .prefixedWord) } + learnedEnglish.map { ($0, .learned) })
        let judged: [(range: Range<Int>, reason: EnglishReason)] = switch strategy {
        case .rules:
            MixedInputDetector.ruleRanges(
                in: keys.characters,
                inputStyle: inputStyle,
                fixed: fixed.englishRanges,
                japaneseReading: japaneseReading(),
                checker: dictionary
            ).map { ($0, .rules) }
        case .model(let tagger):
            tagger.englishRanges(in: keys.characters, inputStyle: inputStyle, checker: dictionary)
            .filter { range in
                // 前段で決めた範囲に重なるものと、「日本語」と覚えた語は英語にしない
                !fixed.englishRanges.contains { $0.overlaps(range) } && learned.language(of: keys[range]) != .japanese
            }
            .map { ($0, .model) }
        }
        return Judgement(merging: fixed.spans.flatMap { span in span.reasons.map { (span.range, $0) } } + judged)
    }
}
