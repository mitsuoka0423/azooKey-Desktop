import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// 日本語と英語が混ざった入力で、打ったキーの 1 文字ずつに「英語（英字のまま渡す）」か「日本語」の印を付けるモデル
///
/// 平均化パーセプトロン（構造化パーセプトロン）。文字ごとの特徴の重みと、印のつながり（遷移）の重みを足し合わせ、
/// ビタビで並び全体の印を決める。学習は `MixedInputTagger.train`、重みは `Model` を JSON で読み書きする。
/// 計画は docs/mixed-input-model/plan.md
public struct MixedInputTagger: Sendable {
    /// 学習した重み
    public struct Model: Codable, Sendable, Equatable {
        /// 特徴ごとの重み。[日本語, 英語]
        public var weights: [String: [Double]]
        /// 印のつながりの重み。transitions[前][後]（0 が日本語、1 が英語）。先頭は start
        public var transitions: [[Double]]
        public var start: [Double]

        public init(weights: [String: [Double]] = [:], transitions: [[Double]] = [[0, 0], [0, 0]], start: [Double] = [0, 0]) {
            self.weights = weights
            self.transitions = transitions
            self.start = start
        }
    }

    public let model: Model
    /// 英語の点数が日本語の点数をこれだけ上回るときだけ英語にする（迷ったら日本語に倒す）
    public var margin: Double

    public init(model: Model, margin: Double = 0) {
        self.model = model
        self.margin = margin
    }

    /// 英字のまま渡す範囲（`typed` の位置）。重ならず、前から順。空白は含めない
    public func englishRanges(in typed: [Character], inputStyle: InputStyle, checker: some EnglishWordChecker) -> [Range<Int>] {
        let labels = self.labels(for: typed, inputStyle: inputStyle, checker: checker)
        var ranges: [Range<Int>] = []
        var start: Int?
        for (index, isEnglish) in labels.enumerated() {
            let english = isEnglish && typed[index] != " "
            if english, start == nil {
                start = index
            } else if !english, let begin = start {
                ranges.append(begin..<index)
                start = nil
            }
        }
        if let begin = start {
            ranges.append(begin..<typed.count)
        }
        return ranges
    }

    /// 文字ごとの印（`true` が英語）
    public func labels(for typed: [Character], inputStyle: InputStyle, checker: some EnglishWordChecker) -> [Bool] {
        let features = MixedInputFeatures.extract(typed, inputStyle: inputStyle, checker: checker)
        return self.labels(features: features, typed: typed, checker: checker)
    }

    /// 取り出し済みの特徴から印を決める（ビタビのあと、英単語の範囲にそろえ、英単語のあいだの助詞を分ける）
    public func labels(features: [[String]], typed: [Character], checker: some EnglishWordChecker) -> [Bool] {
        let labels = Self.viterbi(features: features, model: self.model, margin: self.margin)
        let snapped = Self.snapToWords(labels, typed: typed, checker: checker)
        return Self.splitParticles(snapped, typed: typed, checker: checker)
    }

    /// 英単語と英単語のあいだに挟まった助詞
    static let particles: [[Character]] = ["no", "ga", "de", "ni", "wo", "to", "ha", "na", "mo"].map { Array($0) }

    /// 英語の印が続く英字の並びが、それ自体は英単語でなく「英単語＋助詞＋英単語」に分かれるなら、助詞を日本語に戻す
    /// （「releasenotag」の no、「CIdelint」の de）。英単語どうしは空白で区切って打つので、空白なしに助詞の形を挟む並びは
    /// 日本語の助詞と見る
    static func splitParticles(_ labels: [Bool], typed: [Character], checker: some EnglishWordChecker) -> [Bool] {
        func isWord(_ slice: ArraySlice<Character>) -> Bool {
            if slice.count >= 2 && slice.allSatisfy({ $0.isUppercase && $0.isASCII }) {
                return true
            }
            return slice.count >= 3 && checker.isEnglishWord(String(slice))
        }
        /// 範囲が「英単語（＋助詞＋英単語）…」に分かれるなら、助詞の位置を返す。分かれなければ nil
        func segment(_ range: Range<Int>) -> [Int]? {
            if isWord(typed[range]) {
                return []
            }
            guard range.count > 4 else {
                return nil
            }
            for index in range.lowerBound + 2..<range.upperBound where isWord(typed[range.lowerBound..<index]) {
                for particle in Self.particles where index + particle.count < range.upperBound
                    && Array(typed[index..<index + particle.count]) == particle {
                    if let rest = segment(index + particle.count..<range.upperBound) {
                        return Array(index..<index + particle.count) + rest
                    }
                }
            }
            return nil
        }
        var result = labels
        var start = 0
        while start < typed.count {
            guard result[start] && typed[start].isLetter && typed[start].isASCII else {
                start += 1
                continue
            }
            var end = start
            while end < typed.count && result[end] && typed[end].isLetter && typed[end].isASCII {
                end += 1
            }
            if !isWord(typed[start..<end]), let positions = segment(start..<end) {
                for index in positions {
                    result[index] = false
                }
            }
            start = end
        }
        return result
    }

    /// モデルの印を英単語の範囲にそろえる。モデルは 1 文字ずつ印を付けるので、英単語の途中で日本語に切り替わる
    /// ことがある（「retry」の re だけ日本語で「れtry」）。英単語と認められる範囲の半分以上が英語なら、範囲の頭から
    /// 範囲の中の最後の英語の印までを英語にし（頭の欠けと途中の穴を埋める）、
    /// どの英単語の範囲にも入らない小文字の英語の印は日本語に戻す。長い範囲から先にそろえる
    static func snapToWords(_ labels: [Bool], typed: [Character], checker: some EnglishWordChecker) -> [Bool] {
        let spans = MixedInputFeatures.englishSpans(typed, checker: checker).sorted { $0.count > $1.count }
        var result = labels
        var decided = Array(repeating: false, count: typed.count)
        // 範囲の頭が音節の途中（「wo＋push」の中の opus）なら、そろえない
        for span in spans where !span.contains(where: { decided[$0] }) && MixedInputFeatures.startsAtSyllableBoundary(span, in: typed) {
            let english = span.filter { labels[$0] }.count
            // 後ろには延ばさない（「commit」の印に「commits」をそろえると、後ろの s が助詞の頭から取られる）
            guard english * 2 >= span.count, let last = span.last(where: { labels[$0] }) else {
                continue
            }
            for index in span.lowerBound...last {
                result[index] = true
                decided[index] = true
            }
        }
        for index in typed.indices where result[index] && !decided[index] && typed[index].isLowercase {
            // 大文字に続く小文字（「GitHub」の itHub など、英単語の辞書引きにない名前）は残す
            let previous = index > 0 ? typed[index - 1] : " "
            let next = index + 1 < typed.count ? typed[index + 1] : " "
            // 大文字に続く小文字（「GitHub」の itHub）と、大文字の直前の小文字 1 字（「eBay」の e）は残す
            let followsEnglishLetter = previous.isLetter && previous.isASCII && result[index - 1]
            let precedesCapital = next.isUppercase && next.isASCII && result[index + 1]
            if !followsEnglishLetter && !precedesCapital {
                result[index] = false
            }
        }
        return result
    }

    /// Core に同梱した重みで作る。重みがない・読めないときは `nil`
    public static func bundled(margin: Double = 0) -> MixedInputTagger? {
        guard let url = Bundle.module.url(forResource: "mixed_input_model", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let model = try? JSONDecoder().decode(Model.self, from: data),
              !model.weights.isEmpty else {
            return nil
        }
        return MixedInputTagger(model: model, margin: margin)
    }

    // MARK: - 推論

    static func emission(_ features: [String], model: Model) -> [Double] {
        var score = [0.0, 0.0]
        for feature in features {
            if let weight = model.weights[feature] {
                score[0] += weight[0]
                score[1] += weight[1]
            }
        }
        return score
    }

    static func viterbi(features: [[String]], model: Model, margin: Double = 0) -> [Bool] {
        // 英語の側に margin の不利を付ける（迷ったら日本語）
        let emissions = features.map { features in
            var score = Self.emission(features, model: model)
            score[1] -= margin
            return score
        }
        return Self.viterbi(emissions: emissions, transitions: model.transitions, start: model.start)
    }

    static func viterbi(emissions: [[Double]], transitions: [[Double]], start: [Double]) -> [Bool] {
        guard let first = emissions.first else {
            return []
        }
        var best = [start[0] + first[0], start[1] + first[1]]
        var back: [[Int]] = []
        for emission in emissions.dropFirst() {
            var next = [0.0, 0.0]
            var pointers = [0, 0]
            for label in 0..<2 {
                let fromJapanese = best[0] + transitions[0][label]
                let fromEnglish = best[1] + transitions[1][label]
                pointers[label] = fromEnglish > fromJapanese ? 1 : 0
                next[label] = max(fromJapanese, fromEnglish) + emission[label]
            }
            back.append(pointers)
            best = next
        }
        var label = best[1] > best[0] ? 1 : 0
        var result = [label]
        for pointers in back.reversed() {
            label = pointers[label]
            result.append(label)
        }
        return result.reversed().map { $0 == 1 }
    }

    // MARK: - 学習

    /// 学習の 1 例。打ったキーと文字ごとの印
    public struct Example: Sendable {
        public var typed: [Character]
        public var labels: [Bool]

        public init(typed: [Character], labels: [Bool]) {
            self.typed = typed
            self.labels = labels
        }
    }

    /// 印のつながりと先頭の重みを、正しい並びの側に寄せる
    private static func updateTransitions(_ model: inout Model, gold: [Int], predicted: [Int]) {
        for position in gold.indices {
            if position == 0 {
                if gold[0] != predicted[0] {
                    model.start[gold[0]] += 1
                    model.start[predicted[0]] -= 1
                }
            } else if gold[position - 1] != predicted[position - 1] || gold[position] != predicted[position] {
                model.transitions[gold[position - 1]][gold[position]] += 1
                model.transitions[predicted[position - 1]][predicted[position]] -= 1
            }
        }
    }

    /// 平均化パーセプトロンで学習する。`epochs` 回すべての例をなめる。並べ替えは `seed` で決まる
    public static func train(
        _ examples: [Example],
        inputStyle: InputStyle,
        checker: some EnglishWordChecker,
        epochs: Int = 10,
        seed: UInt64 = 42,
        progress: ((Int, Int) -> Void)? = nil
    ) -> Model {
        let extracted = examples.map { MixedInputFeatures.extract($0.typed, inputStyle: inputStyle, checker: checker) }
        return Self.train(features: extracted, labels: examples.map(\.labels), epochs: epochs, seed: seed, progress: progress)
    }

    /// 取り出し済みの特徴から学習する（設定を変えて何度も学習するときに、特徴を取り出し直さないため）。
    /// 特徴の名前は番号に置き換えて数える
    public static func train(
        features extracted: [[[String]]],
        labels: [[Bool]],
        epochs: Int = 10,
        seed: UInt64 = 42,
        progress: ((Int, Int) -> Void)? = nil
    ) -> Model {
        var ids: [String: Int] = [:]
        var names: [String] = []
        let encoded = extracted.map { sentence in
            sentence.map { features in
                features.map { feature in
                    if let id = ids[feature] {
                        return id
                    }
                    ids[feature] = names.count
                    names.append(feature)
                    return names.count - 1
                }
            }
        }
        let gold = labels.map { $0.map { $0 ? 1 : 0 } }
        var state = PerceptronState(featureCount: names.count)
        var order = Array(encoded.indices)
        var random = SplitMix64(seed: seed)
        for epoch in 0..<epochs {
            order.shuffle(using: &random)
            var errors = 0
            for index in order {
                let sentence = encoded[index]
                let predicted = Self.viterbi(emissions: sentence.map(state.emission), transitions: state.model.transitions, start: state.model.start)
                    .map { $0 ? 1 : 0 }
                let expected = gold[index]
                if predicted != expected {
                    errors += 1
                    for position in expected.indices where expected[position] != predicted[position] {
                        for id in sentence[position] {
                            state.bump(id, expected[position], 1)
                            state.bump(id, predicted[position], -1)
                        }
                    }
                    Self.updateTransitions(&state.model, gold: expected, predicted: predicted)
                }
                state.advance()
            }
            progress?(epoch + 1, errors)
        }
        return state.averaged(names: names)
    }
}

/// 平均化パーセプトロンの学習中の数（特徴は番号で持つ）
struct PerceptronState {
    /// 重みと、平均のための足し合わせ（遅延更新）。[番号 * 2 + 印]
    var weights: [Double]
    var totals: [Double]
    /// 特徴ごとに、最後に足し合わせた時
    var stamps: [Int]
    /// 印のつながりと先頭の重み（`weights` は使わない）
    var model = MixedInputTagger.Model()
    var transitionTotals = [[0.0, 0.0], [0.0, 0.0]]
    var startTotals = [0.0, 0.0]
    var step = 1

    init(featureCount: Int) {
        self.weights = Array(repeating: 0, count: featureCount * 2)
        self.totals = Array(repeating: 0, count: featureCount * 2)
        self.stamps = Array(repeating: 1, count: featureCount)
    }

    func emission(_ features: [Int]) -> [Double] {
        var score = [0.0, 0.0]
        for id in features {
            score[0] += self.weights[id * 2]
            score[1] += self.weights[id * 2 + 1]
        }
        return score
    }

    mutating func bump(_ id: Int, _ label: Int, _ delta: Double) {
        let elapsed = Double(self.step - self.stamps[id])
        self.totals[id * 2] += self.weights[id * 2] * elapsed
        self.totals[id * 2 + 1] += self.weights[id * 2 + 1] * elapsed
        self.weights[id * 2 + label] += delta
        self.stamps[id] = self.step
    }

    /// 1 例を見終えたら、つながりと先頭の重みを足し合わせて、時を進める
    mutating func advance() {
        for from in 0..<2 {
            for to in 0..<2 {
                self.transitionTotals[from][to] += self.model.transitions[from][to]
            }
            self.startTotals[from] += self.model.start[from]
        }
        self.step += 1
    }

    /// 足し合わせを回数で割って平均の重みにする
    func averaged(names: [String]) -> MixedInputTagger.Model {
        // CI のコンパイラは型の推論が手元より厳しい（時間切れ・あいまいと言われた）ので、型を書いて式を分ける
        var averaged = MixedInputTagger.Model()
        let steps = Double(self.step)
        let threshold: Double = 0.0001
        for (id, name) in names.enumerated() {
            let elapsed = Double(self.step - self.stamps[id])
            let english: Double = self.average(at: id * 2, elapsed: elapsed, steps: steps)
            let japanese: Double = self.average(at: id * 2 + 1, elapsed: elapsed, steps: steps)
            // 小さい重みは捨てて、重みのファイルを小さくする
            if english.magnitude > threshold || japanese.magnitude > threshold {
                averaged.weights[name] = [Self.rounded(english), Self.rounded(japanese)]
            }
        }
        averaged.transitions = self.transitionTotals.map { (row: [Double]) -> [Double] in
            row.map { (total: Double) -> Double in total / steps }
        }
        averaged.start = self.startTotals.map { (total: Double) -> Double in total / steps }
        return averaged
    }

    private func average(at index: Int, elapsed: Double, steps: Double) -> Double {
        let total: Double = self.totals[index] + self.weights[index] * elapsed
        return total / steps
    }

    /// 小数 4 桁に丸める
    private static func rounded(_ value: Double) -> Double {
        (value * 10_000).rounded() / 10_000
    }
}

/// 並べ替えを毎回同じにするための乱数
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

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

/// 学習用の印を、正解の文から作る
public enum MixedInputLabels {
    /// 正解の文の半角英字・記号の並び（空白を除く）を、打ったキーの中に前から順に見つけて英語の印を付ける。
    /// 見つからないときは `nil`（その行は学習に使わない）
    public static func labels(typed: [Character], expected: String) -> [Bool]? {
        let runs = expected.split { !($0.isASCII && $0 != " ") }.map { Array($0) }
        var labels = Array(repeating: false, count: typed.count)
        var position = 0
        for run in runs {
            guard let found = Self.find(run, in: typed, from: position) else {
                return nil
            }
            for index in found..<(found + run.count) {
                labels[index] = true
            }
            position = found + run.count
        }
        return labels
    }

    private static func find(_ run: [Character], in typed: [Character], from start: Int) -> Int? {
        guard run.count <= typed.count else {
            return nil
        }
        var index = start
        while index + run.count <= typed.count {
            if Array(typed[index..<(index + run.count)]) == run {
                return index
            }
            index += 1
        }
        return nil
    }
}

/// 文字ごとの特徴
public enum MixedInputFeatures {
    /// 英単語として探す長さ
    static let wordLengths = 3...12

    /// 英単語と認められる範囲（小文字にして見る）
    static func englishSpans(_ chars: [Character], checker: some EnglishWordChecker) -> [Range<Int>] {
        let lower = chars.map { Character($0.lowercased()) }
        var spans: [Range<Int>] = []
        for start in chars.indices where chars[start].isLetter && chars[start].isASCII {
            for length in Self.wordLengths where start + length <= chars.count {
                let span = start..<(start + length)
                guard lower[span].allSatisfy({ $0.isLetter && $0.isASCII }) else {
                    break
                }
                if checker.isEnglishWord(String(lower[span])) {
                    spans.append(span)
                }
            }
        }
        return spans
    }

    public static func extract(_ chars: [Character], inputStyle: InputStyle, checker: some EnglishWordChecker) -> [[String]] {
        let lower = chars.map { Character($0.lowercased()) }
        let classes = chars.map(Self.charClass)
        let englishSpans = Self.englishSpans(chars, checker: checker)
        var cleanCache: [String: Bool] = [:]
        func isClean(_ slice: ArraySlice<Character>) -> Bool {
            let key = String(slice)
            if let cached = cleanCache[key] {
                return cached
            }
            var text = ComposingText()
            text.insertAtCursorPosition(key.lowercased(), inputStyle: inputStyle)
            var converted = text.convertTarget
            if converted.hasSuffix("n") {
                converted.removeLast()
            }
            let clean = !converted.unicodeScalars.contains { (0x61...0x7A).contains($0.value) }
            cleanCache[key] = clean
            return clean
        }

        return chars.indices.map { index in
            func char(_ offset: Int) -> String {
                let position = index + offset
                guard chars.indices.contains(position) else {
                    return position < 0 ? "^" : "$"
                }
                return String(lower[position])
            }
            func cls(_ offset: Int) -> String {
                let position = index + offset
                guard chars.indices.contains(position) else {
                    return position < 0 ? "^" : "$"
                }
                return classes[position]
            }
            var features = [
                "bias",
                "c0=\(char(0))",
                "c-1=\(char(-1))",
                "c+1=\(char(1))",
                "c-1c0=\(char(-1))\(char(0))",
                "c0c+1=\(char(0))\(char(1))",
                "c-2c-1c0=\(char(-2))\(char(-1))\(char(0))",
                "c-1c0c+1=\(char(-1))\(char(0))\(char(1))",
                "c0c+1c+2=\(char(0))\(char(1))\(char(2))",
                "k=\(cls(-2))\(cls(-1))\(cls(0))\(cls(1))\(cls(2))",
                "k0=\(cls(0))",
                "k-1k0=\(cls(-1))\(cls(0))",
                "k0k+1=\(cls(0))\(cls(1))"
            ]
            // ローマ字として読み切れるか（ここで終わる 2〜4 文字、ここから始まる 2〜4 文字）
            for length in 2...4 {
                if index - length + 1 >= 0 {
                    features.append("back\(length)=\(isClean(lower[(index - length + 1)...index]))")
                }
                if index + length <= chars.count {
                    features.append("fwd\(length)=\(isClean(lower[index..<(index + length)]))")
                }
            }
            // 英単語の範囲に入っているか
            let covering = englishSpans.filter { $0.contains(index) }
            if let longest = covering.max(by: { $0.count < $1.count }) {
                let length = min(longest.count, 8)
                let place = longest.lowerBound == index ? "begin" : (longest.upperBound - 1 == index ? "end" : "mid")
                features.append("eng=\(length)")
                features.append("eng=\(length):\(place)")
                features.append("engclean=\(isClean(lower[longest]))")
                features.append("engclean=\(isClean(lower[longest])):\(length)")
                // 範囲のすぐ後ろの文字の種類（助詞が続くか）
                let after = longest.upperBound < chars.count ? classes[longest.upperBound] : "$"
                features.append("engafter=\(after)")
                let follow = longest.upperBound + 1 < chars.count
                    ? String(lower[longest.upperBound...(longest.upperBound + 1)]) : "$"
                features.append("engfollow=\(follow)")
                // 範囲の頭が音節の切れ目か、範囲のすぐ前の 2 文字（助詞など）、文の頭か
                let bound = Self.startsAtSyllableBoundary(longest, in: chars)
                let before = longest.lowerBound >= 2 ? String(lower[(longest.lowerBound - 2)..<longest.lowerBound]) : (longest.lowerBound == 1 ? "^" + String(lower[0]) : "^")
                features.append("engbound=\(bound)")
                features.append("engbound=\(bound):\(place)")
                features.append("engbefore=\(before)")
                features.append("engbefore=\(before):\(isClean(lower[longest]))")
                features.append("engfull=\(length):\(place):\(isClean(lower[longest])):\(bound)")
                // 音節の切れ目から始まる範囲のうち、いちばん長いもの
                if let bounded = covering.filter({ Self.startsAtSyllableBoundary($0, in: chars) }).max(by: { $0.count < $1.count }) {
                    let boundedPlace = bounded.lowerBound == index ? "begin" : (bounded.upperBound - 1 == index ? "end" : "mid")
                    features.append("bspan=\(min(bounded.count, 8)):\(boundedPlace)")
                }
            } else {
                features.append("eng=none")
            }
            if index == 0 {
                features.append("pos0")
            }
            features.append("engcount=\(min(covering.count, 3))")
            if DeveloperVocabulary.contains(String(lower[index])) == false,
               let dev = covering.first(where: { DeveloperVocabulary.contains(String(lower[$0])) }) {
                features.append("dev=\(min(dev.count, 8))")
            }
            return features
        }
    }

    /// 範囲の頭が音節の切れ目にあるか（前が子音なら、助詞などの音節の途中から始まる語）
    static func startsAtSyllableBoundary(_ span: Range<Int>, in chars: [Character]) -> Bool {
        guard span.lowerBound > 0 else {
            return true
        }
        let previous = chars[span.lowerBound - 1]
        return !(previous.isLowercase && previous.isASCII && !"aiueo".contains(previous))
    }

    /// 文字の種類。大文字・母音・n・子音・空白・数字・記号
    static func charClass(_ character: Character) -> String {
        if character == " " {
            return "S"
        }
        if character.isUppercase {
            return "U"
        }
        if "aiueo".contains(character) {
            return "V"
        }
        if character == "n" {
            return "N"
        }
        if character.isLetter && character.isASCII {
            return "C"
        }
        if character.isNumber {
            return "D"
        }
        return "P"
    }
}
