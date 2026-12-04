#!/usr/bin/env python3
"""入力記録から、英単語の自動判定を実際に打ったもので測る例文を作る（docs/mixed-input-model/plan.md の「実際に打ったもので測る」）

    python3 -I Tools/mixed_input_journal_to_tsv.py <入力記録のフォルダ> <書き出す .tsv>

入力記録（設定「入力記録を残す」）の conversion.jsonl・conversion.old.jsonl から、打ったキー（typed）が残っている
まとめての確定を取り出し、答え合わせと同じ「タグ<TAB>打つキー<TAB>正解の文」にする。正解の文は確定した表記。
- 確定した表記の英字の並びが、打ったキーの中に前から順に見つからない行は捨てる（印を作れない）
- 同じ打つキーは 1 行だけにする（あとから確定したほうを使う。直して確定し直したものを正解にする）

自分が打った文なので、書き出したファイルはリポジトリに入れない（.local/ の下に置く）。
確定した表記は、英単語の自動判定を間違えたまま確定したものも含む。測る前に目で確かめる。
"""
import json
import os
import re
import sys


def labelable(typed, expected):
    position = 0
    for run in re.findall(r"[A-Za-z0-9]+", expected):
        found = typed.find(run, position)
        if found < 0:
            return False
        position = found + len(run)
    return True


def main():
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    directory, target = sys.argv[1], sys.argv[2]
    rows = {}
    skipped = 0
    for name in ("conversion.old.jsonl", "conversion.jsonl"):
        path = os.path.join(directory, name)
        if not os.path.exists(path):
            continue
        with open(path, encoding="utf-8") as f:
            for line in f:
                try:
                    entry = json.loads(line)
                except json.JSONDecodeError:
                    continue
                typed, text = entry.get("typed"), entry.get("text", "")
                if entry.get("commit") != "whole" or not typed or "\t" in typed + text or "\n" in typed + text:
                    continue
                if not labelable(typed, text):
                    skipped += 1
                    continue
                tag = "ja" if not re.search(r"[A-Za-z]", text) else ("mix,cap" if re.search(r"[A-Z]", text) else "mix")
                rows[typed] = (tag, typed, text)
    os.makedirs(os.path.dirname(os.path.abspath(target)), exist_ok=True)
    with open(target, "w", encoding="utf-8") as f:
        for row in rows.values():
            f.write("\t".join(row) + "\n")
    mix = sum(1 for row in rows.values() if row[0] != "ja")
    print(f"{len(rows)} 文（英字を含む文 {mix}）→ {target}。印を作れずに捨てた {skipped} 文")
    return 0


if __name__ == "__main__":
    sys.exit(main())
