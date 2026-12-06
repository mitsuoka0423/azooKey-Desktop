#!/usr/bin/env python3
"""改善サイクルの合否を決める（docs/mixed-input-eval/cycle.md の 3. の 7.）

    python3 -I Tools/mixed_input_eval_compare.py <前の JSON> <後の JSON>

どちらも Tools/mixed_input_eval.sh で書き出したもの。後の JSON は --all（Core の全テスト）で作る。
合格なら終了コード 0、不合格なら 1。新しく正解と一致した行（fixed を足す行）も出す。
"""
import json
import sys


def load(path):
    with open(path) as f:
        return json.load(f)


def key(case):
    return (case["typed"], case["expected"])


def summary(cases):
    holdout = [c for c in cases if "holdout" in c["tags"]]
    training = [c for c in cases if "holdout" not in c["tags"]]
    return {
        "完全一致": sum(c["exact"] for c in cases),
        "英字一致": sum(c["ascii"] for c in cases),
        "日本語の文を英語と誤った": sum(c["falseEnglish"] for c in cases),
        "直す材料の完全一致": sum(c["exact"] for c in training),
        "直す材料の英字一致": sum(c["ascii"] for c in training),
        "holdout の完全一致": sum(c["exact"] for c in holdout),
        "holdout の英字一致": sum(c["ascii"] for c in holdout),
        "文の数": len(cases),
    }


def main():
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    before, after = load(sys.argv[1]), load(sys.argv[2])
    reasons = []

    before_cases = {key(c): c for c in before["cases"]}
    after_cases = {key(c): c for c in after["cases"]}
    if set(before_cases) != set(after_cases):
        reasons.append("前と後で例文が違う（例文は、測る前に足してコミットしておく）")
    if not after.get("testsPassed", False):
        reasons.append("Core のテストが通っていない（fixed の文が崩れたときもここで落ちる）。--all で測ったか確かめる")

    broken = [after_cases[k] for k, c in before_cases.items() if k in after_cases and c["exact"] and not after_cases[k]["exact"]]
    broken += [after_cases[k] for k, c in before_cases.items() if k in after_cases and c["ascii"] and not after_cases[k]["ascii"]]
    for c in {id(c): c for c in broken}.values():
        reasons.append(f"前は合っていた文が崩れた（{c['line']} 行目）：{c['typed']} → {c['output']}（正解：{c['expected']}）")

    b, a = summary(before["cases"]), summary(after["cases"])
    if a["日本語の文を英語と誤った"] > b["日本語の文を英語と誤った"]:
        reasons.append("日本語の文を英語と誤った数が増えた")
    if a["holdout の英字一致"] < b["holdout の英字一致"] or a["holdout の完全一致"] < b["holdout の完全一致"]:
        reasons.append("holdout の成績が下がった")
    if a["直す材料の完全一致"] <= b["直す材料の完全一致"] and a["直す材料の英字一致"] <= b["直す材料の英字一致"]:
        reasons.append("直す材料の成績が上がっていない")

    print("| 指標 | 前 | 後 |")
    print("| --- | --- | --- |")
    for name in b:
        print(f"| {name} | {b[name]} | {a[name]} |")
    newly = sorted(c["line"] for k, c in after_cases.items() if c["exact"] and k in before_cases and not before_cases[k]["exact"])
    print(f"新しく正解と一致した行（fixed を足す）：{', '.join(map(str, newly)) or 'なし'}")
    if reasons:
        print("不合格：")
        for reason in reasons:
            print(f"- {reason}")
        return 1
    print("合格")
    return 0


if __name__ == "__main__":
    sys.exit(main())
