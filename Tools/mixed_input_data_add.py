#!/usr/bin/env python3
"""英単語の自動判定の学習データを確かめて足す（docs/mixed-input-model/datagen.md）

    python3 -I Tools/mixed_input_data_add.py <書いた行のファイル> <足す先の .tsv>

書いた行は「タグ<TAB>読み<TAB>正解の文」。読みは、日本語の部分をひらがな・カタカナで、英単語を正解の文と同じ綴りで書く
（英単語どうしの空白はそのまま）。読みを打つキー（ローマ字）に直し、次の行を捨てて、残りを足す先に書き足す。
- 列が 3 つでない、タグが ja・mix・mix,cap でない
- 読みに、かな・英字・数字・空白・長音（ー）以外の字がある
- ja なのに正解の文に英字がある。mix なのに英字がない
- 正解の文の英字の並びが、打つキーの中に前から順に見つからない（印を作れない）
- 答え合わせの例文（docs/mixed-input-eval/corpus.tsv）か、学習データ（docs/mixed-input-model/data/*.tsv）に同じ打つキーがある
LLM には既存のデータを読ませず、重なりと書式はここで確かめる。
"""
import glob
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

BASE = {
    "あ": "a", "い": "i", "う": "u", "え": "e", "お": "o",
    "か": "ka", "き": "ki", "く": "ku", "け": "ke", "こ": "ko",
    "さ": "sa", "し": "si", "す": "su", "せ": "se", "そ": "so",
    "た": "ta", "ち": "ti", "つ": "tu", "て": "te", "と": "to",
    "な": "na", "に": "ni", "ぬ": "nu", "ね": "ne", "の": "no",
    "は": "ha", "ひ": "hi", "ふ": "hu", "へ": "he", "ほ": "ho",
    "ま": "ma", "み": "mi", "む": "mu", "め": "me", "も": "mo",
    "や": "ya", "ゆ": "yu", "よ": "yo",
    "ら": "ra", "り": "ri", "る": "ru", "れ": "re", "ろ": "ro",
    "わ": "wa", "を": "wo",
    "が": "ga", "ぎ": "gi", "ぐ": "gu", "げ": "ge", "ご": "go",
    "ざ": "za", "じ": "zi", "ず": "zu", "ぜ": "ze", "ぞ": "zo",
    "だ": "da", "ぢ": "di", "づ": "du", "で": "de", "ど": "do",
    "ば": "ba", "び": "bi", "ぶ": "bu", "べ": "be", "ぼ": "bo",
    "ぱ": "pa", "ぴ": "pi", "ぷ": "pu", "ぺ": "pe", "ぽ": "po",
    "ゔ": "vu",
    "ぁ": "xa", "ぃ": "xi", "ぅ": "xu", "ぇ": "xe", "ぉ": "xo",
    "ゃ": "xya", "ゅ": "xyu", "ょ": "xyo", "ゎ": "xwa",
}
# 2 字で 1 音になるもの（先に見る）
PAIRS = {
    "ふぁ": "fa", "ふぃ": "fi", "ふぇ": "fe", "ふぉ": "fo", "ふゅ": "fyu",
    "てぃ": "thi", "でぃ": "dhi", "てゅ": "thu", "でゅ": "dhu", "とぅ": "twu", "どぅ": "dwu",
    "うぃ": "wi", "うぇ": "we", "うぉ": "who",
    "ゔぁ": "va", "ゔぃ": "vi", "ゔぇ": "ve", "ゔぉ": "vo",
    "しぇ": "sye", "じぇ": "zye", "ちぇ": "tye", "いぇ": "ye",
    "つぁ": "tsa", "つぃ": "tsi", "つぇ": "tse", "つぉ": "tso",
}
for head, roman in [("き", "ky"), ("し", "sy"), ("ち", "ty"), ("に", "ny"), ("ひ", "hy"), ("み", "my"), ("り", "ry"),
                    ("ぎ", "gy"), ("じ", "zy"), ("ぢ", "dy"), ("び", "by"), ("ぴ", "py")]:
    for small, vowel in [("ゃ", "a"), ("ゅ", "u"), ("ょ", "o")]:
        PAIRS[head + small] = roman + vowel


def hiragana(text):
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in text)


def to_typed(reading):
    """読みを打つキーに直す。直せない字があれば None"""
    text = hiragana(reading)
    out = []
    i = 0
    while i < len(text):
        c = text[i]
        if c.isascii():
            out.append(c)
            i += 1
            continue
        if c == "ー":
            out.append("-")
            i += 1
            continue
        if c == "ん":
            nxt = to_typed(text[i + 1:i + 3]) if i + 1 < len(text) else ""
            # 後ろが母音・y・n・英字か文の終わりなら nn
            out.append("nn" if not nxt or nxt[0] in "aiueoyn" or text[i + 1].isascii() else "n")
            i += 1
            continue
        if c == "っ":
            nxt = to_typed(text[i + 1:i + 3]) if i + 1 < len(text) else None
            if not nxt or not nxt[0].isalpha() or nxt[0] in "aiueon":
                out.append("xtu")
            else:
                out.append(nxt[0])
            i += 1
            continue
        if text[i:i + 2] in PAIRS:
            out.append(PAIRS[text[i:i + 2]])
            i += 2
            continue
        if c in BASE:
            out.append(BASE[c])
            i += 1
            continue
        return None
    return "".join(out)


def labelable(typed, expected):
    """正解の文の英字の並びが、打つキーの中に前から順に見つかるか（MixedInputLabels と同じ考え）"""
    position = 0
    for run in re.findall(r"[A-Za-z0-9]+", expected):
        found = typed.find(run, position)
        if found < 0:
            return False
        position = found + len(run)
    return True


def existing_keys():
    keys = set()
    for path in [os.path.join(REPO, "docs/mixed-input-eval/corpus.tsv")] + glob.glob(os.path.join(REPO, "docs/mixed-input-model/data/*.tsv")):
        with open(path, encoding="utf-8") as f:
            for line in f:
                columns = line.rstrip("\n").split("\t")
                if len(columns) == 3:
                    keys.add(columns[1])
    return keys


def main():
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    source, target = sys.argv[1], sys.argv[2]
    seen = existing_keys()
    kept, dropped = [], {}

    def drop(reason):
        dropped[reason] = dropped.get(reason, 0) + 1

    with open(source, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line.strip():
                continue
            columns = line.split("\t")
            if len(columns) != 3 or columns[0] not in ("ja", "mix", "mix,cap"):
                drop("列かタグが合わない")
                continue
            tag, reading, expected = columns
            typed = to_typed(reading.strip())
            if typed is None or not typed:
                drop("読みに直せない字がある")
                continue
            has_ascii = re.search(r"[A-Za-z]", expected) is not None
            if (tag == "ja") == has_ascii:
                drop("タグと正解の文の英字が合わない")
                continue
            if not labelable(typed, expected):
                drop("正解の英字が打つキーに見つからない")
                continue
            if typed in seen:
                drop("同じ打つキーがすでにある")
                continue
            seen.add(typed)
            kept.append(f"{tag}\t{typed}\t{expected}")
    with open(target, "a", encoding="utf-8") as f:
        for row in kept:
            f.write(row + "\n")
    ja = sum(1 for row in kept if row.startswith("ja\t"))
    ratio = f"{ja * 100 // len(kept)}%" if kept else "-"
    print(f"足した {len(kept)} 行（ja {ratio}）→ {target}")
    for reason, count in sorted(dropped.items()):
        print(f"捨てた {count} 行：{reason}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
