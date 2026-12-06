/// かなの並びが、日本語として打った文には出てこない形か
///
/// 英単語をローマ字のつもりで読むと、「bug＋wo」が「ぶぐぉ」、「access＋suru」が「あっせっっする」のように、
/// 普通の日本語にはない並びになる。英単語の自動判定では、こうした並びになる区切り方を日本語として扱わない
public enum KanaNaturalness {
    /// 小さい「ぁぃぅぇぉ」と、そのすぐ前に来てよい字（ふぁ・てぃ・とぅ・しぇ・うぉ など）
    static let smallVowelPredecessors: [Character: Set<Character>] = [
        "ぁ": ["ふ", "つ", "ゔ", "う"],
        "ぃ": ["て", "で", "ふ", "つ", "ゔ", "う"],
        "ぅ": ["と", "ど", "ふ", "ゔ", "う"],
        "ぇ": ["し", "じ", "ち", "つ", "ふ", "ゔ", "う", "い"],
        "ぉ": ["ふ", "つ", "ゔ", "う"]
    ]
    /// 小さい「ゃゅょ」のすぐ前に来てよい字（い段と、てゅ・でゅ・ふゅ）
    static let smallYPredecessors: Set<Character> = [
        "き", "し", "ち", "に", "ひ", "み", "り", "ぎ", "じ", "ぢ", "び", "ぴ", "て", "で", "ふ", "ゔ"
    ]
    /// 「っ」のすぐ後ろに来てはいけない字
    static let invalidAfterSokuon: Set<Character> = ["あ", "い", "う", "え", "お", "ん", "っ", "ー"]

    /// 不自然な並びを含むか。ひらがなでもカタカナでもよい。ローマ字の打ちかけ（英字）は見ない
    public static func isUnnatural(_ kana: String) -> Bool {
        let chars = Array(Self.hiragana(kana))
        for (index, character) in chars.enumerated() {
            let previous: Character? = index > 0 ? chars[index - 1] : nil
            if let allowed = Self.smallVowelPredecessors[character] {
                guard let previous, allowed.contains(previous) else {
                    return true
                }
            } else if "ゃゅょ".contains(character) {
                guard let previous, Self.smallYPredecessors.contains(previous) else {
                    return true
                }
            } else if previous == "っ", Self.invalidAfterSokuon.contains(character) {
                return true
            }
        }
        return false
    }

    /// カタカナをひらがなに直す（ひらがな以外はそのまま）
    static func hiragana(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            // ァ(U+30A1)〜ヶ(U+30F6) はひらがなと 0x60 ずれて並んでいる（ヴ は ゔ になる）
            if (0x30A1...0x30F6).contains(scalar.value), let hiragana = Unicode.Scalar(scalar.value - 0x60) {
                hiragana
            } else {
                scalar
            }
        }))
    }
}
