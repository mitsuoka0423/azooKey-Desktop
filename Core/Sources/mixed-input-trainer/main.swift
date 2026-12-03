import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

// 英字の見分けのモデルを学習する（docs/mixed-input-model/plan.md）
//
//   swift run --package-path Core mixed-input-trainer <データのフォルダ> <答え合わせの例文> <書き出す重みの JSON> [回数]
//
// データのフォルダの *.tsv（タグ<TAB>打つキー<TAB>正解の文）を読み、答え合わせの例文と同じ打つキーの行は除いて学習する。

let arguments = CommandLine.arguments
guard arguments.count >= 4 else {
    FileHandle.standardError.write(Data("使い方：mixed-input-trainer <データのフォルダ> <答え合わせの例文> <書き出す重みの JSON> [回数]\n".utf8))
    exit(2)
}
let dataDirectory = URL(fileURLWithPath: arguments[1], isDirectory: true)
let evaluationCorpus = URL(fileURLWithPath: arguments[2])
let output = URL(fileURLWithPath: arguments[3])
let epochs = arguments.count >= 5 ? Int(arguments[4]) ?? 10 : 10

func rows(in url: URL) -> [(typed: String, expected: String)] {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else {
        return []
    }
    return text.split(separator: "\n").compactMap { line in
        guard !line.hasPrefix("#") else {
            return nil
        }
        let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        return columns.count == 3 ? (columns[1], columns[2]) : nil
    }
}

let held = Set(rows(in: evaluationCorpus).map(\.typed))
let files = (try FileManager.default.contentsOfDirectory(at: dataDirectory, includingPropertiesForKeys: nil))
    .filter { $0.pathExtension == "tsv" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
var examples: [MixedInputTagger.Example] = []
var seen: Set<String> = []
var skippedHeld = 0
var skippedLabel = 0
for file in files {
    for row in rows(in: file) {
        guard !held.contains(row.typed) else {
            skippedHeld += 1
            continue
        }
        guard seen.insert(row.typed).inserted else {
            continue
        }
        let typed = Array(row.typed)
        guard let labels = MixedInputLabels.labels(typed: typed, expected: row.expected) else {
            skippedLabel += 1
            continue
        }
        examples.append(.init(typed: typed, labels: labels))
    }
}
print("例：\(examples.count)（答え合わせと重なって除いた \(skippedHeld)、印を作れず除いた \(skippedLabel)）")

#if canImport(NaturalLanguage)
let checker: any EnglishWordChecker = CommonEnglishWordChecker().map { LayeredEnglishWordChecker(common: $0) as any EnglishWordChecker }
    ?? LayeredEnglishWordChecker(common: NoCommonWords())
#else
let checker: any EnglishWordChecker = LayeredEnglishWordChecker(common: NoCommonWords())
#endif

struct NoCommonWords: EnglishWordChecker {
    func isEnglishWord(_ word: String) -> Bool {
        false
    }
}

let started = Date()
let model = MixedInputTagger.train(examples, inputStyle: .roman2kana, checker: checker, epochs: epochs) { epoch, errors in
    print("回 \(epoch)：外した例 \(errors)")
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
try encoder.encode(model).write(to: output)
print("特徴：\(model.weights.count)、\(String(format: "%.1f", Date().timeIntervalSince(started))) 秒、書き出し：\(output.path)")
