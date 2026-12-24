#!/bin/zsh
# Builds dist/Garabato.app for Apple silicon and Intel, and dist/Garabato.dmg to take to another Mac.
#
#   scripts/build.sh           app and disk image
#   scripts/build.sh app       only the app
#
# With an Apple Developer account the app can also be signed and notarized, so other Macs open it without asking:
#   SIGN_ID="Developer ID Application: …" NOTARY_PROFILE=<notarytool keychain profile> scripts/build.sh
set -euo pipefail
cd "${0:A:h}/.."
app=dist/Garabato.app

print "Compiling for Apple silicon and Intel…"
build() { swift build -c release --product Garabato --arch $1 --scratch-path .build/$1 "${@:2}"; }
mkdir -p .build dist
build arm64 > .build/arm64.log 2>&1 & arm=$!
build x86_64 > .build/x86_64.log 2>&1 & intel=$!
failed=0
wait $arm || failed=1
wait $intel || failed=1
binaries=()
for arch in arm64 x86_64; do
  grep -E "error:|warning:" .build/$arch.log | sort -u || true
  binaries+=("$(build $arch --show-bin-path)/Garabato")
done
(( failed == 0 )) && [[ -f $binaries[1] && -f $binaries[2] ]] || { print -u2 "The build failed, see .build/arm64.log and .build/x86_64.log"; exit 1; }

rm -rf $app
mkdir -p $app/Contents/MacOS $app/Contents/Resources
lipo -create $binaries -output $app/Contents/MacOS/Garabato
strip -x $app/Contents/MacOS/Garabato
cp packaging/Info.plist $app/Contents/
cp packaging/Garabato.icns $app/Contents/Resources/
cp -R packaging/en.lproj packaging/es.lproj $app/Contents/Resources/
print -n "APPL????" > $app/Contents/PkgInfo
plutil -lint -s $app/Contents/Info.plist $app/Contents/Resources/*.lproj/*.strings

if [[ -n "${SIGN_ID:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" $app
else
  codesign --force --sign - $app
fi
codesign --verify --strict $app
print "Built $app ($(du -sh $app | cut -f1 | tr -d ' '), $(lipo -archs $app/Contents/MacOS/Garabato))"
[[ "${1:-}" == app ]] && exit 0

print "Making the disk image…"
work=$(mktemp -d)
[[ -e /Volumes/Garabato ]] && { print -u2 "Eject the disk called Garabato first."; exit 1; }
hdiutil create -quiet -size 24m -fs HFS+ -volname Garabato -type UDIF $work/draft.dmg
hdiutil attach -quiet -nobrowse -noautoopen $work/draft.dmg
trap 'hdiutil detach -quiet -force /Volumes/Garabato 2>/dev/null || true; rm -rf $work' EXIT
cp -R $app /Volumes/Garabato/
ln -s /Applications /Volumes/Garabato/Applications
cp packaging/Help.pdf "/Volumes/Garabato/Ayuda - Help.pdf"
swift scripts/disk_image.swift /Volumes/Garabato Garabato.app Applications "Ayuda - Help.pdf"
# The disk shows the app's icon too.
cp packaging/Garabato.icns /Volumes/Garabato/.VolumeIcon.icns
xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 /Volumes/Garabato
rm -rf /Volumes/Garabato/.fseventsd /Volumes/Garabato/.Trashes
sync
hdiutil detach -quiet /Volumes/Garabato
rm -f dist/Garabato.dmg
hdiutil convert -quiet $work/draft.dmg -format UDZO -imagekey zlib-level=9 -o dist/Garabato.dmg

if [[ -n "${SIGN_ID:-}" && -n "${NOTARY_PROFILE:-}" ]]; then
  codesign --sign "$SIGN_ID" --timestamp dist/Garabato.dmg
  xcrun notarytool submit dist/Garabato.dmg --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple dist/Garabato.dmg
fi
print "Built dist/Garabato.dmg ($(du -h dist/Garabato.dmg | cut -f1 | tr -d ' '))"
