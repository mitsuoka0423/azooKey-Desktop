@testable import Core
import Testing

@Suite("KanaNaturalness")
struct KanaNaturalnessTests {
    @Test("日本語として打った文の並びは自然")
    func natural() {
        for kana in ["ふぁいる", "てぃっしゅ", "でぃれくとり", "とぅるー", "しぇあ", "うぉーたー", "きょう", "ちゅうい", "がっこう", "コンフィグ", "ヴァイオリン", "っ"] {
            #expect(!KanaNaturalness.isUnnatural(kana), "\(kana)")
        }
    }

    @Test("英単語をローマ字として読んだときに出る並びは不自然")
    func unnatural() {
        for kana in ["ぶぐぉ", "たぐぉ", "こんふぃぐぉ", "あっせっっする", "さっあ", "かゃ", "ぉ", "ゃ", "っん"] {
            #expect(KanaNaturalness.isUnnatural(kana), "\(kana)")
        }
    }
}
