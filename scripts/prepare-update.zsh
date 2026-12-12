#!/bin/zsh
set -euo pipefail
fail() { print -u2 -- "$*"; exit 1; }
(( $# >= 1 && $# <= 2 )) || fail "Usage: $0 exported/Notchly.app|Notchly-VERSION.dmg [previous/Notchly.app]"
input=${1:A}
root=${0:A:h:h}
releases=${RELEASES_DIR:-$HOME/Desktop/Releases}
feed="$releases/appcast.xml"
base=https://releases.notchly.xyz/
read_info() { plutil -extract "$2" raw -o - "$1/Contents/Info.plist"; }
xml() { xmllint --nonet --xpath "$1" "$2"; }
xmllint --nonet --noout "$feed"
first='/rss/channel/item[1]'
previous=$(xml "string($first/*[local-name()='version'])" "$feed")
oldURL=$(xml "string($first/enclosure/@url)" "$feed")
[[ "$oldURL" == "${base}Notchly-"*.dmg ]] || fail "Supply the previous release DMG from the original feed."
tmp=$(mktemp -d)
cleanup() {
  for dir in "$tmp/new" "$tmp/old"; do
    if [[ -d "$dir" ]]; then
      hdiutil detach "$dir" >/dev/null || print -u2 "Check mount at $dir"
    fi
  done
  rmdir "$tmp" 2>/dev/null || true
}
trap cleanup EXIT
mount_image() {
  [[ -f "$1" ]] || fail "Missing $1"
  codesign --verify --strict "$1"
  hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$2" "$1" >/dev/null
}
if (( $# == 2 )); then
  old=${2:A}
else
  mount_image "$releases/${oldURL:t}" "$tmp/old"
  old="$tmp/old/Notchly.app"
fi
if [[ "$input" == *.dmg ]]; then
  mount_image "$input" "$tmp/new"
  xcrun stapler validate "$input"
  app="$tmp/new/Notchly.app"
else
  app="$input"
fi
for bundle in "$old" "$app"; do
  [[ "$(read_info "$bundle" CFBundleIdentifier)" == xyz.notchly.Notchly ]] || fail "Expected Notchly at $bundle"
  [[ "$(read_info "$bundle" SUFeedURL)" == "${base}appcast.xml" ]] || fail "Feed URL changed."
done
version=$(read_info "$app" CFBundleShortVersionString)
build=$(read_info "$app" CFBundleVersion)
[[ "$(read_info "$old" CFBundleVersion)" == "$previous" ]] || fail "Previous app must match feed build $previous."
[[ "$build" == <-> && "$previous" == <-> && "$build" -gt "$previous" ]] || fail "Build $build must be newer than $previous."
codesign --verify --deep --strict --verbose=2 "$old"
bins=(~/Library/Developer/Xcode/DerivedData/Notchly-*/SourcePackages/artifacts/sparkle/Sparkle/bin(N))
bin=${SPARKLE_BIN:-${bins[1]:-}}
[[ -x "$bin/generate_keys" && -x "$bin/generate_appcast" ]] || fail "Set SPARKLE_BIN to the Sparkle bin directory."
key=$("$bin/generate_keys" --account notchly -p)
[[ -n "$key" && "$key" == "$(read_info "$app" SUPublicEDKey)" && "$key" == "$(plutil -extract SUPublicEDKey raw -o - "$root/Config/Info.plist")" ]] || fail "Sparkle key mismatch."
requirement=$(codesign -d -r- "$old" 2>&1 | sed -n 's/^designated => //p')
[[ -n "$requirement" ]] || fail "Previous code signing requirement unavailable."
codesign --verify --deep --strict --verbose=2 -R="$requirement" "$app"
spctl --assess --type execute --verbose=4 "$app"
if [[ "$input" != *.dmg ]]; then
  xcrun stapler validate "$app"
  [[ "${input:t}" == Notchly.app ]] || fail "Export as Notchly.app."
fi

out=$(mktemp -d "$HOME/Desktop/Notchly-release.XXXXXX")
print "Preparing Notchly $version ($build) in $out"
if [[ "$input" == *.dmg ]]; then
  file="Notchly-$version.dmg"
  cp "$input" "$out/$file"
else
  file="Notchly-$version.zip"
  ditto -c -k --sequesterRsrc --keepParent "$app" "$out/$file"
fi
[[ ! -e "$releases/$file" ]] || fail "Release filename already exists."
staged="$out/appcast.xml"
cp "$feed" "$staged"
count=$(xml 'count(/rss/channel/item)' "$feed")
"$bin/generate_appcast" --account notchly --maximum-deltas 0 --maximum-versions "$((count+1))" \
  --download-url-prefix "$base" "$out"
xmllint --nonet --noout "$staged"
[[ "$(xml 'count(/rss/channel/item)' "$staged")" == "$((count+1))" &&
   "$(xml "string($first/*[local-name()='version'])" "$staged")" == "$build" &&
   "$(xml "string($first/enclosure/@url)" "$staged")" == "$base$file" &&
   "$(xml "string($first/enclosure/@length)" "$staged")" == "$(stat -f%z "$out/$file")" ]] || fail "Unexpected staging feed. Do not publish."
sig=$(xml "string($first/enclosure/@*[local-name()='edSignature'])" "$staged")
[[ -n "$sig" ]] || fail "Missing Sparkle signature."
"$bin/sign_update" --account notchly --verify "$out/$file" "$sig"
print "Staging only. Test the upgrade before publishing $file and then appcast.xml."
