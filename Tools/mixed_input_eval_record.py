#!/usr/bin/env python3
"""改善サイクルの経過を docs/mixed-input-eval/progress.json に記録する（経過を見るページの元データ）

    python3 -I Tools/mixed_input_eval_record.py --cycle N --json <Tools/mixed_input_eval.sh の JSON> \
        --verdict 合格 --picked "選んだ外れ" [--commit <sha>] [--minutes 4.5] [--tokens 90000] [--lines 669] [--at 2026-12-03T17:48]

同じ回の行があれば置き換える。--lines を省くと、今の MixedInputDetector.swift の行数を数える。
"""
import argparse
import datetime
import json
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROGRESS = os.path.join(ROOT, "docs/mixed-input-eval/progress.json")
DETECTOR = os.path.join(ROOT, "Core/Sources/Core/LiveConversionPanel/MixedInputDetector.swift")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cycle", type=int, required=True)
    parser.add_argument("--json", required=True)
    parser.add_argument("--verdict", required=True)
    parser.add_argument("--picked", default="")
    parser.add_argument("--commit", default="")
    parser.add_argument("--minutes", type=float)
    parser.add_argument("--tokens", type=int)
    parser.add_argument("--lines", type=int)
    parser.add_argument("--at")
    parser.add_argument("--before", help="この回の前の JSON。あれば、この回で正解と一致するようになった文を fixes.json に書き足す")
    args = parser.parse_args()

    cases = json.load(open(args.json))["cases"]
    ja = [c for c in cases if "ja" in c["tags"]]
    holdout = [c for c in cases if "holdout" in c["tags"]]
    training = [c for c in cases if "holdout" not in c["tags"]]
    lines = args.lines if args.lines is not None else sum(1 for _ in open(DETECTOR))
    row = {
        "cycle": args.cycle,
        "at": args.at or datetime.datetime.now().strftime("%Y-%m-%dT%H:%M"),
        "verdict": args.verdict,
        "picked": args.picked,
        "commit": args.commit,
        "sentences": len(cases),
        "exact": sum(c["exact"] for c in cases),
        "ascii": sum(c["ascii"] for c in cases),
        "exactRate": round(sum(c["exact"] for c in cases) / len(cases) * 100, 1),
        "asciiRate": round(sum(c["ascii"] for c in cases) / len(cases) * 100, 1),
        "jaSentences": len(ja),
        "jaFalseEnglish": sum(c["falseEnglish"] for c in ja),
        "trainingSentences": len(training),
        "trainingExact": sum(c["exact"] for c in training),
        "holdoutSentences": len(holdout),
        "holdoutExact": sum(c["exact"] for c in holdout),
        "holdoutAscii": sum(c["ascii"] for c in holdout),
        "holdoutAsciiRate": round(sum(c["ascii"] for c in holdout) / len(holdout) * 100, 1) if holdout else None,
        "fixed": sum("fixed" in c["tags"] for c in cases),
        "detectorLines": lines,
        "minutes": args.minutes,
        "tokens": args.tokens,
    }
    rows = json.load(open(PROGRESS)) if os.path.exists(PROGRESS) else []
    rows = [r for r in rows if r["cycle"] != args.cycle] + [row]
    rows.sort(key=lambda r: r["cycle"])
    with open(PROGRESS, "w") as f:
        json.dump(rows, f, ensure_ascii=False, indent=2)
        f.write("\n")
    # この回で直った文（前は正解と一致せず、後は一致した文）
    if args.before:
        fixes_path = os.path.join(ROOT, "docs/mixed-input-eval/fixes.json")
        fixes = json.load(open(fixes_path)) if os.path.exists(fixes_path) else []
        fixes = [f for f in fixes if f["cycle"] != args.cycle]
        before = {(c["typed"], c["expected"]): c for c in json.load(open(args.before))["cases"]}
        for c in cases:
            b = before.get((c["typed"], c["expected"]))
            if b and not b["exact"] and c["exact"]:
                fixes.append({
                    "cycle": args.cycle, "line": c["line"], "tags": ",".join(c["tags"]), "typed": c["typed"],
                    "expected": c["expected"], "beforeOutput": b["output"], "holdout": "holdout" in c["tags"],
                })
        fixes.sort(key=lambda f: (f["cycle"], f["line"]))
        with open(fixes_path, "w") as f:
            json.dump(fixes, f, ensure_ascii=False, indent=2)
            f.write("\n")
    # 最新の例文ごとの結果（ページの「今の外れ」の表に使う）
    latest = [{k: c[k] for k in ("line", "typed", "expected", "output", "exact", "ascii")} | {"tags": ",".join(c["tags"])} for c in cases]
    with open(os.path.join(ROOT, "docs/mixed-input-eval/latest-cases.json"), "w") as f:
        json.dump(latest, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print(json.dumps(row, ensure_ascii=False))


if __name__ == "__main__":
    main()
