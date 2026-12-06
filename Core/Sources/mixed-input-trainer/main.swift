import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

// 英単語の自動判定のモデルを学習する（docs/mixed-input-model/plan.md）
//
//   学習：swift run -c release --package-path Core mixed-input-trainer <データのフォルダ> <答え合わせの例文> <書き出す重みの JSON> [回数]
//   探す：swift run -c release --package-path Core mixed-input-trainer search <データのフォルダ> <答え合わせの例文> <書き出すフォルダ> [試す数]
//
// データのフォルダの *.tsv（タグ<TAB>打つキー<TAB>正解の文）を読み、答え合わせの例文と同じ打つキーの行は除いて学習する。
// 探すときは、学習の設定（回数・使う特徴の種類・迷ったら日本語のしきい値）を変えては学習し、学習データから分けた 1 割（確かめ用）
// で点を付けて、いちばん良いものを残す。LLM は使わない。途中で止めても、書き出すフォルダの記録から続きを試す

struct NoCommonWords: EnglishWordChecker {
    func isEnglishWord(_ word: String) -> Bool {
        false
    }
}

#if canImport(NaturalLanguage)
let checker: any EnglishWordChecker = CommonEnglishWordChecker().map { LayeredEnglishWordChecker(common: $0) as any EnglishWordChecker }
    ?? LayeredEnglishWordChecker(common: NoCommonWords())
#else
let checker: any EnglishWordChecker = LayeredEnglishWordChecker(common: NoCommonWords())
#endif

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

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

/// 印を作れる行だけを例にする
func examples(from rows: [(typed: String, expected: String)]) -> [MixedInputTagger.Example] {
    rows.compactMap { row in
        let typed = Array(row.typed)
        return MixedInputLabels.labels(typed: typed, expected: row.expected).map { .init(typed: typed, labels: $0) }
    }
}

/// データのフォルダの行（答え合わせと同じ打つキーと、重なりを除く）
func trainingRows(in directory: URL, excluding held: Set<String>) throws -> [(typed: String, expected: String)] {
    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "tsv" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    var seen: Set<String> = []
    return files.flatMap { rows(in: $0) }.filter { !held.contains($0.typed) && seen.insert($0.typed).inserted }
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "search" {
    try search(Array(arguments.dropFirst()))
} else {
    try trainOnce(arguments)
}

// MARK: - 1 回学習する

func trainOnce(_ arguments: [String]) throws {
    guard arguments.count >= 3 else {
        fail("使い方：mixed-input-trainer <データのフォルダ> <答え合わせの例文> <書き出す重みの JSON> [回数]")
    }
    let held = Set(rows(in: URL(fileURLWithPath: arguments[1])).map(\.typed))
    let all = examples(from: try trainingRows(in: URL(fileURLWithPath: arguments[0], isDirectory: true), excluding: held))
    print("例：\(all.count)")
    let started = Date()
    let model = MixedInputTagger.train(all, inputStyle: .roman2kana, checker: checker, epochs: arguments.count >= 4 ? Int(arguments[3]) ?? 10 : 10) {
        print("回 \($0)：外した例 \($1)")
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try encoder.encode(model).write(to: URL(fileURLWithPath: arguments[2]))
    print("特徴：\(model.weights.count)、\(String(format: "%.1f", Date().timeIntervalSince(started))) 秒")
}

// MARK: - 設定を探す

/// 学習の設定
struct SearchConfig: Codable, Equatable {
    var epochs: Int
    var seed: UInt64
    /// 使わない特徴の種類（特徴の名前の「=」より前）
    var dropped: [String]
    var margin: Double
}

/// 1 回の試しの記録（log.jsonl の 1 行）
struct Trial: Codable {
    var trial: Int
    var config: SearchConfig
    /// 確かめ用：英語を含む文で印が全部合った数、日本語だけの文で英語の印を付けた数、文の数
    var devExact: Int
    var devJapaneseFalse: Int
    var devCount: Int
    /// 答え合わせの例文で同じように数えたもの（選ぶのには使わず、目安として残す）
    var evalExact: Int
    var evalJapaneseFalse: Int
    var score: Double
    var seconds: Double
}

/// 取り出し済みの特徴付きの例
struct Prepared {
    var typed: [Character]
    var labels: [Bool]
    var features: [[String]]
}

/// 特徴の種類（名前の「=」より前。「bias」「pos0」はそのまま）
func group(of feature: String) -> String {
    feature.split(separator: "=", maxSplits: 1).first.map(String.init) ?? feature
}

func measure(_ tagger: MixedInputTagger, on prepared: [Prepared]) -> (exact: Int, japaneseFalse: Int) {
    var exact = 0
    var japaneseFalse = 0
    for example in prepared {
        let predicted = tagger.labels(features: example.features, typed: example.typed, checker: checker)
        if example.labels.contains(true) {
            exact += predicted == example.labels ? 1 : 0
        } else if predicted.contains(true) {
            japaneseFalse += 1
        }
    }
    return (exact, japaneseFalse)
}

/// 確かめ用の文で外したもの（打つキー<TAB>正解の英字<TAB>モデルの英字）。足すデータの形を決めるのに使う
func failures(_ tagger: MixedInputTagger, on prepared: [Prepared]) -> String {
    func english(_ typed: [Character], _ labels: [Bool]) -> String {
        String(zip(typed, labels).map { $0.1 ? $0.0 : "_" })
    }
    return prepared.compactMap { example in
        let predicted = tagger.labels(features: example.features, typed: example.typed, checker: checker)
        guard predicted != example.labels else {
            return nil
        }
        return "\(String(example.typed))\t\(english(example.typed, example.labels))\t\(english(example.typed, predicted))"
    }.joined(separator: "\n") + "\n"
}

/// 打つキーから決まる数（確かめ用に分けるのに使う。実行ごとに変わらない）
func stableHash(_ text: String) -> UInt64 {
    text.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
}

func search(_ arguments: [String]) throws {
    guard arguments.count >= 3 else {
        fail("使い方：mixed-input-trainer search <データのフォルダ> <答え合わせの例文> <書き出すフォルダ> [試す数]")
    }
    let evaluationRows = rows(in: URL(fileURLWithPath: arguments[1]))
    let output = URL(fileURLWithPath: arguments[2], isDirectory: true)
    let trials = arguments.count >= 4 ? Int(arguments[3]) ?? 100 : 100
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let logURL = output.appendingPathComponent("log.jsonl")

    let all = try trainingRows(in: URL(fileURLWithPath: arguments[0], isDirectory: true), excluding: Set(evaluationRows.map(\.typed)))
    let devRows = all.filter { stableHash($0.typed) % 10 == 0 }
    let trainRows = all.filter { stableHash($0.typed) % 10 != 0 }
    let started = Date()
    func prepare(_ rows: [(typed: String, expected: String)]) -> [Prepared] {
        examples(from: rows).map {
            Prepared(typed: $0.typed, labels: $0.labels, features: MixedInputFeatures.extract($0.typed, inputStyle: .roman2kana, checker: checker))
        }
    }
    let train = prepare(trainRows)
    let dev = prepare(devRows)
    let evaluation = prepare(evaluationRows)
    let groups = Set(train.flatMap { $0.features.flatMap { $0.map(group(of:)) } }).subtracting(["bias"]).sorted()
    print("学習 \(train.count)・確かめ用 \(dev.count)・答え合わせ \(evaluation.count)、特徴の種類 \(groups.count)、取り出し \(String(format: "%.1f", Date().timeIntervalSince(started))) 秒")

    // これまでの記録から続ける
    let decoder = JSONDecoder()
    var history: [Trial] = (try? String(contentsOf: logURL, encoding: .utf8))?
        .split(separator: "\n").compactMap { try? decoder.decode(Trial.self, from: Data($0.utf8)) } ?? []
    var best = history.max { $0.score < $1.score }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let log = try { () throws -> FileHandle in
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: logURL)
        try handle.seekToEnd()
        return handle
    }()

    for trial in history.count..<(history.count + trials) {
        var random = SplitMix(seed: UInt64(trial) &* 2_654_435_761 &+ 1)
        let config = propose(from: best?.config, groups: groups, trial: trial, random: &random)
        let dropped = Set(config.dropped)
        let trialStarted = Date()
        let model = MixedInputTagger.train(
            features: train.map { $0.features.map { $0.filter { !dropped.contains(group(of: $0)) } } },
            labels: train.map(\.labels),
            epochs: config.epochs,
            seed: config.seed
        )
        let tagger = MixedInputTagger(model: model, margin: config.margin)
        let devResult = measure(tagger, on: dev)
        let evalResult = measure(tagger, on: evaluation)
        // 日本語の文を英語と誤るのは、英語を含む文を 1 つ外すより重く見る
        let score = Double(devResult.exact) - 3 * Double(devResult.japaneseFalse)
        let record = Trial(
            trial: trial, config: config,
            devExact: devResult.exact, devJapaneseFalse: devResult.japaneseFalse, devCount: dev.count,
            evalExact: evalResult.exact, evalJapaneseFalse: evalResult.japaneseFalse,
            score: score, seconds: Date().timeIntervalSince(trialStarted)
        )
        try log.write(contentsOf: encoder.encode(record) + Data("\n".utf8))
        history.append(record)
        let improved = best.map { score > $0.score } ?? true
        if improved {
            best = record
            try encoder.encode(model).write(to: output.appendingPathComponent("best-model.json"))
            try encoder.encode(record).write(to: output.appendingPathComponent("best.json"))
            try failures(tagger, on: dev).write(to: output.appendingPathComponent("best-failures.tsv"), atomically: true, encoding: .utf8)
        }
        print("試し \(trial)：点 \(score)（確かめ用 \(devResult.exact)・誤り \(devResult.japaneseFalse)、答え合わせ \(evalResult.exact)・誤り \(evalResult.japaneseFalse)）"
                + "\(String(format: "%.1f", record.seconds)) 秒\(improved ? " ← いちばん良い" : "")")
    }
}

/// 次に試す設定。いちばん良い設定を少し変えたもの（4 回に 1 回は、まったく新しい設定）
func propose(from best: SearchConfig?, groups: [String], trial: Int, random: inout SplitMix) -> SearchConfig {
    let margins: [Double] = [0, 0.5, 1, 2, 4]
    guard let best, Int.random(in: 0..<4, using: &random) != 0 else {
        return SearchConfig(
            epochs: Int.random(in: 5...30, using: &random),
            seed: UInt64(trial),
            dropped: groups.filter { _ in Double.random(in: 0..<1, using: &random) < 0.1 },
            margin: margins.randomElement(using: &random) ?? 0
        )
    }
    var config = best
    config.seed = UInt64(trial)
    switch Int.random(in: 0..<4, using: &random) {
    case 0:
        config.epochs = min(40, max(3, config.epochs + Int.random(in: -5...5, using: &random)))
    case 1:
        config.margin = margins.randomElement(using: &random) ?? 0
    case 2:
        // 特徴の種類を 1 つ、使う・使わないを入れ替える
        if let flipped = groups.randomElement(using: &random) {
            config.dropped = config.dropped.contains(flipped) ? config.dropped.filter { $0 != flipped } : (config.dropped + [flipped]).sorted()
        }
    default:
        // 並べ替えだけを変える
        break
    }
    return config
}

/// 試しごとに決まる乱数
struct SplitMix: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        self.state &+= 0x9E37_79B9_7F4A_7C15
        var value = self.state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
