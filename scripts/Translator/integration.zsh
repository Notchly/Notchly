#!/bin/zsh
# Real GGUF and engine, isolated temporary install and named pasteboards.
set -euo pipefail
if [[ $# != 2 || ! -f "$1" || ! -d "$2/llama.framework" ]]; then
    print -u2 "Usage: $0 model.gguf /path/to/llama.xcframework/macos-arm64_x86_64"
    exit 2
fi
if [[ $(uname -m) != arm64 ]]; then
    print -u2 "Run natively on Apple Silicon."
    exit 1
fi
model=${1:A}
frameworks=${2:A}
cd "${0:A:h}/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun swiftc -O -module-cache-path "$work/cache" -default-isolation MainActor -target arm64-apple-macosx14.6 \
    -F "$frameworks" -Xlinker -rpath -Xlinker "$frameworks" -framework llama \
    Notchly/Translator/{ModelStore,ModelDownload,TranslationTypes,LlamaEngine,TranslationManager,TranslationServiceProvider}.swift \
    Notchly/Translator/TranslationSelection.swift Notchly/App/{AutomaticTranslationController,SelectionTranslationPopup}.swift \
    Notchly/Helpers/{ClipboardPaste,ClipboardPrivacy,isScreenLocked}.swift scripts/Translator/Integration.swift -o "$work/integration"
run=$(uuidgen)
"$work/integration" "$run" install "$model"
"$work/integration" "$run" relaunch
