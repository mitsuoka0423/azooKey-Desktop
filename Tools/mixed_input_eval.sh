#!/bin/bash
# 混在入力の答え合わせを回し、指標を JSON に書き出す（改善サイクルで使う。docs/mixed-input-eval/cycle.md）
#
#   Tools/mixed_input_eval.sh <書き出す JSON> [--all]
#
# --all を付けると Core の全テストを回す（付けなければ答え合わせだけ）。
# JSON には、例文ごとの結果と、テストが通ったか（testsPassed）を書く。報告の Markdown は同じ名前の .md に書く。
set -u -o pipefail

if [ "$#" -lt 1 ]; then
    echo "使い方：$0 <書き出す JSON> [--all]" >&2
    exit 2
fi
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPORT="${OUT%.json}.md"
# macOS の bash 3.2 では、set -u で空の配列を "${FILTER[@]}" と書くと unbound になるので、使うときは ${FILTER[@]+…} で書く
FILTER=(--filter MixedInputEvaluationTests)
if [ "${2:-}" = "--all" ]; then
    FILTER=()
fi

cd "${REPO_ROOT}"
rm -f "${OUT}"
LOG="${OUT%.json}.log"
MIXED_INPUT_EVAL_JSON="${OUT}" MIXED_INPUT_EVAL_REPORT="${REPORT}" \
    swift test --package-path Core ${FILTER[@]+"${FILTER[@]}"} > "${LOG}" 2>&1
STATUS=$?

if [ ! -f "${OUT}" ]; then
    echo "答え合わせの JSON ができなかった（ビルドに失敗したかもしれない）。ログ：${LOG}" >&2
    grep -E "error:|✘" "${LOG}" | head -20 >&2
    exit 1
fi
python3 -I - "${OUT}" "${STATUS}" <<'PY'
import json, sys
path, status = sys.argv[1], int(sys.argv[2])
data = json.load(open(path))
data["testsPassed"] = status == 0
json.dump(data, open(path, "w"), ensure_ascii=False, indent=2, sort_keys=True)
PY
grep -E "✘|Test run with" "${LOG}" | tail -5
echo "指標：${OUT}　報告：${REPORT}　ログ：${LOG}"
exit "${STATUS}"
