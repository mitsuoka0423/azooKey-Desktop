import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

/// テスト用の英単語の一覧（スペルチェッカーの代わり）
struct WordListChecker: EnglishWordChecker {
    static let words: Set<String> = [
        "stacked", "stack", "deploy", "deploys", "merge", "merges", "rebase", "rebases", "pull", "request", "quest",
        "branch", "commit", "commits", "review", "test", "build", "error", "swift", "server", "access",
        "kite", "sake", "tomato", "main", "name", "it", "sit", "ten", "kid", "send", "sink", "pr"
    ]

    var extra: Set<String> = []

    static func adding(_ words: Set<String>) -> WordListChecker {
        WordListChecker(extra: words)
    }

    func isEnglishWord(_ word: String) -> Bool {
        Self.words.contains(word) || self.extra.contains(word)
    }
}

@Suite("MixedInputDetector")
struct MixedInputDetectorTests {
    private static func english(_ typed: String) -> [String] {
        let chars = Array(typed)
        return EnglishWordJudgement.judge(TypedKeys(chars), inputStyle: .roman2kana, dictionary: WordListChecker())
            .englishRanges.map { String(chars[$0]) }
    }

    @Test("ローマ字として読めない英単語を見つける")
    func lowercaseWords() {
        #expect(Self.english("konoyuuryokuwodeploysuru") == ["deploy"])
        #expect(Self.english("asitahamainnimergesitekararebasesuru") == ["merge"])
        #expect(Self.english("testwokaitekudasai") == ["test"])
        #expect(Self.english("buildgasippaisita") == ["build"])
        #expect(Self.english("errorgadeta") == ["error"])
        #expect(Self.english("serverni") == ["server"])
    }

    @Test("日本語だけの文は英語にしない（ローマ字として読める英単語を含んでも）")
    func japaneseOnly() {
        for typed in ["watasihagakuseidesu", "kyouhaiitenkidesune", "sinkansendetoukyouniiku", "kokonikitekudasai", "sakewonomu", "tomatowokau"] {
            #expect(Self.english(typed).isEmpty, "\(typed)")
        }
    }

    @Test("語の頭の / $ @ から次の空白の手前までは、英字のまま渡す")
    func passthroughWords() {
        #expect(Self.english("/review") == ["/review"])
        #expect(Self.english("$skill") == ["$skill"])
        #expect(Self.english("@src/app.ts womite") == ["@src/app.ts"])
        #expect(Self.english("kore /review site") == ["/review"])
        // 記号の語の中に英単語があっても、範囲は記号の語 1 つのまま
        #expect(Self.english("/deploy") == ["/deploy"])
    }

    @Test("語の途中の / $ @ は英字のまま渡さない")
    func passthroughOnlyAtWordStart() {
        #expect(MixedInputDetector.passthroughRanges(in: Array("mail@example")).isEmpty)
        #expect(MixedInputDetector.passthroughRanges(in: Array("ab/cd")).isEmpty)
        // 末尾だけを調べるとき、頭が語の途中なら記号の語とみなさない
        #expect(MixedInputDetector.passthroughRanges(in: Array("/abc"), startsAtWordBoundary: false).isEmpty)
        #expect(MixedInputDetector.passthroughRanges(in: Array("a /b c")) == [2..<4])
    }

    @Test("「英語」と覚えた語は、ローマ字として読めても英字のまま渡す")
    func learnedEnglish() {
        var overrides = MixedInputOverrides()
        overrides.learn("kite", as: .english)
        func english(_ typed: String) -> [String] {
            let chars = Array(typed)
            return EnglishWordJudgement.judge(TypedKeys(chars), inputStyle: .roman2kana, learned: overrides, dictionary: WordListChecker())
                .englishRanges.map { String(chars[$0]) }
        }
        #expect(english("kokonikitekudasai") == ["kite"])
        #expect(english("kite") == ["kite"])
        // 覚えた語と綴りが違えば効かない
        #expect(english("kitte").isEmpty)
        // 後ろの文字と音節を組む切り方（kite｜i の e は前の語の終わりでも、kitei 全体は「きてい」）は、ここでは母音で終わるので切れる
        #expect(english("kiteru") == ["kite"])
        // 覚えていない語は今までどおり
        #expect(english("sakewonomu").isEmpty)
    }

    @Test("「日本語」と覚えた語は、英単語と認められても英語にしない")
    func learnedJapanese() {
        var overrides = MixedInputOverrides()
        overrides.learn("test", as: .japanese)
        let chars = Array("testwokaitekudasai")
        #expect(EnglishWordJudgement.judge(TypedKeys(chars), inputStyle: .roman2kana, learned: overrides, dictionary: WordListChecker()).spans.isEmpty)
    }

    @Test("選び直した候補から、覚える見分けを決める")
    func correction() {
        func typed(_ text: String, direct: Set<Int> = []) -> [(character: Character?, isDirect: Bool)] {
            text.enumerated().map { (Character?($0.element), direct.contains($0.offset)) }
        }
        // 「来てを」に対して「kiteを」を選んだ
        let english = MixedInputDetector.correction(selectedSurface: "kiteを", typed: typed("kitewo"))
        #expect(english?.word == "kite")
        #expect(english?.language == .english)
        // もともと英字のまま渡していた語で英字を選んでも、覚えることはない
        #expect(MixedInputDetector.correction(selectedSurface: "testを", typed: typed("testwo", direct: [0, 1, 2, 3])) == nil)
        // 英字のまま渡していた語で、かなの候補を選んだ
        let japanese = MixedInputDetector.correction(selectedSurface: "規律", typed: typed("kiritu", direct: [0, 1, 2, 3]))
        #expect(japanese?.word == "kiri")
        #expect(japanese?.language == .japanese)
        // 日本語として読んでいた文節で、ほかの漢字を選んだだけなら覚えない
        #expect(MixedInputDetector.correction(selectedSurface: "端を", typed: typed("hasiwo")) == nil)
    }

    @Test("大文字で始まる語は英語にする")
    func capitalizedWords() {
        #expect(Self.english("PRwoStacked PRnisite") == ["PR", "Stacked", "PR"])
        #expect(Self.english("PRwostacked PRnisite") == ["PR", "stacked", "PR"])
        #expect(Self.english("korehaGitHubnopullrequestdesu") == ["GitHub", "pullrequest"])
    }

    @Test("日本語として読んだ語が辞書の語なら日本語、学習から来たかなだけの語なら英語")
    func learnedKanaWord() {
        let chars = Array("commitsite")
        func english(_ metadata: DicdataElementMetadata) -> [String] {
            let element = DicdataElement(word: "コッミツィテ", ruby: "コッミツィテ", cid: CIDData.一般名詞.cid, mid: 100, value: -10, metadata: metadata)
            return EnglishWordJudgement.judge(
                TypedKeys(chars),
                inputStyle: .roman2kana,
                dictionary: WordListChecker(),
                japaneseReading: { .init(elements: [element]) }
            ).englishRanges.map { String(chars[$0]) }
        }
        #expect(english(.isLearned) == ["commit"])
        #expect(english(.empty).isEmpty)
    }

    @Test("学習した片仮名語の途中からは英単語を始めない（コマンド＋は の doha、ディレクトリ の tori）")
    func learnedKatakanaWordIsNotCut() {
        func english(_ typed: String, _ words: [(String, String)]) -> [String] {
            let chars = Array(typed)
            let elements = words.map { DicdataElement(word: $0.0, ruby: $0.1, cid: CIDData.一般名詞.cid, mid: 283, value: -10, metadata: .isLearned) }
            return EnglishWordJudgement.judge(
                TypedKeys(chars),
                inputStyle: .roman2kana,
                dictionary: WordListChecker.adding(["doha", "tori", "man"]),
                japaneseReading: { .init(elements: elements) }
            ).englishRanges.map { String(chars[$0]) }
        }
        #expect(english("komanndoha", [("コマンド", "コマンド"), ("は", "ハ")]).isEmpty)
        #expect(english("dhirekutori", [("ディレクトリ", "ディレクトリ")]).isEmpty)
        #expect(english("koman", [("コマ", "コマ"), ("n", "n")]).isEmpty)
    }

    @Test("ローマ字としても読める英単語は日本語のまま（候補から選ぶ）")
    func ambiguousStaysJapanese() {
        #expect(Self.english("branchwokittekaracommitsuru") == ["branch"])
        #expect(Self.english("kitewoageru").isEmpty)
    }
}

@MainActor
@Suite("MixedInput（実際の変換）")
struct MixedInputConversionTests {
    private static func manager() -> SegmentsManager {
        let manager = SegmentsManager(
            kanaKanjiConverter: KanaKanjiConverter.withDefaultDictionary(),
            applicationDirectoryURL: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
            containerURL: nil,
            context: .init(useZenzai: false, forceLiveConversionPanel: true)
        )
        manager.englishWordChecker = WordListChecker()
        return manager
    }

    private static func type(_ manager: SegmentsManager, _ text: String) {
        for character in text {
            manager.insertAtCursorPosition(String(character), inputStyle: .roman2kana)
        }
    }

    @Test("/ $ @ で始まる語は英字のまま入り、記号も含めて 1 つの文節になる")
    func passthroughWords() {
        let manager = Self.manager()
        Self.type(manager, "@src/app.ts womite")
        #expect(manager.getCurrentMarkedText(inputState: .composing).map(\.content).joined() == "@src/app.ts を見て")
        #expect(manager.getLiveConversionClauses().first?.surface == "@src/app.ts")

        let slash = Self.manager()
        Self.type(slash, "/review")
        #expect(slash.getCurrentMarkedText(inputState: .composing).map(\.content).joined() == "/review")
        #expect(slash.getLiveConversionClauses().map(\.surface) == ["/review"])
    }

    @Test("英単語の自動判定がオフ（英単語の辞書引きがない）ときは、記号で始まる語も今までどおり日本語として読む")
    func passthroughNeedsChecker() {
        let manager = Self.manager()
        manager.englishWordChecker = nil
        Self.type(manager, "/review")
        #expect(manager.getCurrentMarkedText(inputState: .composing).map(\.content).joined() != "/review")
    }

    @Test("変換パネルで打ったとおりの英字を選んで確定すると、次から同じ語は英字のまま入る")
    func learnFromPanelSelection() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = Self.manager()
        manager.mixedInputOverridesDirectory = directory
        Self.type(manager, "sakewo")
        #expect(manager.getLiveConversionClauses().first?.surface == "酒を")
        _ = manager.handleLiveConversionPanelKey(.tab)
        for _ in 0..<10 where manager.getLiveConversionClauses().first?.surface != "sakeを" {
            _ = manager.handleLiveConversionPanelKey(.down)
        }
        #expect(manager.getLiveConversionClauses().first?.surface == "sakeを")
        _ = manager.commitMarkedText(inputState: .composing)
        #expect(MixedInputOverrides.load(directory: directory).language(of: "sake") == .english)

        // 別の入力欄（別の SegmentsManager）でも、読み直せば効く
        let other = Self.manager()
        other.mixedInputOverridesDirectory = directory
        Self.type(other, "sakewo")
        #expect(other.getCurrentMarkedText(inputState: .composing).map(\.content).joined() == "sakeを")

        // 消すと元に戻る
        try? MixedInputOverrides.reset(directory: directory)
        let reset = Self.manager()
        reset.mixedInputOverridesDirectory = directory
        Self.type(reset, "sakewo")
        #expect(reset.getCurrentMarkedText(inputState: .composing).map(\.content).joined() == "酒を")
    }

    @Test("英語と判定された部分も、区切りを直せば、打ったキーをローマ字として読み直した候補を選べる")
    func rereadEnglishClauseAsRomaji() {
        let manager = Self.manager()
        // 大文字で始めて、kiri を英語と判定させる
        manager.englishWordChecker = WordListChecker.adding(["kiri"])
        Self.type(manager, "waribiKiritu")
        #expect(manager.getLiveConversionClauses().map(\.reading) == ["わりび", "Kiriつ"])
        let texts = { manager.getLiveConversionPanelModel().candidateList.map { list in list.items.map(\.text) } ?? [] }

        // 英字を含む文節でも、読み直した「きりつ」の候補が出る
        #expect(manager.handleLiveConversionPanelKey(.right) == .handled)
        _ = manager.handleLiveConversionPanelKey(.tab)
        #expect(texts().contains("規律"))

        // 区切りを「わりびKi｜riつ」に直すと、それぞれの文節に「割引」「率」が出る
        #expect(manager.handleLiveConversionPanelKey(.left) == .handled)
        #expect(manager.handleLiveConversionPanelKey(.extend) == .handled)
        #expect(manager.handleLiveConversionPanelKey(.extend) == .handled)
        #expect(manager.getLiveConversionClauses().map(\.reading) == ["わりびKi", "riつ"])
        _ = manager.handleLiveConversionPanelKey(.tab)
        let first = texts()
        #expect(first.contains("割引"))
        #expect(first.contains("わりびき"))
        for _ in first.indices where manager.getLiveConversionClauses().first?.surface != "割引" {
            _ = manager.handleLiveConversionPanelKey(.down)
        }
        #expect(manager.handleLiveConversionPanelKey(.right) == .handled)
        _ = manager.handleLiveConversionPanelKey(.tab)
        let second = texts()
        #expect(second.contains("率"))
        for _ in second.indices where manager.getLiveConversionClauses().last?.surface != "率" {
            _ = manager.handleLiveConversionPanelKey(.down)
        }
        #expect(manager.getLiveConversionClauses().map(\.surface).joined() == "割引率")
    }

    @Test("例文：PRをStacked PRにして（英単語の間は Shift+Space）")
    func example() {
        let manager = Self.manager()
        Self.type(manager, "PRwoStacked")
        #expect(manager.handleLiveConversionPanelKey(.literalSpace) == .handled)
        Self.type(manager, "PRnisite")
        let clauses = manager.getLiveConversionClauses()
        #expect(clauses.map(\.surface).joined() == "PRをStacked PRにして")
        #expect(clauses.map(\.surface).contains("Stacked "))
    }

    @Test("小文字で打った英単語も、打っている途中から英字のまま")
    func lowercaseWhileTyping() {
        let manager = Self.manager()
        Self.type(manager, "kononyuuryokuwodeploysuru")
        #expect(manager.getLiveConversionClauses().map(\.surface).joined() == "この入力をdeployする")
    }

    @Test("英単語の辞書引きを外すと（英単語の自動判定がオフ）、英単語もローマ字として読む")
    func detectionOff() {
        let manager = Self.manager()
        manager.englishWordChecker = nil
        Self.type(manager, "kononyuuryokuwodeploysuru")
        let reading = manager.getLiveConversionClauses().map(\.reading).joined()
        #expect(!reading.contains("deploy"))
        #expect(reading.hasPrefix("このにゅうりょくをで"))
    }

    @Test("日本語だけの文は今までどおり")
    func japaneseOnly() {
        let manager = Self.manager()
        Self.type(manager, "watasihagakuseidesu")
        #expect(manager.getLiveConversionClauses().map(\.surface).joined() == "私は学生です")
    }

    @Test("日本語として読める語は日本語のまま、候補に打ったとおりの英字が並ぶ")
    func ambiguousCandidate() {
        let manager = Self.manager()
        Self.type(manager, "sakewo")
        let model = manager.getLiveConversionPanelModel()
        let texts = model.candidateList?.items.map(\.text) ?? []
        #expect(model.columns.first?.surface == "酒を")
        #expect(texts.contains("sakeを"))
    }

    @Test("末尾の子音がローマ字として読めなければ、後ろにかなが続く前から英字のまま")
    func trailingConsonants() {
        let manager = Self.manager()
        Self.type(manager, "test")
        #expect(manager.convertTarget == "test")
        Self.type(manager, "o")
        #expect(manager.convertTarget == "testお")
    }

    @Test("消して英単語でなくなったら、日本語の読みに戻る")
    func deleteBackToJapanese() {
        let manager = Self.manager()
        Self.type(manager, "deploy")
        #expect(manager.convertTarget == "deploy")
        manager.deleteBackwardFromCursorPosition()
        #expect(manager.convertTarget == "でpぉ")
    }

    @Test("ローマ字としても読める英単語でも、日本語として読むと辞書の語に収まらなければ英字のまま")
    func dictionaryFragmented() {
        for (typed, expected) in [
            ("commitsite", "commitして"),
            ("reviewwoonegaisimasu", "reviewをお願いします"),
            ("rebasesuru", "rebaseする")
        ] {
            let manager = Self.manager()
            Self.type(manager, typed)
            #expect(manager.getLiveConversionClauses().map(\.surface).joined() == expected, "\(typed)")
        }
    }

    @Test("⇧→ で、右隣の英単語の文節の先頭を取り込める。打ちかけのローマ字は取り込まない")
    func extendIntoEnglishClause() {
        let manager = Self.manager()
        Self.type(manager, "asitahabranchwokiru")
        #expect(manager.getLiveConversionClauses().first?.reading == "あしたは")
        // ← で最初の文節まで動かす
        for _ in manager.getLiveConversionClauses() {
            _ = manager.handleLiveConversionPanelKey(.left)
        }
        #expect(manager.handleLiveConversionPanelKey(.extend) == .handled)
        #expect(manager.getLiveConversionClauses().map(\.reading).prefix(2) == ["あしたはb", "ranchをきる"])

        let typing = Self.manager()
        Self.type(typing, "kyouhat")
        #expect(typing.getLiveConversionClauses().last == .init(reading: "t", surface: "t", isUnconverted: true))
        _ = typing.handleLiveConversionPanelKey(.left)
        _ = typing.handleLiveConversionPanelKey(.extend)
        #expect(typing.getLiveConversionClauses().map(\.reading) == ["きょうは", "t"])
    }

    @Test("日本語として読んで辞書の語に収まるなら日本語のまま（来て・酒・トマト・天気）")
    func dictionaryCovered() {
        for (typed, expected) in [
            ("kokonikitekudasai", "ここに来てください"),
            ("sakewonomu", "酒を飲む"),
            ("tomatowokau", "トマトを買う"),
            ("kyouhaiitenkidesune", "今日はいい天気ですね"),
            ("sinkansendeiku", "新幹線で行く")
        ] {
            let manager = Self.manager()
            Self.type(manager, typed)
            #expect(manager.getLiveConversionClauses().map(\.surface).joined() == expected, "\(typed)")
        }
    }
}

#if canImport(AppKit)
import AppKit

/// macOS のスペルチェッカー（アプリと同じ判定）
private struct SpellCheckerWordChecker: EnglishWordChecker {
    func isEnglishWord(_ word: String) -> Bool {
        NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
            .location == NSNotFound
    }
}

@MainActor
@Suite("MixedInput（スペルチェッカー）")
struct MixedInputSpellCheckerTests {
    @Test("スペルチェッカーは site や nod も英単語と認めるが、日本語として打った部分は日本語のまま")
    func englishThenJapanese() {
        for (typed, expected) in [
            ("commitsite", "commitして"),
            ("asitanokaigidehabranchwokittekaracommitsitereviewwoonegaisimasu", "明日の会議ではbranchを切ってからcommitしてreviewをお願いします"),
            ("watasihagakuseidesu", "私は学生です"),
            // 打ちかけの子音（doh、nod）、dhi の途中、辞書の語の途中（ディレクトリ＋で の ride）、し＋て の site を英語にしない
            ("komanndohaninninodhirekutoridejikkoudekiruyounisite", "コマンドは任意のディレクトリで実行できるようにして"),
            ("kodomonotamenisiteageru", "子供のためにしてあげる"),
            ("nanisiteruno", "何してるの"),
            ("sonofilewoeditsite", "そのfileをeditして"),
            ("rebasesuru", "rebaseする"),
            // 促音の重ねた子音の間では英単語を終えない（not＋ち にしない）
            ("notti", "のっち"),
            // 辞書の複合語（mid 501 でも漢字を含む）の中から、スペルチェッカーが認める語（kiri）を英語として抜き出さない
            ("waribikiritu", "割引率")
        ] {
            let manager = SegmentsManager(
                kanaKanjiConverter: KanaKanjiConverter.withDefaultDictionary(),
                applicationDirectoryURL: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
                containerURL: nil,
                context: .init(useZenzai: false, forceLiveConversionPanel: true)
            )
            manager.englishWordChecker = SpellCheckerWordChecker()
            for character in typed {
                manager.insertAtCursorPosition(String(character), inputStyle: .roman2kana)
            }
            #expect(manager.getLiveConversionClauses().map(\.surface).joined() == expected, "\(typed)")
        }
    }
}
#endif
