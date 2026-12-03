#!/bin/bash
# ビルドして ~/Library/Input Methods/azooKeyMac.app に入れ直す。sudo は使わない
set -xe -o pipefail

IGNORE_LINT=false
DRY_RUN=false
NO_PKILL=false
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Parse command-line options
while [[ "$#" -gt 0 ]]; do
    case $1 in
        --ignore-lint) IGNORE_LINT=true ;;
        --dry-run) DRY_RUN=true ;;
        --no-pkill) NO_PKILL=true ;;
        *) echo "Unknown parameter passed: $1"; exit 1 ;;
    esac
    shift
done

# どのディレクトリから実行しても動くように、リポジトリの直下で動かす
cd "${REPO_ROOT}"

# ホームの ~/Library/Input Methods に入れる（sudo は要らない。リリース版の .pkg と同じ場所）
USER_IM_DIR="${HOME}/Library/Input Methods"
APP_NAME="azooKeyMac.app"
SERVICE_NAME="dev.mitsuoka0423.inputmethod.azooKeyMac.ConverterServer"

# /Library/Input Methods に同じアプリが残っていると、どちらが使われるか定まらない
if [ -e "/Library/Input Methods/${APP_NAME}" ]; then
    echo "/Library/Input Methods/${APP_NAME} が残っています。先に次を実行してください：" >&2
    echo "  sudo rm -rf '/Library/Input Methods/${APP_NAME}'" >&2
    if [ "$DRY_RUN" = false ]; then
        exit 1
    fi
fi

# XPC 版の旧変換プロセスの LaunchAgent が /Library に残っていたら、sudo で片付けるよう伝える
if [ -e "/Library/LaunchAgents/${SERVICE_NAME}.plist" ]; then
    echo "古い変換サーバーの設定が /Library/LaunchAgents に残っています。次で片付けてください：" >&2
    echo "  sudo ${REPO_ROOT}/Tools/remove_converter_server_launch_agent.sh" >&2
fi

if [ "$IGNORE_LINT" = false ]; then
    if command -v swiftlint &> /dev/null
    then
        # Fix auto-fixable errors
        swiftlint --fix --format
        # Check other errors
        swiftlint --quiet --strict
    else
        echo "swiftlint could not be found. Please rerun the script as \`./install.sh --ignore-lint\`."
        echo "For contributing azooKey on macOS, we strongly recommend you to install swiftlint"
        echo "To install swiftlint, run \`brew install swiftlint\`"
        exit 1
    fi
else
    echo "Skipping swiftlint checks due to --ignore-lint option."
fi


# Check if xcpretty is installed
if command -v xcpretty &> /dev/null
then
    xcodebuild -project azooKeyMac.xcodeproj -scheme azooKeyMac clean archive -archivePath build/archive.xcarchive | xcpretty
else
    echo "xcpretty could not be found. Proceeding without xcpretty."
    xcodebuild -project azooKeyMac.xcodeproj -scheme azooKeyMac clean archive -archivePath build/archive.xcarchive
fi

if [ "$DRY_RUN" = true ]; then
    echo "DRY RUN: Would execute the following commands:"
    echo "  launchctl bootout gui/$(id -u)/${SERVICE_NAME} || true"
    echo "  rm -f ~/Library/LaunchAgents/${SERVICE_NAME}.plist"
    echo "  rsync -a --delete build/archive.xcarchive/Products/Applications/${APP_NAME}/ '${USER_IM_DIR}/${APP_NAME}/'"
    if [ "$NO_PKILL" = false ]; then
        echo "  pkill -x azooKeyMac || true"
    fi
    echo "  swift ${REPO_ROOT}/Tools/register_input_source.swift '${USER_IM_DIR}/${APP_NAME}'"
    echo "Build completed successfully. Use without --dry-run to actually install."
else
    # ログイン中のユーザーの旧変換プロセスを止める（sudo は要らない）
    launchctl bootout "gui/$(id -u)/${SERVICE_NAME}" >/dev/null 2>&1 || true
    rm -f "${HOME}/Library/LaunchAgents/${SERVICE_NAME}.plist"
    # アプリを消して置き直すと OS の入力ソースの登録が外れるので、場所はそのままで中身だけ入れ替える
    mkdir -p "${USER_IM_DIR}/${APP_NAME}"
    rsync -a --delete "build/archive.xcarchive/Products/Applications/${APP_NAME}/" "${USER_IM_DIR}/${APP_NAME}/"
    if [ "$NO_PKILL" = false ]; then
        pkill -x azooKeyMac || true
    fi
    swift "${REPO_ROOT}/Tools/register_input_source.swift" "${USER_IM_DIR}/${APP_NAME}"
fi
