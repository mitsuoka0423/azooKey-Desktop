import Core
import Testing

@Suite("EnglishVocabulary")
struct EnglishVocabularyTests {
    @Test("開発の言葉と製品名は、大文字・小文字と複数形を問わず英単語とみなす")
    func developerVocabulary() {
        #expect(DeveloperVocabulary.contains("config"))
        #expect(DeveloperVocabulary.contains("Dependabot"))
        #expect(DeveloperVocabulary.contains("configs"))
        #expect(DeveloperVocabulary.contains("repos"))
        #expect(!DeveloperVocabulary.contains("kins"))
    }

    @Test("ローマ字としても読める語は入れない（日本語の文の一部を英語と誤るため）")
    func excludesRomajiReadableWords() {
        for word in ["jira", "api", "ui", "ide", "uri", "sudo"] {
            #expect(!DeveloperVocabulary.contains(word), "\(word)")
        }
    }

    @Test("一般の判定に開発の言葉を足す")
    func layered() {
        let checker = LayeredEnglishWordChecker(common: WordListChecker())
        #expect(checker.isEnglishWord("deploy"))
        #expect(checker.isEnglishWord("rebase"))
        #expect(checker.isEnglishWord("dependabot"))
        #expect(!checker.isEnglishWord("noli"))
    }

    #if canImport(NaturalLanguage)
    @Test("よく使われる英単語の語彙は、スペルチェッカーが認めるまれな語を弾く")
    func commonVocabulary() throws {
        let checker = try #require(CommonEnglishWordChecker())
        for word in ["token", "kite", "deploy", "commit", "branch", "workflow"] {
            #expect(checker.isEnglishWord(word), "\(word)")
        }
        for word in ["noli", "kins", "cig", "gato", "bd", "cid", "kiri", "doha"] {
            #expect(!checker.isEnglishWord(word), "\(word)")
        }
    }
    #endif
}
