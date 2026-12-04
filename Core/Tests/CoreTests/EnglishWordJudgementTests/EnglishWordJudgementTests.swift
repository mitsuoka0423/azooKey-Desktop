@testable import Core
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@Suite("英単語の自動判定")
struct EnglishWordJudgementTests {
    @Test("判定の結果は、重なる範囲・つながる範囲をまとめ、前から順に並び、理由を合わせる")
    func judgementMerges() {
        let judgement = Judgement(merging: [
            (range: 8..<10, reason: .rules),
            (range: 0..<3, reason: .prefixedWord),
            (range: 2..<5, reason: .rules),
            (range: 5..<6, reason: .learned),
            (range: 7..<7, reason: .model)
        ])
        #expect(judgement.spans == [
            EnglishSpan(range: 0..<6, reasons: [.prefixedWord, .rules, .learned]),
            EnglishSpan(range: 8..<10, reasons: [.rules])
        ])
        #expect(judgement.isEnglish(at: 5))
        #expect(!judgement.isEnglish(at: 6))
    }

    @Test("記号で始まる語・覚えた判定の直し・規則の順に決め、それぞれの理由が残る")
    func reasons() {
        var learned = MixedInputOverrides()
        learned.learn(JudgementCorrection(word: "KITE", language: .english))
        let keys = TypedKeys("/review kitewodeploysuru")
        let judgement = EnglishWordJudgement.judge(keys, inputStyle: .roman2kana, learned: learned, dictionary: WordListChecker())
        #expect(judgement.spans.map { keys[$0.range] } == ["/review", "kite", "deploy"])
        #expect(judgement.spans.map(\.reasons) == [[.prefixedWord], [.learned], [.rules]])
    }

    @Test("判定の結果から、キーごとの入力方式を決める。英字のまま残すキーと空白は英字のまま")
    func inputStyles() {
        let keys = TypedKeys("deploy suru")
        let judgement = EnglishWordJudgement.judge(keys, inputStyle: .roman2kana, dictionary: WordListChecker())
        #expect(judgement.inputStyles(for: keys, japanese: .roman2kana)
                    == Array(repeating: .direct, count: 7) + Array(repeating: .roman2kana, count: 4))
    }

    @Test("モデルで判定するときは、日本語としての読み（エンジンでの変換）を求めない")
    func modelDoesNotAskForReading() {
        var asked = false
        let tagger = MixedInputTagger(model: .init())
        _ = EnglishWordJudgement.judge(TypedKeys("kyouhaiitenki"), inputStyle: .roman2kana, strategy: .model(tagger), dictionary: WordListChecker()) {
            asked = true
            return nil
        }
        #expect(!asked)
    }

    @Test("モデルで判定しても、「日本語」と覚えた語は英語にしない")
    func modelRespectsLearnedJapanese() {
        let rows = [("meetingnisankasuru", "meetingに参加する"), ("asitanomeetingwotuika", "明日のmeetingを追加"), ("kyouhaiitenki", "今日はいい天気")]
        let examples = rows.compactMap { row in
            MixedInputLabels.labels(typed: Array(row.0), expected: row.1).map { MixedInputTagger.Example(typed: Array(row.0), labels: $0) }
        }
        let checker = WordListChecker.adding(["meeting"])
        let tagger = MixedInputTagger(model: MixedInputTagger.train(examples, inputStyle: .roman2kana, checker: checker, epochs: 10))
        let keys = TypedKeys("raisyuunomeetingwo")
        #expect(EnglishWordJudgement.judge(keys, inputStyle: .roman2kana, strategy: .model(tagger), dictionary: checker).spans.map { keys[$0.range] } == ["meeting"])
        var learned = MixedInputOverrides()
        learned.learn(JudgementCorrection(word: "meeting", language: .japanese))
        #expect(EnglishWordJudgement.judge(keys, inputStyle: .roman2kana, strategy: .model(tagger), learned: learned, dictionary: checker).spans.isEmpty)
    }
}
