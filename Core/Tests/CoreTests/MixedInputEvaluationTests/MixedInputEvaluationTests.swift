#if canImport(AppKit)
import AppKit
import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

/// 日本語と英語の混在入力の答え合わせ
///
/// `docs/mixed-input-eval/corpus.tsv` の例文を、アプリと同じ英単語の辞書引き（英単語の語彙＋開発の言葉と製品名）で打って変換し、
/// 正解の文と比べる。結果は `MIXED_INPUT_EVAL_REPORT` に書いたパス（なければ一時ディレクトリ）に Markdown で書き出す。
///
/// テストを落とすのは、壊してはいけない文（fixed）が正解と一致しなくなったときだけ。
/// それ以外の外れ（日本語の文を英語と誤ったものを含む）は報告に出すだけにする（改善の目安にするため）
@MainActor
@Suite("混在入力の答え合わせ")
struct MixedInputEvaluationTests {
    struct Case {
        var tags: Set<String>
        var typed: String
        var expected: String
        var line: Int
    }

    struct Result {
        var testCase: Case
        var output: String

        var isExactMatch: Bool { self.output == self.testCase.expected }
        /// 英字の部分（半角の英字・記号の並び）だけが一致するか
        var isASCIIMatch: Bool { Self.asciiRuns(self.output) == Self.asciiRuns(self.testCase.expected) }
        /// 日本語だけの文に英字が出たか
        var isFalseEnglish: Bool { self.testCase.tags.contains("ja") && self.output.contains { $0.isASCII && $0.isLetter } }

        static func asciiRuns(_ text: String) -> [String] {
            text.split { !($0.isASCII && $0 != " ") }.map(String.init)
        }
    }

    private struct SpellCheckerWordChecker: EnglishWordChecker {
        func isEnglishWord(_ word: String) -> Bool {
            NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
                .location == NSNotFound
        }
    }

    static let corpusURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // MixedInputEvaluationTests
        .deletingLastPathComponent()  // CoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // Core
        .deletingLastPathComponent()  // リポジトリ
        .appendingPathComponent("docs/mixed-input-eval/corpus.tsv")

    static func loadCases() throws -> [Case] {
        let text = try String(contentsOf: Self.corpusURL, encoding: .utf8)
        return text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap { index, line in
            guard !line.isEmpty, !line.hasPrefix("#") else {
                return nil
            }
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard columns.count == 3 else {
                return nil
            }
            let tags = Set(columns[0].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            return Case(tags: tags, typed: columns[1], expected: columns[2], line: index + 1)
        }
    }

    /// MIXED_INPUT_MODEL に重みの JSON のパスがあれば、規則ではなくそのモデルで見分ける（docs/mixed-input-model/plan.md）。
    /// MIXED_INPUT_MARGIN で、英語にするときのしきい値を変えられる
    static let tagger: MixedInputTagger? = {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["MIXED_INPUT_MODEL"],
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let model = try? JSONDecoder().decode(MixedInputTagger.Model.self, from: data) else {
            return nil
        }
        return MixedInputTagger(model: model, margin: environment["MIXED_INPUT_MARGIN"].flatMap(Double.init) ?? 0)
    }()

    static func convert(_ typed: String) -> String {
        let manager = SegmentsManager(
            kanaKanjiConverter: KanaKanjiConverter.withDefaultDictionary(),
            applicationDirectoryURL: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
            containerURL: nil,
            context: .init(useZenzai: false, forceLiveConversionPanel: true)
        )
        // アプリと同じ判定（よく使われる英単語の語彙＋開発の言葉と製品名）
        manager.englishWordChecker = CommonEnglishWordChecker().map { LayeredEnglishWordChecker(common: $0) as any EnglishWordChecker }
            ?? LayeredEnglishWordChecker(common: SpellCheckerWordChecker())
        manager.englishJudgementStrategy = Self.tagger.map { .model($0) } ?? .rules
        for character in typed {
            if character == " " {
                // 空白は Shift+Space で入れる
                _ = manager.handleLiveConversionPanelKey(.literalSpace)
            } else if character == "-" {
                // 日本語入力中の - キーは長音（アプリではキーの割り当てで「ー」になる）
                manager.insertAtCursorPosition("ー", inputStyle: .roman2kana)
            } else {
                manager.insertAtCursorPosition(String(character), inputStyle: .roman2kana)
            }
        }
        return manager.getCurrentMarkedText(inputState: .composing).map(\.content).joined()
    }

    static func report(_ results: [Result]) -> String {
        func rate(_ count: Int, _ total: Int) -> String {
            total == 0 ? "-" : String(format: "%d/%d（%.0f%%）", count, total, Double(count) / Double(total) * 100)
        }
        let ja = results.filter { $0.testCase.tags.contains("ja") }
        let others = results.filter { !$0.testCase.tags.contains("ja") }
        let holdout = results.filter { $0.testCase.tags.contains("holdout") }
        let training = results.filter { !$0.testCase.tags.contains("holdout") }
        var lines = [
            "# 混在入力の答え合わせ",
            "",
            "| 指標 | 値 |",
            "| --- | --- |",
            "| 完全一致 | \(rate(results.filter(\.isExactMatch).count, results.count)) |",
            "| 英字一致 | \(rate(results.filter(\.isASCIIMatch).count, results.count)) |",
            "| 日本語の文を英語と誤った | \(rate(ja.filter(\.isFalseEnglish).count, ja.count)) |",
            "| 英語を含む文の英字一致 | \(rate(others.filter(\.isASCIIMatch).count, others.count)) |",
            "| 直す材料の完全一致 / 英字一致 | \(rate(training.filter(\.isExactMatch).count, training.count)) / \(rate(training.filter(\.isASCIIMatch).count, training.count)) |",
            "| 確かめるだけ（holdout）の完全一致 / 英字一致 | \(rate(holdout.filter(\.isExactMatch).count, holdout.count)) / \(rate(holdout.filter(\.isASCIIMatch).count, holdout.count)) |",
            "",
            "| 行 | タグ | 打つキー | 正解 | 結果 | 完全 | 英字 |",
            "| --- | --- | --- | --- | --- | --- | --- |"
        ]
        for result in results {
            let testCase = result.testCase
            lines.append(
                "| \(testCase.line) | \(testCase.tags.sorted().joined(separator: ",")) | `\(testCase.typed)` | \(testCase.expected) | \(result.output) | "
                    + "\(result.isExactMatch ? "✓" : "✗") | \(result.isASCIIMatch ? "✓" : "✗") |"
            )
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 合否のスクリプト（Tools/mixed_input_eval_compare.py）が読む JSON
    static func json(_ results: [Result]) throws -> Data {
        let cases: [[String: Any]] = results.map { result in
            [
                "line": result.testCase.line,
                "tags": result.testCase.tags.sorted(),
                "typed": result.testCase.typed,
                "expected": result.testCase.expected,
                "output": result.output,
                "exact": result.isExactMatch,
                "ascii": result.isASCIIMatch,
                "falseEnglish": result.isFalseEnglish
            ]
        }
        return try JSONSerialization.data(withJSONObject: ["cases": cases], options: [.prettyPrinted, .sortedKeys])
    }

    @Test("例文を打って正解と比べ、報告を書き出す")
    func evaluate() throws {
        let cases = try Self.loadCases()
        #expect(!cases.isEmpty)
        let results = cases.map { Result(testCase: $0, output: Self.convert($0.typed)) }

        let report = Self.report(results)
        let path = ProcessInfo.processInfo.environment["MIXED_INPUT_EVAL_REPORT"]
            ?? NSTemporaryDirectory() + "mixed_input_eval_report.md"
        try report.write(toFile: path, atomically: true, encoding: .utf8)
        print("混在入力の答え合わせ：\(path)")
        if let jsonPath = ProcessInfo.processInfo.environment["MIXED_INPUT_EVAL_JSON"] {
            try Self.json(results).write(to: URL(fileURLWithPath: jsonPath))
        }

        for result in results where result.testCase.tags.contains("fixed") && !result.isExactMatch {
            Issue.record("壊してはいけない文が変わった（\(result.testCase.line) 行目）：\(result.testCase.typed) → \(result.output)（正解：\(result.testCase.expected)）")
        }
    }
}
#endif
