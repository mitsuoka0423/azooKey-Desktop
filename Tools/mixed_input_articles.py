#!/usr/bin/env python3
"""技術記事の文から、英単語の自動判定の学習データを作る（docs/mixed-input-model/plan.md の「記事から作るデータ」）

    # 記事を集める（Qiita の API。トークンなしだと 1 時間に 60 回まで。QIITA_TOKEN があれば使う）
    python3 -I Tools/mixed_input_articles.py fetch <置き場所> <ページ数（1 ページ 100 本）>
    # 読みを付けて学習データにする（Sudachi が要る。下の「準備」）
    # カタカナ語を英語の綴りに入れ替えた文を作る（マージする → mergeする）
    <Sudachi を入れた python> -I Tools/mixed_input_articles.py swap <置き場所> [作る数（既定 20000）] [語ごとに入れ替える確からしさ（既定 0.6）]
    <Sudachi を入れた python> -I Tools/mixed_input_articles.py build <置き場所> [日本語だけの文を英字を含む文の何倍まで入れるか（既定 1）] [--lowercase]

--lowercase を付けると、英字を含む文は、小文字だけの英単語（2 文字以上）を含む文だけを使う。記事の英字は 9 割が略語や固有名詞
（AI・API・GitHub）で、普通の語はカタカナで書かれやすい。打つ人が小文字で打つ普通の語（token・merge）の例を増やすため

記事の文は書いた人に著作権があるので、リポジトリには入れない。置き場所は .local/ の下（.gitignore 済み）にし、
できた学習データ（<置き場所>/articles.tsv）も手元だけで使う。

文の取り出し方：
- コードブロック・表・画像は除き、本文を「。」「、」「！」「？」と改行で区切る
- 英字と日本語のあいだの空白は除く（打つときは入れない）
- 6〜30 文字で、かな・漢字・英字・空白だけからなる文を使う。インラインコード・URL・リンクを含む文は捨てる
- 英字は、小文字 2 字以上から始まって途中に大文字がある語（useState などの識別子。iCloud・iOS・eBay・macOS は残す）や
  16 文字以上の語を含む文を捨てる
読み：
- Sudachi で読みを付ける。英字と空白はそのまま残す（英字を含む語は、英字とそれ以外に分けてから読む）
- 読みを打つキーに直す処理は Tools/mixed_input_data_add.py と同じ
- 正解の文はもとの文。英字の部分が E、残りが J になる
- 答え合わせの例文・AI に書かせたデータと同じ打つキーの文は捨てる

準備（一度だけ）：
    python3 -m venv .local/sudachi && .local/sudachi/bin/pip install sudachipy sudachidict_core
"""
import glob
import importlib.util
import json
import os
import random
import re
import sys
import time
import unicodedata
import urllib.error
import urllib.request

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

spec = importlib.util.spec_from_file_location("mixed_input_data_add", os.path.join(REPO, "Tools/mixed_input_data_add.py"))
data_add = importlib.util.module_from_spec(spec)
spec.loader.exec_module(data_add)

SENTENCE = re.compile(r"^[ぁ-んァ-ヶー一-龠々A-Za-z ]+$")
ASCII = re.compile(r"[A-Za-z ]+")


def fetch(place, pages):
    os.makedirs(os.path.join(place, "raw"), exist_ok=True)
    token = os.environ.get("QIITA_TOKEN")
    for page in range(1, pages + 1):
        path = os.path.join(place, "raw", f"qiita-{page:03}.json")
        if os.path.exists(path):
            continue
        request = urllib.request.Request(f"https://qiita.com/api/v2/items?page={page}&per_page=100",
                                         headers={"User-Agent": "mixed-input-articles"})
        if token:
            request.add_header("Authorization", f"Bearer {token}")
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                body = response.read()
                remaining = response.headers.get("Rate-Remaining")
        except urllib.error.HTTPError as error:
            print(f"{page} ページ目で止まった（{error.code}）。時間をおいて同じコマンドを回すと続きから取る", file=sys.stderr)
            return 1
        with open(path, "wb") as f:
            f.write(body)
        print(f"{page} / {pages} ページ（残りの回数 {remaining}）", file=sys.stderr)
        time.sleep(1)
    return 0


def sentences(markdown):
    body = unicodedata.normalize("NFKC", markdown)
    body = re.sub(r"```.*?```|~~~.*?~~~", "\n", body, flags=re.S)
    for line in body.split("\n"):
        if line.lstrip().startswith("|"):
            continue  # 表
        line = re.sub(r"^\s*(#+|>+|[-*+]|\d+\.)\s*", "", line)
        line = line.replace("**", "").replace("__", "")
        for s in re.split(r"[。、!?]", line):
            s = s.strip()
            # 記事は英字の前後に空白を入れて書くことが多いが、打つときは入れないので除く
            s = re.sub(r"(?<=[^\x00-\x7f]) +| +(?=[^\x00-\x7f])", "", s)
            if not (6 <= len(s) <= 30) or not SENTENCE.match(s) or "  " in s:
                continue
            if re.search(r"(?<![A-Za-z])(?!macOS)[a-z]{2,}[A-Z]|[A-Za-z]{16,}", s):
                continue
            yield s


def reading(tokenizer, text):
    out = []
    for m in tokenizer.tokenize(text):
        surface = m.surface()
        if ASCII.fullmatch(surface):
            out.append(surface)
        elif re.search(r"[A-Za-z]", surface):
            # 英字を含む語（生成AI など）は、英字とそれ以外に分けて読む
            for chunk in re.split(r"([A-Za-z ]+)", surface):
                if chunk:
                    out.append(chunk if ASCII.fullmatch(chunk) else reading(tokenizer, chunk))
        else:
            out.append(m.reading_form() or surface)
    return "".join(out)


def existing_keys():
    keys = set()
    for path in [os.path.join(REPO, "docs/mixed-input-eval/corpus.tsv")] + glob.glob(os.path.join(REPO, "docs/mixed-input-model/data/*.tsv")):
        with open(path, encoding="utf-8") as f:
            for line in f:
                columns = line.rstrip("\n").split("\t")
                if len(columns) == 3:
                    keys.add(columns[1])
    return keys


def build(place, ja_ratio, lowercase):
    from sudachipy import Dictionary
    tokenizer = Dictionary().create()
    seen = existing_keys()
    mix, ja = [], []
    dropped = {}
    texts = set()
    for path in sorted(glob.glob(os.path.join(place, "raw", "*.json"))):
        with open(path, encoding="utf-8") as f:
            items = json.load(f)
        for item in items:
            for s in sentences(item.get("body", "")):
                if s in texts:
                    continue
                texts.add(s)
                typed = data_add.to_typed(reading(tokenizer, s))
                if not typed:
                    dropped["読みに直せない字がある"] = dropped.get("読みに直せない字がある", 0) + 1
                    continue
                if not data_add.labelable(typed, s):
                    dropped["英字が打つキーに見つからない"] = dropped.get("英字が打つキーに見つからない", 0) + 1
                    continue
                if typed in seen:
                    dropped["同じ打つキーがすでにある"] = dropped.get("同じ打つキーがすでにある", 0) + 1
                    continue
                seen.add(typed)
                if re.search(r"[A-Za-z]", s):
                    if lowercase and not re.search(r"(?<![A-Za-z])[a-z]{2,}(?![A-Za-z])", s):
                        continue
                    mix.append(("mix,cap" if re.search(r"[A-Z]", s) else "mix", typed, s))
                else:
                    ja.append(("ja", typed, s))
    random.seed(0)
    random.shuffle(ja)
    ja = ja[:int(len(mix) * ja_ratio)]
    rows = mix + ja
    rows.sort(key=lambda row: row[1])
    target = os.path.join(place, "articles-lowercase.tsv" if lowercase else "articles.tsv")
    with open(target, "w", encoding="utf-8") as f:
        for row in rows:
            f.write("\t".join(row) + "\n")
    print(f"英字を含む文 {len(mix)}・日本語だけの文 {len(ja)} → {target}")
    for reason, count in sorted(dropped.items()):
        print(f"捨てた {count} 文：{reason}")
    return 0


def katakana_dictionary(tokenizer, place):
    """カタカナ語から英語の綴りへの対応を作る。英語の綴りは、学習データ（AI のデータ・記事）の英字を含む文に
    小文字で出てくる語。カタカナは Sudachi の辞書の読みと、<置き場所>/missing-katakana.tsv（辞書にない語。英単語<TAB>カタカナ）。
    同じカタカナに英語が複数あるとき（ライト＝light・right・write）は、学習データに多く出るほうにする"""
    counts = {}
    paths = glob.glob(os.path.join(REPO, "docs/mixed-input-model/data/*.tsv")) + glob.glob(os.path.join(place, "articles*.tsv"))
    for path in paths:
        with open(path, encoding="utf-8") as f:
            for line in f:
                columns = line.rstrip("\n").split("\t")
                if len(columns) == 3 and columns[0] != "ja":
                    for word in re.findall(r"(?<![A-Za-z])[a-z]{2,}(?![A-Za-z])", columns[2]):
                        counts[word] = counts.get(word, 0) + 1
    katakana = re.compile(r"^[ァ-ヶー]{2,}$")
    pairs = []
    for word in counts:
        tokens = list(tokenizer.tokenize(word))
        if len(tokens) == 1 and katakana.match(tokens[0].reading_form()):
            pairs.append((tokens[0].reading_form(), word))
    extra = os.path.join(place, "missing-katakana.tsv")
    if os.path.exists(extra):
        with open(extra, encoding="utf-8") as f:
            for line in f:
                columns = line.strip().split("\t")
                if len(columns) == 2 and re.fullmatch(r"[a-z]+", columns[0]) and katakana.match(columns[1]):
                    pairs.append((columns[1], columns[0]))
    best = {}
    for kana, word in pairs:
        if kana not in best or counts.get(word, 0) > counts.get(best[kana], 0):
            best[kana] = word
    return best


def swap(place, limit, rate):
    """日本語だけの文のカタカナ語を、英語の綴りに入れ替えた文を作る（マージする → mergeする）。
    記事の英字は略語や固有名詞が多く、普通の語はカタカナで書かれやすいので、打つ人が小文字で打つ普通の語の例を作る。
    入れ替える語は 1 つずつ rate の確からしさで選び、少なくとも 1 つは入れ替える。続けて入れ替えた語のあいだには空白を入れる
    （英単語どうしは Shift+Space で区切って打つ）。入れ替える前の文も日本語だけの文として残す（カタカナで打った例との対にする）"""
    from sudachipy import Dictionary
    tokenizer = Dictionary().create()
    dictionary = katakana_dictionary(tokenizer, place)
    print(f"カタカナ語と英語の綴りの対応 {len(dictionary)} 語", file=sys.stderr)
    seen = existing_keys()
    for path in glob.glob(os.path.join(place, "articles*.tsv")):
        with open(path, encoding="utf-8") as f:
            seen.update(line.split("\t")[1] for line in f if line.count("\t") == 2)
    random.seed(0)
    mix, ja = [], []
    texts = set()
    for path in sorted(glob.glob(os.path.join(place, "raw", "*.json"))):
        with open(path, encoding="utf-8") as f:
            items = json.load(f)
        for item in items:
            for s in sentences(item.get("body", "")):
                if s in texts or re.search(r"[A-Za-z]", s):
                    continue
                texts.add(s)
                tokens = list(tokenizer.tokenize(s))
                spots = [i for i, m in enumerate(tokens) if (m.normalized_form() in dictionary or m.surface() in dictionary)]
                if not spots:
                    continue
                chosen = {i for i in spots if random.random() < rate} or {random.choice(spots)}
                expected, read = [], []
                for i, m in enumerate(tokens):
                    if i in chosen:
                        word = dictionary.get(m.surface()) or dictionary[m.normalized_form()]
                        piece = (" " if i - 1 in chosen else "") + word
                        expected.append(piece)
                        read.append(piece)
                    else:
                        expected.append(m.surface())
                        read.append(m.reading_form() or m.surface())
                typed = data_add.to_typed("".join(read))
                original = data_add.to_typed("".join(m.reading_form() or m.surface() for m in tokens))
                text = "".join(expected)
                if not typed or not original or typed in seen or not data_add.labelable(typed, text):
                    continue
                seen.add(typed)
                mix.append(("mix", typed, text))
                if original not in seen:
                    seen.add(original)
                    ja.append(("ja", original, s))
                if len(mix) >= limit:
                    break
            if len(mix) >= limit:
                break
        if len(mix) >= limit:
            break
    target = os.path.join(place, "swapped.tsv")
    with open(target, "w", encoding="utf-8") as f:
        for row in sorted(mix + ja, key=lambda row: row[1]):
            f.write("\t".join(row) + "\n")
    print(f"入れ替えた文 {len(mix)}・もとの文 {len(ja)} → {target}")
    return 0


def main():
    if len(sys.argv) < 3 or sys.argv[1] not in ("fetch", "build", "swap"):
        print(__doc__, file=sys.stderr)
        return 2
    if sys.argv[1] == "fetch":
        return fetch(sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 10)
    if sys.argv[1] == "swap":
        return swap(sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 20000, float(sys.argv[4]) if len(sys.argv) > 4 else 0.6)
    rest = [a for a in sys.argv[3:] if a != "--lowercase"]
    return build(sys.argv[2], float(rest[0]) if rest else 1.0, "--lowercase" in sys.argv[3:])


if __name__ == "__main__":
    sys.exit(main())
