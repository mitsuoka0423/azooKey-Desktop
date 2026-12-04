@testable import Core
import Foundation
import Testing

@Suite("MixedInputTagger")
struct MixedInputTaggerTests {
    @Test("正解の文の英字の並びを、打ったキーの中に前から見つけて印を付ける")
    func labels() throws {
        let typed = Array("asitanomeetingwotuika")
        let labels = try #require(MixedInputLabels.labels(typed: typed, expected: "明日のmeetingを追加"))
        #expect(String(zip(typed, labels).filter(\.1).map(\.0)) == "meeting")
        let spaced = Array("GitHubnopull requestwomiru")
        let spacedLabels = try #require(MixedInputLabels.labels(typed: spaced, expected: "GitHubのpull requestを見る"))
        #expect(String(zip(spaced, spacedLabels).filter(\.1).map(\.0)) == "GitHubpullrequest")
        #expect(MixedInputLabels.labels(typed: Array("kokonikite"), expected: "ここに来て") == Array(repeating: false, count: 10))
        // 正解の英字が打つキーにないときは使わない
        #expect(MixedInputLabels.labels(typed: Array("abc"), expected: "xyz") == nil)
    }

    @Test("英単語＋助詞＋英単語に分かれる英語の印の並びは、助詞を日本語に戻す")
    func splitParticles() {
        let checker = WordListChecker.adding(["release", "tag", "lint", "issue", "close", "note"])
        func split(_ text: String) -> String {
            let typed = Array(text)
            let labels = MixedInputTagger.splitParticles(Array(repeating: true, count: typed.count), typed: typed, checker: checker)
            return String(zip(typed, labels).map { $0.1 ? $0.0 : "_" })
        }
        #expect(split("releasenotag") == "release__tag")
        #expect(split("CIdelint") == "CI__lint")
        #expect(split("issuegaclosenotag") == "issue__close__tag")
        // それ自体が英単語なら分けない（note は no＋te ではない）
        #expect(split("note") == "note")
        // 分けた右側が英単語でなければ分けない
        #expect(split("releasenoxyz") == "releasenoxyz")
    }

    @Test("少しの例から学習して、学習した形を見分けられる")
    func trainSmall() {
        let rows = [
            ("asitanomeetingwotuika", "明日のmeetingを追加"),
            ("meetingnisankasuru", "meetingに参加する"),
            ("kyounomeetingha", "今日のmeetingは"),
            ("asitahaamegafuru", "明日は雨が降る"),
            ("kyouhaiitenki", "今日はいい天気"),
            ("kokonikitekudasai", "ここに来てください")
        ]
        let examples = rows.compactMap { row in
            MixedInputLabels.labels(typed: Array(row.0), expected: row.1).map { MixedInputTagger.Example(typed: Array(row.0), labels: $0) }
        }
        let model = MixedInputTagger.train(examples, inputStyle: .roman2kana, checker: WordListChecker.adding(["meeting"]), epochs: 10)
        let tagger = MixedInputTagger(model: model)
        let typed = Array("raisyuunomeetingwo")
        let ranges = tagger.englishRanges(in: typed, inputStyle: .roman2kana, checker: WordListChecker.adding(["meeting"]))
        #expect(ranges.map { String(typed[$0]) } == ["meeting"])
        let japanese = Array("asitahaiitenki")
        #expect(tagger.englishRanges(in: japanese, inputStyle: .roman2kana, checker: WordListChecker()).isEmpty)
    }

    @Test("同梱した重みを読み込める")
    func bundled() throws {
        let tagger = try #require(MixedInputTagger.bundled())
        let typed = Array("kyounomeetingwotuika")
        let ranges = tagger.englishRanges(in: typed, inputStyle: .roman2kana, checker: WordListChecker.adding(["meeting"]))
        #expect(ranges.map { String(typed[$0]) } == ["meeting"])
    }

    @Test("重みは JSON で読み書きできる")
    func codable() throws {
        let model = MixedInputTagger.Model(weights: ["bias": [0.5, -0.5]], transitions: [[1, 0], [0, 1]], start: [0.1, 0])
        let decoded = try JSONDecoder().decode(MixedInputTagger.Model.self, from: try JSONEncoder().encode(model))
        #expect(decoded == model)
    }
}
