#!/bin/bash
# 開発用：sudo を使わずに ~/Library/Input Methods へ入れ直す。
# install.sh も同じ場所に入れるようになったので、そちらに任せる（前からの呼び方を残すため）。
set -e -o pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec "${REPO_ROOT}/install.sh" "$@"
