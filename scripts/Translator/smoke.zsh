#!/bin/zsh
# Operates on existing files only. Point the second argument at the SwiftPM
# macOS slice directory which contains llama.framework.
set -euo pipefail
if [[ $# -lt 2 || $# -gt 3 || ! -d "$2/llama.framework" || ! -f "$1" ]]; then
    print -u2 "Usage: $0 model.gguf /path/to/llama.xcframework/macos-arm64_x86_64 [--benchmark|--quality]"
    exit 2
fi
if [[ $(uname -m) != arm64 ]]; then
    print -u2 "Run natively on Apple Silicon."
    exit 1
fi

model=${1:A}
frameworks=${2:A}
if [[ $(stat -f %z "$model") != 1348432160 || $(shasum -a 256 "$model" | cut -d ' ' -f 1) != bae6e591103654ff43ef0de7d1492f6e6df1f955505f6bb2cc52e86fc399a942 ]]; then
    print -u2 "Expected the verified Hy-MT3 1.8B Q4_K_M file."
    exit 1
fi

cd "${0:A:h}/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun swiftc -O -module-cache-path "$work/cache" -default-isolation MainActor -target arm64-apple-macosx14.6 \
    -F "$frameworks" -Xlinker -rpath -Xlinker "$frameworks" -framework llama \
    Notchly/Translator/{TranslationTypes,LlamaEngine}.swift \
    scripts/Translator/{Smoke,Fixtures}.swift -o "$work/smoke"
"$work/smoke" "$model" "${@:3}"
