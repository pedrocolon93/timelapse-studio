#!/bin/zsh
# Makes App/Generated/Assets.xcassets with the app icon from make-icon.swift, for the Xcode project.
set -e
cd "${0:A:h}/.."
OUT=App/Generated/Assets.xcassets
ICONS="$OUT/AppIcon.appiconset"
rm -rf "$OUT"; mkdir -p "$ICONS"
swift scripts/make-icon.swift "$ICONS"
print '{ "info" : { "author" : "xcode", "version" : 1 } }' > "$OUT/Contents.json"
entries=()
for size in 16 32 128 256 512; do
  entries+=("{ \"filename\" : \"icon_${size}x${size}.png\", \"idiom\" : \"mac\", \"scale\" : \"1x\", \"size\" : \"${size}x${size}\" }")
  entries+=("{ \"filename\" : \"icon_${size}x${size}@2x.png\", \"idiom\" : \"mac\", \"scale\" : \"2x\", \"size\" : \"${size}x${size}\" }")
done
print "{ \"images\" : [\n  ${(j:,\n  :)entries}\n], \"info\" : { \"author\" : \"xcode\", \"version\" : 1 } }" > "$ICONS/Contents.json"
