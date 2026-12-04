import KanaKanjiConverterModuleWithDefaultDictionary

/// 英単語かどうかの判定。アプリでは macOS のスペルチェッカーを使う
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

/// 利用者が直した見分けを、英単語の辞書引きより先に当てる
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

/// 日本語のローマ字と英単語が混ざった入力から、英字のまま渡す範囲を見つける（仕様の 10.）
///
/// - ローマ字として読めずに英字が残る位置を含み、英単語と認められる部分は英語とする（「stacked」→「sたcけd」）
/// - 大文字で始まる語は英語とする（「PR」「Stacked」「GitHub」）
/// - 日本語として読んだときに辞書の語に収まらない英単語は英語とする（「commit＋site」→「こっ｜みつ｜ィて」）。
///   日本語として打った部分は辞書の長い語にまとまり（「酒」「に来てください」）、英語として打った部分は細切れや
///   辞書にない字の並べ方で埋められる（「こっ｜みつ｜ィ」「キテ」）ことを使う
public enum MixedInputDetector {
    /// エンジンが辞書にない字の並べ方で埋めた要素の mid
    fileprivate static let unknownWordMid = 501
    /// 英単語として探す最大の長さ
    fileprivate static let maxWordLength = 15

    /// 促音（っ）として重ねた子音の組か（notti の tt）。w は review｜wo のように英単語の末尾と「を」が重なるので除く
    static func isSokuonPair(_ previous: Character, _ next: Character) -> Bool {
        previous == next && "bcdfghjkmprstz".contains(next)
    }

    /// `end` の前後の文字が、促音（っ）を作る重ねた子音の組か。前の文字がすでに前の文字と組んで促音になっているとき
    /// （access｜suru の ss｜s は、ss が「っ」になったあとの s が 1 つ余る）は、後ろとは組まない
    static func joinsAsSokuon(_ chars: [Character], end: Int) -> Bool {
        guard end >= 1, end < chars.count, Self.isSokuonPair(chars[end - 1], chars[end]) else {
            return false
        }
        return !(end >= 2 && chars[end - 2] == chars[end - 1])
    }

    /// 打った文字を全部日本語として読んで変換したときの 1 位の語の並び
    public struct JapaneseReading: Sendable {
        public var elements: [DicdataElement]
        /// 調べる文字の並びの先頭が、読みの何文字目に当たるか（末尾だけを調べるとき）
        public var offset: Int

        public init(elements: [DicdataElement], offset: Int = 0) {
            self.elements = elements
            self.offset = offset
        }
    }

    /// - Parameters:
    ///   - typed: 打った文字の並び
    ///   - inputStyle: 日本語として打った部分のローマ字かな変換
    ///   - japaneseReading: 日本語として読んだときの語の並び。`nil` なら辞書による見分けはしない
    ///   - startsAtWordBoundary: `typed` の頭が語の頭（入力の先頭か空白の直後）か。末尾だけを調べるときに使う
    /// - Returns: 英字のまま渡す範囲（`typed` の位置）。重ならず、前から順
    public static func englishRanges(
        in typed: [Character],
        inputStyle: InputStyle,
        japaneseReading: JapaneseReading? = nil,
        startsAtWordBoundary: Bool = true,
        overrides: MixedInputOverrides = .init(),
        tagger: MixedInputTagger? = nil,
        checker baseChecker: some EnglishWordChecker
    ) -> [Range<Int>] {
        // 利用者が「日本語」と直した語は英単語と認めず、「英語」と直した語は英単語と認める
        let checker = OverridingEnglishWordChecker(base: baseChecker, overrides: overrides)
        let fixedRanges = Self.passthroughRanges(in: typed, startsAtWordBoundary: startsAtWordBoundary)
        let passthroughRanges = Self.merged(
            fixedRanges + Self.learnedEnglishRanges(in: typed, avoiding: fixedRanges, inputStyle: inputStyle, overrides: overrides)
        )
        let overlapsPassthrough = { (range: Range<Int>) in passthroughRanges.contains { $0.overlaps(range) } }
        if let tagger {
            // 学習したモデルで見分ける。前段の決まり（/ $ @ の語・覚えた見分け）はそのまま当て、「日本語」と覚えた語は英語にしない
            let modelRanges = tagger.englishRanges(in: typed, inputStyle: inputStyle, checker: checker).filter { range in
                !overlapsPassthrough(range) && overrides.language(of: String(typed[range])) != .japanese
            }
            return Self.merged(passthroughRanges + modelRanges)
        }
        let lowercaseRanges = Self.lowercaseEnglishRanges(in: typed, inputStyle: inputStyle, checker: checker)
            .filter { !overlapsPassthrough($0) }
        let capitalizedRanges = Self.capitalizedRanges(in: typed, avoiding: lowercaseRanges, inputStyle: inputStyle, checker: checker)
            .filter { !overlapsPassthrough($0) }
        let ruleRanges = Self.merged(passthroughRanges + lowercaseRanges + capitalizedRanges)
        guard let japaneseReading else {
            return ruleRanges
        }
        let rule = DictionaryRule(chars: typed, reading: japaneseReading, inputStyle: inputStyle, checker: checker)
        return Self.merged(ruleRanges + rule.englishRanges(avoiding: ruleRanges))
    }

    // MARK: - 記号で始まる語

    /// AI エージェントへの入力で打つ語の頭の記号（`/review`・`$skill`・`@src/app.ts`）
    static let passthroughPrefixes: Set<Character> = ["/", "$", "@"]

    /// 語の頭（入力の先頭か空白の直後）に `/` `$` `@` を打った語の範囲。記号から次の空白の手前までを、
    /// 日本語に変換せずに英字のまま渡す。語の途中の記号（`mail@example`・`ab/cd`）は含めない
    public static func passthroughRanges(in typed: [Character], startsAtWordBoundary: Bool = true) -> [Range<Int>] {
        var found: [Range<Int>] = []
        var index = 0
        while index < typed.count {
            let atWordStart = index == 0 ? startsAtWordBoundary : typed[index - 1] == " "
            guard atWordStart, Self.passthroughPrefixes.contains(typed[index]) else {
                index += 1
                continue
            }
            let end = typed[index...].firstIndex(of: " ") ?? typed.count
            found.append(index..<end)
            index = end
        }
        return found
    }

    // MARK: - 利用者が直した見分け

    /// 「英語」と覚えた語を打った範囲。日本語の部分がローマ字として読み切れている位置から始まり、
    /// 終わりが後ろの文字と音節を組まない（「kite｜ru」の e の後ろは母音でない）ものだけ。長いものを優先する
    static func learnedEnglishRanges(
        in chars: [Character],
        avoiding fixedRanges: [Range<Int>],
        inputStyle: InputStyle,
        overrides: MixedInputOverrides
    ) -> [Range<Int>] {
        guard !overrides.englishWords.isEmpty else {
            return []
        }
        var found: [Range<Int>] = []
        var segmentStart = 0
        var clean = Self.cleanFlags(chars, from: 0, inputStyle: inputStyle)
        var start = 0
        while start < chars.count {
            if let fixed = fixedRanges.first(where: { $0.contains(start) }) {
                start = fixed.upperBound
                segmentStart = start
                clean = start < chars.count ? Self.cleanFlags(chars, from: start, inputStyle: inputStyle) : []
                continue
            }
            let atBoundary = start == 0 || chars[start - 1] == " " || clean[start - segmentStart]
            let maxEnd = min(chars.count, start + Self.maxWordLength)
            let end: Int? = if atBoundary, chars[start].isLetter, chars[start].isASCII {
                stride(from: maxEnd, through: start + 1, by: -1).first { end in
                    let word = String(chars[start..<end])
                    return word.allSatisfy { $0.isASCII && $0.isLetter }
                        && overrides.language(of: word) == .english
                        && !fixedRanges.contains { $0.overlaps(start..<end) }
                        && !Self.joinsFollowingSyllable(chars, end: end)
                }
            } else {
                nil
            }
            guard let end else {
                start += 1
                continue
            }
            found.append(start..<end)
            start = end
            segmentStart = end
            clean = end < chars.count ? Self.cleanFlags(chars, from: end, inputStyle: inputStyle) : []
        }
        return found
    }

    /// 変換パネルで選び直した文節から、覚える見分けを決める
    /// - Parameters:
    ///   - selectedSurface: 選んだ表記
    ///   - typed: 文節を打ったキーと、英字のまま渡したか
    /// - Returns: 覚える語と言語。覚えることがなければ `nil`
    public static func correction(selectedSurface: String, typed: [(character: Character?, isDirect: Bool)]) -> (word: String, language: InputLanguage)? {
        let leadingWord = String(selectedSurface.prefix { $0.isASCII && $0.isLetter })
        if leadingWord.count >= 2, typed.count >= leadingWord.count {
            // 打ったとおりの英字を選んだ：その部分を日本語として読んでいたなら「英語」と覚える
            let head = typed.prefix(leadingWord.count)
            let typedHead = String(head.compactMap(\.character))
            guard typedHead.lowercased() == leadingWord.lowercased(), !head.allSatisfy(\.isDirect) else {
                return nil
            }
            return (leadingWord.lowercased(), .english)
        }
        guard !selectedSurface.contains(where: { $0.isASCII && $0.isLetter }) else {
            return nil
        }
        // 英字を含まない候補を選んだ：英字のまま渡していた英字の並びを「日本語」と覚える
        let direct = typed.drop { !$0.isDirect }.prefix { $0.isDirect && $0.character.map { $0.isASCII && $0.isLetter } == true }
        let word = String(direct.compactMap(\.character))
        guard word.count >= 2 else {
            return nil
        }
        return (word.lowercased(), .japanese)
    }

    /// `end` の手前の文字が、後ろの文字と組んで 1 つの音節になるか（「kit｜e」「not｜ti」「nod｜hi」）
    private static func joinsFollowingSyllable(_ chars: [Character], end: Int) -> Bool {
        guard end < chars.count else {
            return false
        }
        let next = Character(chars[end].lowercased())
        if !next.isASCII || !next.isLetter {
            return false
        }
        let last = Character(chars[end - 1].lowercased())
        if "aiueo".contains(last) {
            // 母音の後ろに子音が続くのは、次の音節の頭（「kite｜kudasai」）
            return false
        }
        return "aiueoy".contains(next) || Self.joinsAsSokuon(chars, end: end) || (next == "h" && "cdstw".contains(last))
    }

    // MARK: - 辞書の当てはまり方による見分け

    /// 英単語の終わりを日本語として読んだときに、付属語として末尾に来てよい 1 文字（助詞・助動詞）
    fileprivate static let functionWordTails: Set<String> = [
        "て", "で", "に", "を", "は", "が", "の", "と", "も", "へ", "や", "か", "よ", "ね", "な", "た", "だ", "し", "さ", "わ", "ぞ", "ぜ", "ば", "ら", "る"
    ]

    /// 日本語として読んだときの語の読みの範囲と、その語の表記の様子
    private struct WordSpan {
        let range: Range<Int>
        /// 片仮名だけの語か
        let isKatakana: Bool
        /// 表記が 1 文字の語か（「海」）。読みの途中が字の切れ目にならない
        let isSingleCharacter: Bool
    }

    private struct DictionaryRule {
        let chars: [Character]
        let inputStyle: InputStyle
        let checker: any EnglishWordChecker
        /// 先頭から k 文字を日本語として読んだときの、読みの中での位置
        let kanaLengths: [Int]
        /// 先頭から k 文字の読みが、全体の読みの頭と一致しているか（音節の途中で切れていないか）
        let alignedPrefixes: [Bool]
        /// 語ごとの読みの範囲と、辞書の語か
        let elementRanges: [(range: Range<Int>, isDictionaryWord: Bool)]
        let elements: [DicdataElement]
        /// 語の途中で英単語を始めない語の読みの範囲と、片仮名だけの語か。辞書の語に加え、学習した片仮名語（「コマンド」）も含む
        let wordRanges: [WordSpan]

        init(chars: [Character], reading: JapaneseReading, inputStyle: InputStyle, checker: any EnglishWordChecker) {
            self.chars = chars
            self.inputStyle = inputStyle
            self.checker = checker
            var kanaLengths = [reading.offset]
            var prefixes = [""]
            var text = ComposingText()
            for character in chars {
                text.insertAtCursorPosition(String(character), inputStyle: inputStyle)
                kanaLengths.append(reading.offset + text.convertTarget.count)
                prefixes.append(text.convertTarget)
            }
            self.kanaLengths = kanaLengths
            let whole = text.convertTarget
            self.alignedPrefixes = prefixes.map { whole.hasPrefix($0) }
            var elementRanges: [(range: Range<Int>, isDictionaryWord: Bool)] = []
            var wordRanges: [WordSpan] = []
            var position = 0
            for element in reading.elements {
                let range = position..<(position + element.ruby.count)
                elementRanges.append((range, Self.isDictionaryWord(element)))
                if !Self.isFiller(element) {
                    wordRanges.append(WordSpan(
                        range: range,
                        isKatakana: element.word.unicodeScalars.allSatisfy { (0x30A1...0x30FC).contains($0.value) },
                        isSingleCharacter: element.word.count == 1
                    ))
                }
                position += element.ruby.count
            }
            self.elementRanges = elementRanges
            self.wordRanges = wordRanges
            self.elements = reading.elements
        }

        /// エンジンが辞書にない字の並べ方で埋めた要素か（「こっ｜みつ｜ィ」）。mid 501 には辞書の複合語（「割引率」）も
        /// あるので、漢字を含むものは埋めた要素とみなさない
        private static func isFiller(_ element: DicdataElement) -> Bool {
            element.mid == MixedInputDetector.unknownWordMid && LiveConversionConfidence.isKanaOnly(element.word)
        }

        /// 辞書の語として数えるか。辞書にない字の並べ方で埋めた要素と、学習から来たかなだけの語
        /// （英単語をローマ字のつもりで打って確定した「コッミツィテ」など）は数えない
        private static func isDictionaryWord(_ element: DicdataElement) -> Bool {
            if Self.isFiller(element) {
                return false
            }
            if element.metadata.contains(.isLearned), LiveConversionConfidence.isKanaOnly(element.word) {
                return false
            }
            return true
        }

        func englishRanges(avoiding ruleRanges: [Range<Int>]) -> [Range<Int>] {
            var found: [Range<Int>] = []
            var start = 0
            // 直前の英単語の後ろ（segmentStart）から k 文字目までが、ローマ字として読み切れているか
            var segmentStart = 0
            var clean = MixedInputDetector.cleanFlags(self.chars, from: 0, inputStyle: self.inputStyle)
            while start < self.chars.count {
                if let rule = ruleRanges.first(where: { $0.contains(start) }) {
                    // 規則で英語と決まった部分は飛ばし、その後ろから読み直す
                    start = rule.upperBound
                } else if self.chars[start].isLowercase, clean[start - segmentStart],
                          // 全体の読みと位置が合う所からだけ（commit｜site の s は、全体の読みでは「つぃ」の途中）
                          self.alignedPrefixes[start],
                          let end = self.wordEnd(from: start, avoiding: ruleRanges, isClean: { clean[$0 - segmentStart] }) {
                    found.append(start..<end)
                    start = end
                } else {
                    start += 1
                    continue
                }
                if start < self.chars.count {
                    segmentStart = start
                    clean = MixedInputDetector.cleanFlags(self.chars, from: start, inputStyle: self.inputStyle)
                }
            }
            return found
        }

        /// `start` から始まる英単語の終わり。見つからなければ `nil`
        private func wordEnd(from start: Int, avoiding ruleRanges: [Range<Int>], isClean: (Int) -> Bool) -> Int? {
            for end in stride(from: min(self.chars.count, start + MixedInputDetector.maxWordLength), through: start + 3, by: -1) {
                let word = self.chars[start..<end]
                guard word.allSatisfy(\.isLowercase),
                      !ruleRanges.contains(where: { $0.overlaps(start..<end) }),
                      !self.joinsNextSyllable(end),
                      !self.splitsBeforeGeminate(end),
                      // ローマ字として読める英単語は、終わりも音節の切れ目に合っているものだけ
                      !MixedInputDetector.isCleanRomaji(word, inputStyle: self.inputStyle) || isClean(end),
                      !self.isUnfinishedRomaji(word, end: end),
                      self.checker.isEnglishWord(String(word)),
                      self.readsUnnaturallyWithNext(start, end) || self.isFollowedByParticleAfterN(start, end) || self.isFollowedByParticleWoAfterN(start, end) || self.endsWithDeBeforeWo(start, end) || self.startsWithParticleAfterSpace(start, end) || !self.isCoveredByDictionaryWord(start, end),
                      !self.cutsDictionaryWord(at: start),
                      !self.cutsKanaWord(atEnd: end),
                      self.endsWithDeBeforeWo(start, end) || self.startsWithParticleAfterSpace(start, end) || !self.isSpelledByDictionaryWords(start, end, englishRanges: ruleRanges) else {
                    continue
                }
                // 後ろに母音が続くなら s は日本語の側に回す（commits＋ite → commit＋site）
                if self.chars[end - 1] == "s", end < self.chars.count, "aiueo".contains(self.chars[end]),
                   self.checker.isEnglishWord(String(self.chars[start..<(end - 1)])) {
                    return end - 1
                }
                return end
            }
            return nil
        }

        /// 最後の子音が後ろと組んで自然な音節になる切り方か。sake｜wo の kew、nod｜hi の dhi（でぃ）、
        /// 促音の重ねた子音の間で切る not｜ti（のっち）
        private func joinsNextSyllable(_ end: Int) -> Bool {
            guard end < self.chars.count, !"aiueo".contains(self.chars[end - 1]) else {
                return false
            }
            if "aiueoy".contains(self.chars[end]) {
                return true
            }
            if MixedInputDetector.joinsAsSokuon(self.chars, end: end) {
                return true
            }
            return self.chars[end] == "h" && "cdstw".contains(self.chars[end - 1])
        }

        /// 英単語の終わりのすぐ後ろに、同じ子音が 2 つ続くか。日本語の語は重ねた子音で始まらないので、
        /// 語の途中で切っている（「deco｜mmand」は command の co｜mm を切っている）
        private func splitsBeforeGeminate(_ end: Int) -> Bool {
            end + 1 < self.chars.count && MixedInputDetector.isSokuonPair(self.chars[end], self.chars[end + 1])
        }

        /// 入力の末尾で、子音を打ちかけているだけの語か（「komanndoh」の doh は、次に a を打てば「どは」）。
        /// まだ英語か決めない
        private func isUnfinishedRomaji(_ word: ArraySlice<Character>, end: Int) -> Bool {
            guard end == self.chars.count, !MixedInputDetector.isCleanRomaji(word, inputStyle: self.inputStyle) else {
                return false
            }
            return "aiueo".contains { vowel in
                MixedInputDetector.isCleanRomaji(word + [vowel], inputStyle: self.inputStyle)
            }
        }

        /// 英単語の頭が、日本語として読んだときの語の途中に当たるか（「ディレクトリ＋で」の ride、「コマンド＋は」の doha、
        /// 「コマ＋n」の man）。学習した片仮名語も語として数える（英単語を誤って確定した「コッミツィテ」でも、
        /// commit は語の頭から始まるので止めない）。「を得」の「え」から始まる edit、「意図」の「と」から始まる token のように、
        /// 表記が 2 文字以上の語の 2 文字目に当たるだけなら切ってよい（字の切れ目のことがある）。「海（うみ）」の「み」から
        /// 始まる mini のように、表記が 1 文字の語の読みの途中は字の切れ目ではないので切らない（「海に行く」が「有mini行く」になっていた）
        private func cutsDictionaryWord(at start: Int) -> Bool {
            let position = self.kanaLengths[start]
            return self.wordRanges.contains { word in
                word.range.lowerBound < position && position < word.range.upperBound
                    && (word.isKatakana || word.range.lowerBound + 2 <= position || word.isSingleCharacter)
            }
        }

        /// 英単語の終わりが、辞書にあるひらがなだけの語（「れる」「ます」）の途中に当たるか。語の途中で英単語が終わることは
        /// ないので、日本語の語の一部（「ire＋ru」の「い＋れる」の re）を英単語に取り込んでいる。
        /// 終わりが音節の切れ目に合っているときだけ調べる（合っていないと読みの位置がずれる）
        private func cutsKanaWord(atEnd end: Int) -> Bool {
            guard self.alignedPrefixes[end] else {
                return false
            }
            let position = self.kanaLengths[end]
            return zip(self.elementRanges, self.elements).contains { entry in
                let (element, data) = entry
                return element.isDictionaryWord && element.range.count >= 2
                    && element.range.lowerBound < position && position < element.range.upperBound
                    && data.word == KanaNaturalness.hiragana(data.ruby)
            }
        }

        /// 英単語の範囲が、辞書の語を並べた 1 つの文節としてぴったり読め、ひらがな 1 文字の付属語で終わるか
        /// （「ように＋し＋て」の site、「来＋て」の kite）。文節が分かれる並び（rebase の「レバ｜背」）や、
        /// 付属語で終わらない並び（issue の「いッ＋末」）は英語のまま。
        /// 終わりが音節の切れ目に合っていないときは、読みの位置がずれるので調べない。
        /// 先頭の語が前の英単語の読みにまたがっていてもよい（merge｜site は「げし｜て」でなく「解し｜て」と読まれる）
        private func isSpelledByDictionaryWords(_ start: Int, _ end: Int, englishRanges: [Range<Int>]) -> Bool {
            guard self.alignedPrefixes[end] else {
                return false
            }
            let span = self.kanaLengths[start]..<self.kanaLengths[end]
            let covering = self.elementRanges.indices.filter { self.elementRanges[$0].range.overlaps(span) }
            guard let first = covering.first, let last = covering.last,
                  self.elementRanges[first].range.lowerBound == span.lowerBound
                    || self.startsInsideEnglishReading(self.elementRanges[first].range, spanStart: span.lowerBound, englishRanges: englishRanges),
                  self.elementRanges[last].range.upperBound >= span.upperBound,
                  covering.allSatisfy({ self.elementRanges[$0].isDictionaryWord }) else {
                return false
            }
            let words = Array(self.elements[first...last])
            // 最後の語が範囲の終わりを越えて続くとき（解し｜てからで の「て」）は、範囲に入る 1 文字を付属語とみなす
            let extendsPastSpan = self.elementRanges[last].range.upperBound > span.upperBound
            guard words.count >= 2, let lastWord = words.last?.word,
                  let tail = extendsPastSpan ? lastWord.first.map(String.init) : lastWord,
                  tail.count == 1,
                  tail.unicodeScalars.allSatisfy({ (0x3041...0x3096).contains($0.value) }),
                  // 付属語（助詞・助動詞）に限る。「げ」のような語の一部（「パ＋げ」の page）は付属語ではない
                  MixedInputDetector.functionWordTails.contains(tail),
                  !extendsPastSpan || self.elementRanges[last].range.lowerBound + 1 == span.upperBound else {
                return false
            }
            return Candidate.makePrefixClauseCandidate(data: words).data.count == words.count
        }

        /// 語の読みの頭が、すぐ前の英単語を日本語として読んだ読みの中にあり、英単語の後ろの読みの頭（`spanStart`）で
        /// 語の途中に入るだけか
        private func startsInsideEnglishReading(_ element: Range<Int>, spanStart: Int, englishRanges: [Range<Int>]) -> Bool {
            element.lowerBound < spanStart && englishRanges.contains { range in
                self.kanaLengths[range.lowerBound] <= element.lowerBound && spanStart == self.kanaLengths[range.upperBound]
            }
        }

        /// 英単語の候補と、そのすぐ後ろの 2 文字を日本語として読むと、日本語にはない並びになるか（`KanaNaturalness`）。
        /// 「bug＋wo」は「ぶぐぉ」、「tag＋wo」は「たぐぉ」になるので、辞書の語に収まって見えても英単語と読む
        private func readsUnnaturallyWithNext(_ start: Int, _ end: Int) -> Bool {
            let upper = min(self.chars.count, end + 2)
            guard upper > end else {
                return false
            }
            return KanaNaturalness.isUnnatural(MixedInputDetector.convert(self.chars[start..<upper], inputStyle: self.inputStyle))
                || self.isFollowedByNonRomajiConsonants(end)
        }

        /// 英単語の候補のすぐ後ろに、母音を足しても日本語のローマ字にならない子音が 2 つ続くか（「main＋br」の br）。
        /// 日本語の音節はこの並びでは始まらないので、後ろは別の英単語の頭と読み、候補で切る（「main＋branch」）
        private func isFollowedByNonRomajiConsonants(_ end: Int) -> Bool {
            guard end + 1 < self.chars.count else {
                return false
            }
            let tail = self.chars[end...(end + 1)]
            guard tail.allSatisfy({ $0.isLowercase && $0.isASCII && !"aiueo".contains($0) }) else {
                return false
            }
            return !"aiueo".contains { vowel in
                MixedInputDetector.isCleanRomaji(tail + [vowel], inputStyle: self.inputStyle)
            }
        }

        /// 「n」で終わる長めの語の直後に、助詞「の」「に」を打つ「no」「ni」が続くか。日本語のローマ字では「nn」のあとに母音が
        /// 続くと「んお」「んい」になる（「んの」は nnno と打つ）ので、「ん」のすぐ後ろの「no」「ni」は日本語の「…んの」ではなく、
        /// 英単語の後ろの助詞と読む（「token＋no」が「都県お」）。短い語（「kin」）は日本語の語と区別がつかないので 4 文字から
        private func isFollowedByParticleAfterN(_ start: Int, _ end: Int) -> Bool {
            guard end - start >= 4, end + 1 < self.chars.count, self.chars[end - 1] == "n", self.chars[end] == "n" else {
                return false
            }
            return self.chars[end + 1] == "o" || self.chars[end + 1] == "i"
        }

        /// 「n」で終わる長い語（5 文字以上）の直後に、助詞「を」を打つ「wo」が続くか。英単語の後ろの助詞「を」と読む
        /// （「token＋wo」が「都県を」）。短い語（「kenwo」「honwo」）は日本語の「…んを」と区別がつかないので 5 文字から
        private func isFollowedByParticleWoAfterN(_ start: Int, _ end: Int) -> Bool {
            guard end - start >= 5, end + 1 < self.chars.count, self.chars[end - 1] == "n" else {
                return false
            }
            return self.chars[end] == "w" && self.chars[end + 1] == "o"
        }

        /// 「で」で終わる語の直後に「wo」が続くか。助詞「で」のすぐ後ろに「を」は来ない（「でを」とは言わない）ので、
        /// 「で」で終わる語は日本語の「…で」ではなく、英単語（「code＋wo」が「子でを」、「node＋wo」が「のでを」）と読む
        private func endsWithDeBeforeWo(_ start: Int, _ end: Int) -> Bool {
            guard end - start >= 3, end + 1 < self.chars.count else {
                return false
            }
            return self.chars[end - 2] == "d" && self.chars[end - 1] == "e" && self.chars[end] == "w" && self.chars[end + 1] == "o"
        }

        /// 入力の先頭か空白のすぐ後ろが、助詞 1 文字で始まる読みか。助詞は前の語につくもので、文や空白のあとの語の頭には来ないので、
        /// 日本語の「の＋手」ではなく英単語（「release＋ note」の note が「の手」）と読む
        private func startsWithParticleAfterSpace(_ start: Int, _ end: Int) -> Bool {
            guard start == 0 || self.chars[start - 1] == " ", self.alignedPrefixes[start] else {
                return false
            }
            // 入力の先頭では、英単語のあとに助詞が続くときだけ（「のたりとした」の nota｜ri は日本語の語の頭）
            if start == 0, end + 1 < self.chars.count, !["no", "ni", "wo", "ga", "de", "to", "ha", "wa", "mo"].contains(String(self.chars[end...(end + 1)])) {
                return false
            }
            let position = self.kanaLengths[start]
            // 読みの頭の 1 文字だけで見る。語の並びでは「の手」が 1 つの語にまとまることがあり、1 文字の語に絞ると見逃す。
            // そのため「東京」のように助詞と同じ字で始まる語にも当たるが、英単語の候補に当たる語にしか効かない
            guard let index = self.elementRanges.firstIndex(where: { $0.range.lowerBound == position }),
                  let first = self.elements[index].ruby.first else {
                return false
            }
            // 入力の先頭では、文の頭に来る語と見分けられない助詞（トマトの「と」など）を除き、「の」だけで見る
            return (start == 0 ? "ノ" : "ノハガヲニデトモヘ").contains(first)
        }

        private func isCoveredByDictionaryWord(_ start: Int, _ end: Int) -> Bool {
            let span = self.kanaLengths[start]..<self.kanaLengths[end]
            let element = self.elementRanges.first { $0.range.lowerBound <= span.lowerBound && $0.range.upperBound >= span.upperBound }
            return element?.isDictionaryWord ?? false
        }
    }

    /// 未確定文字列のうち `range`（文字の位置）に当たる部分を打ったときのキーの並び。「来て」の文節なら「kite」
    public static func typedText(forConvertTargetRange range: Range<Int>, in input: [ComposingText.InputElement]) -> String? {
        guard let inputRange = Self.inputRange(forConvertTargetRange: range, in: input) else {
            return nil
        }
        var typed = ""
        for element in input[inputRange] {
            switch element.piece {
            case .character(let character):
                typed.append(character)
            case .key(let intention, let input, _):
                typed.append(intention ?? input)
            case .compositionSeparator:
                return nil
            }
        }
        return typed
    }

    /// 未確定文字列のうち `range`（文字の位置）に当たる部分を打った入力の範囲
    public static func inputRange(forConvertTargetRange range: Range<Int>, in input: [ComposingText.InputElement]) -> Range<Int>? {
        var lengths: [Int] = [0]
        var text = ComposingText()
        for element in input {
            text.insertAtCursorPosition([element])
            lengths.append(text.convertTarget.count)
        }
        // 打ちかけの子音（「わりb」の b）で長さが同じになる位置があるので、始まりも終わりも、その長さになった最後の位置を使う
        guard let start = lengths.lastIndex(of: range.lowerBound),
              let end = lengths.lastIndex(of: range.upperBound),
              start < end else {
            return nil
        }
        return start..<end
    }

    // MARK: - 小文字の英単語

    private static func lowercaseEnglishRanges(in chars: [Character], inputStyle: InputStyle, checker: some EnglishWordChecker) -> [Range<Int>] {
        var found: [Range<Int>] = []
        var segmentStart = 0
        while let stray = Self.sealedStray(chars, from: segmentStart, inputStyle: inputStyle) {
            var best: Range<Int>?
            let clean = Self.cleanFlags(chars, from: segmentStart, inputStyle: inputStyle)
            // 英単語は、それより前の日本語の部分がローマ字として読み切れている位置からだけ始める
            for start in stride(from: stray, through: segmentStart, by: -1)
            where chars[start].isLowercase && clean[start - segmentStart]
                && !Self.startsInsideCapitalizedEnglishWord(chars, at: start, checker: checker) {
                for end in stride(from: min(chars.count, start + Self.maxWordLength), through: start + 2, by: -1) {
                    let word = String(chars[start..<end])
                    guard word.allSatisfy(\.isLowercase),
                          !Self.isCleanRomaji(chars[start..<end], inputStyle: inputStyle),
                          // 語の終わりが重ねた子音の組の途中に当たるなら語の途中で切っている（wo＋off の woof｜f、woo｜ff）
                          !Self.joinsAsSokuon(chars, end: end), !(end + 1 < chars.count && Self.isSokuonPair(chars[end], chars[end + 1])),
                          checker.isEnglishWord(word) else {
                        continue
                    }
                    if best.map({ end - start > $0.count }) ?? true {
                        best = start..<end
                    }
                    break
                }
            }
            guard var range = best else {
                segmentStart = stray + 1
                continue
            }
            // 「deploys＋uru」より「deploy＋suru」：後ろに母音が続くなら s は日本語の側に回す
            if chars[range.upperBound - 1] == "s", range.upperBound < chars.count, "aiueo".contains(chars[range.upperBound]),
               checker.isEnglishWord(String(chars[range.lowerBound..<(range.upperBound - 1)])) {
                range = range.lowerBound..<(range.upperBound - 1)
            }
            // 「googled＋e」より「google＋de」：語の最後の d と、後ろの e で「で」になるときは d を日本語の側に回す
            if let trimmed = Self.trimmingParticleDe(range, in: chars, checker: checker) {
                range = trimmed
            }
            // 「mock＋detest」より「mock＋で＋test」：英単語のすぐ後ろ（空白なし）の語の頭の de は助詞
            if let trimmed = Self.trimmingLeadingParticleDe(range, after: found.last, in: chars, checker: checker) {
                range = trimmed
            }
            found.append(range)
            segmentStart = range.upperBound
        }
        return found
    }

    /// 英単語のすぐ後ろ（空白なし）に続く語の頭の「de」を除いた範囲。英単語どうしは空白で区切って打つので、続けて打った語の頭の
    /// 「de」は助詞「で」と読む。除いた残りが英単語のときだけ。開発の言葉（deploy・debug）はそのまま
    private static func trimmingLeadingParticleDe(
        _ range: Range<Int>,
        after previous: Range<Int>?,
        in chars: [Character],
        checker: some EnglishWordChecker
    ) -> Range<Int>? {
        guard let previous, previous.upperBound == range.lowerBound, range.count >= 6,
              chars[range.lowerBound] == "d", chars[range.lowerBound + 1] == "e",
              !DeveloperVocabulary.contains(String(chars[range]).lowercased()),
              checker.isEnglishWord(String(chars[(range.lowerBound + 2)..<range.upperBound]).lowercased()) else {
            return nil
        }
        return (range.lowerBound + 2)..<range.upperBound
    }

    /// `index` が、大文字で始まる英単語（「Actions」）の途中か。語の途中から小文字の英単語（「Actions」の末尾の s から「snow」）を
    /// 探すと、大文字で始まる語を取り違えて、その後ろの英単語（「workflow」）を探せなくなる
    private static func startsInsideCapitalizedEnglishWord(_ chars: [Character], at index: Int, checker: some EnglishWordChecker) -> Bool {
        var head = index
        while head > 0, chars[head - 1].isLowercase, chars[head - 1].isASCII {
            head -= 1
        }
        guard head > 0, chars[head - 1].isUppercase, chars[head - 1].isASCII else {
            return false
        }
        let start = head - 1
        let limit = min(chars.count, start + Self.maxWordLength)
        guard index + 1 <= limit else {
            return false
        }
        return ((index + 1)...limit).contains { end in
            chars[(start + 1)..<end].allSatisfy { $0.isLowercase && $0.isASCII }
                && checker.isEnglishWord(String(chars[start..<end]).lowercased())
        }
    }

    /// 英単語の最後の d と、すぐ後ろの e が「で」になるなら、d を除いた範囲。d を除いても英単語として認められるときだけ
    private static func trimmingParticleDe(_ range: Range<Int>, in chars: [Character], checker: some EnglishWordChecker) -> Range<Int>? {
        guard range.count > 3,
              chars[range.upperBound - 1] == "d",
              range.upperBound < chars.count, chars[range.upperBound] == "e" else {
            return nil
        }
        let trimmed = range.lowerBound..<(range.upperBound - 1)
        return checker.isEnglishWord(String(chars[trimmed]).lowercased()) ? trimmed : nil
    }

    /// ローマ字として読めずに英字が残り、もう読み直されない位置（その時点までの入力の長さ - 1）。
    /// 後ろにかなが続いたとき、または入力の末尾で母音を足しても英字が残るとき（「test」の「st」）に、読み直されないとみなす
    private static func sealedStray(_ chars: [Character], from start: Int, inputStyle: InputStyle) -> Int? {
        guard start < chars.count else {
            return nil
        }
        // 1 文字ずつ足しながら調べる（毎回最初から変換し直さない）
        var text = ComposingText()
        for end in (start + 1)...chars.count {
            text.insertAtCursorPosition(String(chars[end - 1]), inputStyle: inputStyle)
            if Self.hasSealedStray(text.convertTarget) {
                return end - 1
            }
        }
        // 入力の末尾は、母音を足しても英字が残るかで見る
        text.insertAtCursorPosition("a", inputStyle: inputStyle)
        return Self.hasSealedStray(text.convertTarget) ? chars.count - 1 : nil
    }

    /// `start` から k 文字（k = 0...）を、ローマ字として読み切れているか
    fileprivate static func cleanFlags(_ chars: [Character], from start: Int, inputStyle: InputStyle) -> [Bool] {
        var flags = [true]
        var text = ComposingText()
        for character in chars[start...] {
            text.insertAtCursorPosition(String(character), inputStyle: inputStyle)
            flags.append(Self.isCleanConverted(text.convertTarget))
        }
        return flags
    }

    // MARK: - 大文字で始まる語

    private static func capitalizedRanges(
        in chars: [Character],
        avoiding lowercaseRanges: [Range<Int>],
        inputStyle: InputStyle,
        checker: some EnglishWordChecker
    ) -> [Range<Int>] {
        var found: [Range<Int>] = []
        var index = 0
        while index < chars.count {
            if let range = Self.lowercaseInitialWord(in: chars, at: index, avoiding: lowercaseRanges, inputStyle: inputStyle, checker: checker) {
                found.append(range)
                index = range.upperBound
                continue
            }
            guard chars[index].isUppercase, chars[index].isASCII,
                  !lowercaseRanges.contains(where: { $0.contains(index) }) else {
                index += 1
                continue
            }
            let range = Self.capitalizedWord(in: chars, at: index, avoiding: lowercaseRanges, inputStyle: inputStyle, checker: checker)
            found.append(range)
            index = range.upperBound
        }
        return found
    }

    /// 語の頭の小文字 1 字のすぐ後ろに大文字で始まる英単語が続く名前（「iPhone」「eBay」）の範囲。
    /// 日本語のローマ字を打つ途中で、語の頭の 1 字だけを小文字にしてすぐ大文字を打つことはまずないので、
    /// 小文字 1 字を英字の側に含める。前に英字が続く位置（日本語の語の途中）は対象にしない
    private static func lowercaseInitialWord(
        in chars: [Character],
        at index: Int,
        avoiding lowercaseRanges: [Range<Int>],
        inputStyle: InputStyle,
        checker: some EnglishWordChecker
    ) -> Range<Int>? {
        guard chars[index].isLowercase, chars[index].isASCII,
              index == 0 || !chars[index - 1].isLetter || Self.followsRomajiEndingInVowel(chars, before: index, inputStyle: inputStyle),
              index + 1 < chars.count, chars[index + 1].isUppercase, chars[index + 1].isASCII,
              !lowercaseRanges.contains(where: { $0.contains(index) }) else {
            return nil
        }
        let word = Self.capitalizedWord(in: chars, at: index + 1, avoiding: lowercaseRanges, inputStyle: inputStyle, checker: checker)
        // 大文字だけの略語（「iOS」の OS）は 2 字でもよい
        let isAcronym = chars[(index + 1)..<word.upperBound].allSatisfy { $0.isUppercase }
        guard word.count >= (isAcronym ? 2 : 3), checker.isEnglishWord(String(chars[(index + 1)..<word.upperBound]).lowercased()) else {
            return nil
        }
        return index..<word.upperBound
    }

    /// `index` の前の小文字が、母音で終わるローマ字として読み切れているか（「macOS＋no＋iTerm」の no）。
    /// n で終わる読み（「kyouni＋Phone」の n）は、語の途中か判断がつかないので除く
    private static func followsRomajiEndingInVowel(_ chars: [Character], before index: Int, inputStyle: InputStyle) -> Bool {
        var head = index
        while head > 0, chars[head - 1].isLowercase, chars[head - 1].isASCII {
            head -= 1
        }
        return head < index && "aiueo".contains(chars[index - 1]) && Self.isCleanRomaji(chars[head..<index], inputStyle: inputStyle)
    }

    /// 大文字が 2 つ以上続く略語（「AWS」）のあとに、ローマ字として読み切れる小文字（「no」）と、大文字または小文字の英単語
    /// （「CI＋de＋workflow」）が続くときの、略語の範囲。
    /// 小文字は日本語の助詞など。略語の中の短い部分を英単語と認めて切らず、略語の終わりまでを取る
    private static func acronymBeforeParticle(
        in chars: [Character],
        at start: Int,
        limit: Int,
        lowercaseRanges: [Range<Int>],
        inputStyle: InputStyle
    ) -> Range<Int>? {
        var acronymEnd = start + 1
        while acronymEnd < limit, chars[acronymEnd].isUppercase {
            acronymEnd += 1
        }
        var particleEnd = acronymEnd
        while particleEnd < limit, chars[particleEnd].isLowercase {
            particleEnd += 1
        }
        let followedByWord = particleEnd < limit
            ? chars[particleEnd].isUppercase
            : lowercaseRanges.contains { $0.lowerBound == particleEnd }
        guard acronymEnd - start >= 2, acronymEnd < particleEnd, particleEnd <= limit, followedByWord,
              Self.isCleanRomaji(chars[acronymEnd..<particleEnd], inputStyle: inputStyle) else {
            return nil
        }
        return start..<acronymEnd
    }

    /// 略語に小文字が 3 字以上続いて 1 つの英単語になるか（「VSCode」）。なるなら、略語と助詞に分けない
    private static func extendsToEnglishWord(in chars: [Character], acronym: Range<Int>, limit: Int, checker: some EnglishWordChecker) -> Bool {
        var particleEnd = acronym.upperBound
        while particleEnd < limit, chars[particleEnd].isLowercase {
            particleEnd += 1
        }
        guard acronym.upperBound + 3 <= particleEnd else {
            return false
        }
        return ((acronym.upperBound + 3)...particleEnd).contains { end in
            checker.isEnglishWord(String(chars[acronym.lowerBound..<end]).lowercased())
        }
    }

    private static func capitalizedWord(
        in chars: [Character],
        at start: Int,
        avoiding lowercaseRanges: [Range<Int>],
        inputStyle: InputStyle,
        checker: some EnglishWordChecker
    ) -> Range<Int> {
        // 次の英単語・空白・英字以外の手前まで
        let limit = (start..<chars.count).first { position in
            position > start && (!chars[position].isLetter || !chars[position].isASCII || lowercaseRanges.contains { $0.lowerBound == position })
        } ?? chars.count
        if let acronym = Self.acronymBeforeParticle(in: chars, at: start, limit: limit, lowercaseRanges: lowercaseRanges, inputStyle: inputStyle),
           !Self.extendsToEnglishWord(in: chars, acronym: acronym, limit: limit, checker: checker) {
            return acronym
        }
        // 語の中の短い部分が先に小文字の英単語（「Swift」の「ft」）と見つかって切られていても、
        // 大文字から始まる 1 つの英単語として認められるなら、その全体を取る
        let wordLimit = (start..<chars.count).first { position in
            position > start && (!chars[position].isLetter || !chars[position].isASCII)
        } ?? chars.count
        if wordLimit > limit {
            for end in stride(from: min(wordLimit, start + Self.maxWordLength), to: limit, by: -1)
            where checker.isEnglishWord(String(chars[start..<end]).lowercased()) {
                let range = start..<end
                return Self.trimmingParticleDe(range, in: chars, checker: checker) ?? range
            }
        }
        // 英単語として認められる最も長い部分（「Stacked」）
        for end in stride(from: min(limit, start + Self.maxWordLength), through: start + 2, by: -1)
        where checker.isEnglishWord(String(chars[start..<end]).lowercased()) {
            let range = start..<end
            return Self.trimmingParticleDe(range, in: chars, checker: checker) ?? range
        }
        // 大文字が続く間（「PR」）と、そのあとの小文字のうち、後ろがローマ字としてきれいに読めるところまで（「GitHub」）
        var upper = start + 1
        while upper < limit, chars[upper].isUppercase {
            upper += 1
        }
        var lowerEnd = upper
        while lowerEnd < limit, chars[lowerEnd].isLowercase {
            lowerEnd += 1
        }
        if lowerEnd < limit, chars[lowerEnd].isUppercase {
            // 次も大文字なら、ひと続きの名前の途中（「Git」→「Hub」）
            return start..<lowerEnd
        }
        for end in upper...lowerEnd {
            let taken = chars[upper..<end]
            let rest = chars[end..<min(end + 4, limit)]
            if taken.isEmpty || !Self.isCleanRomaji(taken, inputStyle: inputStyle), Self.hasNoSealedStray(rest, inputStyle: inputStyle) {
                return start..<end
            }
        }
        return start..<lowerEnd
    }

    // MARK: - 共通

    private static func merged(_ ranges: [Range<Int>]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = result.last, last.upperBound >= range.lowerBound {
                result[result.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                result.append(range)
            }
        }
        return result
    }

    private static func convert(_ chars: ArraySlice<Character>, inputStyle: InputStyle) -> String {
        var text = ComposingText()
        text.insertAtCursorPosition(String(chars), inputStyle: inputStyle)
        return text.convertTarget
    }

    /// ローマ字として読み切れているか（小文字の英字が残らない。末尾の n は許す）
    fileprivate static func isCleanRomaji(_ chars: ArraySlice<Character>, inputStyle: InputStyle) -> Bool {
        Self.isCleanConverted(Self.convert(chars, inputStyle: inputStyle))
    }

    private static func isCleanConverted(_ converted: String) -> Bool {
        var converted = converted
        if converted.hasSuffix("n") {
            converted.removeLast()
        }
        return !converted.unicodeScalars.contains(where: Self.isLowercaseASCII)
    }

    private static func hasNoSealedStray(_ chars: ArraySlice<Character>, inputStyle: InputStyle) -> Bool {
        !Self.hasSealedStray(Self.convert(chars, inputStyle: inputStyle))
    }

    /// 小文字の英字のすぐ後ろに、英字以外が続いているか
    private static func hasSealedStray(_ converted: String) -> Bool {
        let scalars = Array(converted.unicodeScalars)
        return scalars.indices.dropLast().contains { index in
            Self.isLowercaseASCII(scalars[index]) && !Self.isLowercaseASCII(scalars[index + 1])
        }
    }

    private static func isLowercaseASCII(_ scalar: Unicode.Scalar) -> Bool {
        (0x61...0x7A).contains(scalar.value)
    }
}
