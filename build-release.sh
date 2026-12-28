#!/usr/bin/env bash
# The app + its keyboard: the phone build with everything on (build 28). Set your team in project.yml first.
#   Release · whole-module Swift at -O (bounds and overflow checks kept: never -Ounchecked)
#   full LTO for Swift (SWIFT_LTO) and C (LLVM_LTO) · cross-module optimization · C at -O3
#   dead-code stripping · arm64 only · app and keyboard binaries stripped (project.yml, our two targets only)
#   Swift tuned for the A19 (CPU=apple-a19): the iPhone 17's chip; newer ones, like the Duo's A20, run it too.
#   That makes the A19 a REQUIREMENT, not a hint: the code uses its CSSC instructions (2,414 in the keyboard),
#   so on an older iPhone or iPad it would crash and iOS would fall back to its own keyboard. For an older
#   phone, build from Xcode instead.
#   C/C++: only FluidAudio's two small files (FastClusterWrapper.cpp, MachTaskSelf.c) get -O3 + full LTO; they
#   aren't chip-tuned. Chip tuning breaks Xcode's explicit modules (its prebuilt SwiftShims carries the A19's
#   features, Apple's CoreAI interfaces don't): hence SWIFT_ENABLE_EXPLICIT_MODULES=NO, and no -mcpu in
#   OTHER_CFLAGS (2026-12-10).
#   Never install an A20 build on an A19 phone: A20-only instructions could crash it there.
# CPU=apple-a20 ./build-release.sh → the build for the iPhone Duo only, tuned for
# the Duo's newer chip (iPhone19,4, CPU type arm64e.x1; an A19 iPhone is plain arm64e). It goes to
# build-release-a20/ and its build number gets ".20" (28.20), so the phone's version says which one it runs.
# Build 28's review found the A20 build's machine code the same as the A19 build's (only a longer file path
# differed): the compiler found no use for the A20's extra features in this code.
# The CPU and LTO flags go on the command line so FluidAudio and SpikeKit get them too; strip
# settings must NOT (stripping package objects breaks LTO). The script checks every link input is bitcode, every
# Swift compile got the CPU and full LTO, and no SVE/SME instruction slipped in (Apple chips refuse those
# outside streaming mode). The dSYMs are kept in build-dSYMs/: with symbols stripped, phone crash logs
# show only addresses, read with `xcrun atos -o <dSYM>/Contents/Resources/DWARF/MicTestKeyboard -l <load> <addr>`.
# Beta 21: the keyboard also links ExecuTorch's prebuilt libraries (SwipeNet: FUTO Swipe's network), Meta's
# machine code linked with -l, so outside the LinkFileList and LTO. Their XNNPACK backend and kernels register
# themselves from static initializers, hence -all_load: the script checks the link line, the backend's name and
# every operator the model calls outside XNNPACK. Those libraries hold Arm's KleidiAI kernels with SVE/SME
# instructions, run only on chips that have them and inside their own smstart/smstop: the SVE/SME check now
# reads our own code where LTO left it (<target>_lto.o) and requires every such instruction in the keyboard
# to sit in a function those libraries define (the dSYM's symbol table names them).
# With explicit modules off, Swift builds ExecuTorch's Swift layer (ExecuTorch.swiftinterface) in a sub-compile
# that keeps Swift's -I paths but not the -Xcc ones Xcode gives SwipeNet, so it can't find the ExecuTorch C module
# it wraps ("underlying Objective-C module 'ExecuTorch' not found"): hence -I $(BUILT_PRODUCTS_DIR)/include,
# where Xcode copies ExecuTorch's headers and module map (nothing else is there).
set -euo pipefail

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
CPU="${CPU:-apple-a19}"
BASE_VERSION="$(sed -n 's/^ *CURRENT_PROJECT_VERSION: *"\([0-9][0-9]*\)".*/\1/p' project.yml | head -1)"
[[ -n "$BASE_VERSION" ]] || { echo "ERROR: no CURRENT_PROJECT_VERSION in project.yml"; exit 1; }
case "$CPU" in
  apple-a19) DERIVED="$ROOT/build-release"; VERSION="$BASE_VERSION" ;;
  apple-a20) DERIVED="$ROOT/build-release-a20"; VERSION="$BASE_VERSION.20" ;;
  *) echo "ERROR: CPU must be apple-a19 (any iPhone with an A19 or newer) or apple-a20 (the Duo only)"; exit 1 ;;
esac
LOG="$DERIVED.log"

echo "==> Kirinki's files (beta 31, not in git)"
Tools/get-kirinki.sh --check || { echo "ERROR: run Tools/get-kirinki.sh first"; exit 1; }
# Beta 32: the text field is read and typed into through TextFieldGate only. Going around it brings back the crash that
# used to close the keyboard (see TextFieldGate.swift).
around=$(grep -nE 'textDocumentProxy|needsInputModeSwitchKey' Keyboard/*.swift | grep -v '^Keyboard/TextFieldGate.swift:' || true)
[ -z "$around" ] || { echo "ERROR: the text field is used outside TextFieldGate:"; echo "$around"; exit 1; }

xcodegen generate
echo "==> Release · arm64 · Swift -O whole-module · full LTO (Swift + C) · CMO · C -O3 · tuned for $CPU"
xcodebuild \
  -project KeyboardMicTest.xcodeproj \
  -scheme MicTest \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED" \
  -allowProvisioningUpdates \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=NO \
  SWIFT_OPTIMIZATION_LEVEL=-O \
  SWIFT_COMPILATION_MODE=wholemodule \
  SWIFT_LTO=YES \
  LLVM_LTO=YES \
  SWIFT_CROSS_MODULE_OPTIMIZATION=YES \
  GCC_OPTIMIZATION_LEVEL=3 \
  DEAD_CODE_STRIPPING=YES \
  ENABLE_NS_ASSERTIONS=NO \
  CURRENT_PROJECT_VERSION="$VERSION" \
  VALIDATE_PRODUCT=YES \
  OTHER_SWIFT_FLAGS="\$(inherited) -target-cpu $CPU -I \$(BUILT_PRODUCTS_DIR)/include" \
  SWIFT_ENABLE_EXPLICIT_MODULES=NO \
  clean build > "$LOG" 2>&1 || { grep -E 'error:' "$LOG" | head -20 || true; echo "BUILD FAILED, log: $LOG"; exit 1; }

APP="$DERIVED/Build/Products/Release-iphoneos/MicTest.app"
KB="$APP/PlugIns/MicTestKeyboard.appex/MicTestKeyboard"
[[ -f "$APP/MicTest" && -f "$KB" ]] || { echo "ERROR: app or keyboard missing in $APP"; exit 1; }

echo "==> LTO check: every input of each link must be bitcode"
status=0
for list in "$DERIVED"/Build/Intermediates.noindex/KeyboardMicTest.build/Release-iphoneos/{MicTest,MicTestKeyboard}.build/Objects-normal/arm64/*.LinkFileList; do
  total=0; bitcode=0
  while IFS= read -r input; do
    total=$((total + 1))
    [[ "$(head -c 4 "$input" | xxd -p)" == "dec0170b" || "$(head -c 4 "$input" | xxd -p)" == "4243c0de" ]] && bitcode=$((bitcode + 1))
  done < "$list"
  echo "    $(basename "$list"): $bitcode of $total bitcode"
  (( total > 0 && bitcode == total )) || status=1
done
(( status == 0 )) || { echo "ERROR: some link inputs are not bitcode: LTO didn't reach everything"; exit 1; }
swift=$(grep -c 'builtin-SwiftDriver' "$LOG" || true)
tuned=$(grep 'builtin-SwiftDriver' "$LOG" | grep -c -- "-target-cpu $CPU" || true)
lto=$(grep 'builtin-SwiftDriver' "$LOG" | grep -c -- 'lto\\=llvm-full\|lto=llvm-full' || true)
echo "    Swift compiles: $swift, tuned for $CPU: $tuned, full LTO: $lto"
(( swift > 0 && tuned == swift && lto == swift )) || { echo "ERROR: not every Swift compile got the CPU and full LTO"; exit 1; }

echo "==> Binaries"
for bin in "$APP/MicTest" "$KB"; do
  echo "    $(basename "$bin"): $(lipo -archs "$bin"), $(stat -f %z "$bin") bytes, symbols left: $(nm "$bin" 2>/dev/null | wc -l | tr -d ' ')"
done
echo "    version: app $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist"), keyboard $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/PlugIns/MicTestKeyboard.appex/Info.plist")"
codesign --verify --deep --strict "$APP" || { echo "ERROR: signature invalid"; exit 1; }
echo "    signature: valid"

echo "==> Icon and name"
# The app had no icon before beta 27. Its name and the keyboard's must match: the app says "Switch to <its name>".
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName' "$APP/Info.plist" 2>/dev/null || true)" == AppIcon ]] \
  || { echo "ERROR: the app's Info.plist names no AppIcon"; exit 1; }
assets=$(xcrun assetutil --info "$APP/Assets.car" 2>/dev/null || true)
[[ "$assets" == *'"RenditionName" : "AppIcon-1024.png"'* ]] || { echo "ERROR: AppIcon-1024.png isn't in the app"; exit 1; }
name=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$APP/Info.plist")
kbname=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$APP/PlugIns/MicTestKeyboard.appex/Info.plist")
[[ -n "$name" && "$name" == "$kbname" ]] || { echo "ERROR: the app is \"$name\" but its keyboard is \"$kbname\""; exit 1; }
echo "    icon in the app; name of the app and its keyboard: $name"

echo "==> Offline dictation in the keyboard (beta 31)"
diff -rq -x .DS_Store Kirinki "$APP/PlugIns/MicTestKeyboard.appex/Kirinki" || { echo "ERROR: Kirinki in the keyboard isn't Kirinki/"; exit 1; }
for list in ingles-casual.txt biblia-ingles.txt; do
  cmp -s "$APP/PlugIns/MicTestKeyboard.appex/$list" "WordLists/$list" || { echo "ERROR: $list in the keyboard isn't WordLists/$list"; exit 1; }
done
echo "    Kirinki whole ($(du -sh "$APP/PlugIns/MicTestKeyboard.appex/Kirinki" | cut -f1 | tr -d ' ')), its two word lists beside it"

echo "==> FUTO Swipe's network runtime in the keyboard (ExecuTorch 1.5.0, prebuilt)"
APPEX="$APP/PlugIns/MicTestKeyboard.appex"
kbld=$(grep -E 'clang .* -o [^ ]*MicTestKeyboard\.appex/MicTestKeyboard( |$)' "$LOG" | tail -1 || true)
[[ -n "$kbld" ]] || { echo "ERROR: the keyboard's link line isn't in $LOG"; exit 1; }
for lib in executorch backend_xnnpack kernels_optimized threadpool; do
  grep -qE -- "-l${lib}_ios( |$)" <<< "$kbld" || { echo "ERROR: the keyboard isn't linked with ExecuTorch's $lib"; exit 1; }
done
grep -q -- "-all_load" <<< "$kbld" || { echo "ERROR: no -all_load: ExecuTorch's backend and kernels would be left out"; exit 1; }
# (Into files first: with pipefail, `strings | grep -q` fails when grep stops reading early.)
scan=$(mktemp -d)
strings -a "$KB" > "$scan/keyboard"
strings -a Keyboard/futo-swipe.pte > "$scan/model"
grep -qx 'XnnpackBackend' "$scan/keyboard" || { echo "ERROR: the XNNPACK backend isn't in the keyboard"; exit 1; }
ops=0
for op in $(grep -E '^(aten|dim_order_ops|quantized_decomposed)::[a-z0-9_]+$' "$scan/model" | sort -u); do
  grep -qE "^${op}(\.[A-Za-z_]+)?$" "$scan/keyboard" || { echo "ERROR: the model calls $op, which the keyboard doesn't register"; exit 1; }
  ops=$((ops + 1))
done
rm -rf "$scan"
(( ops > 0 )) || { echo "ERROR: no operators read from Keyboard/futo-swipe.pte"; exit 1; }
for file in futo-swipe.pte swipe-trie.bin swipe-words.bin next-words.bin futo-swipe-LICENSE.txt key-sounds.bin; do
  cmp -s "$APPEX/$file" "Keyboard/$file" || { echo "ERROR: $file in the keyboard isn't Keyboard/$file"; exit 1; }
done
for emblem in Keyboard/space-*.png; do   # beta 49 (there by name only: Xcode packs pictures again)
  [[ -s "$APPEX/$(basename "$emblem")" ]] || { echo "ERROR: $(basename "$emblem") isn't in the keyboard"; exit 1; }
done
cmp -s "$APP/futo-swipe-LICENSE.txt" Keyboard/futo-swipe-LICENSE.txt || { echo "ERROR: the app lacks FUTO's licence"; exit 1; }
echo "    linked: the 4 libraries with -all_load; XNNPACK backend registered; all $ops operators the model calls outside it registered"
echo "    in the keyboard: futo-swipe.pte, swipe-trie.bin, swipe-words.bin, next-words.bin, key-sounds.bin and the licence (the app has it too)"

blocked='[[:space:],{]z[0-9]{1,2}\.[bhsdq]|[[:space:],{]p[0-9]{1,2}(/[zm]|\.[bhsdq])|[[:space:]]smstart|[[:space:]]smstop|[[:space:],{]za[0-9]?[hv]?(\.|\[)'
# Our own code, where full LTO compiled it (every link input is bitcode, checked above): no SVE/SME at all.
INTER="$DERIVED/Build/Intermediates.noindex/KeyboardMicTest.build/Release-iphoneos"
for target in MicTest MicTestKeyboard; do
  obj="$INTER/$target.build/Objects-normal/arm64/${target}_lto.o"
  [[ -f "$obj" ]] || { echo "ERROR: no $target LTO object ($obj)"; exit 1; }
  n=$(xcrun objdump -d --mattr=+sve,+sve2,+sme,+sme2 "$obj" | grep -cE "$blocked" || true)
  (( n == 0 )) || { echo "ERROR: $target's own code has $n SVE/SME instructions (crash outside streaming mode)"; exit 1; }
done
# The app links nothing prebuilt that has them: none in the whole binary.
n=$(xcrun objdump -d --mattr=+sve,+sve2,+sme,+sme2 "$APP/MicTest" | grep -cE "$blocked" || true)
(( n == 0 )) || { echo "ERROR: MicTest has $n SVE/SME instructions (crash outside streaming mode)"; exit 1; }
# The keyboard: every one must sit in a function ExecuTorch's archives define.
DWARF="$DERIVED/Build/Products/Release-iphoneos/MicTestKeyboard.appex.dSYM/Contents/Resources/DWARF/MicTestKeyboard"
ET_LIBS=("$DERIVED"/SourcePackages/artifacts/swipenet/*/*.xcframework/ios-arm64/*.a)
(( ${#ET_LIBS[@]} == 4 )) || { echo "ERROR: ExecuTorch's 4 archives not found under $DERIVED/SourcePackages"; exit 1; }
scan=$(mktemp -d)
nm -U -j "${ET_LIBS[@]}" 2>/dev/null | grep -v ':$' | sort -u > "$scan/prebuilt"
nm -n -U "$DWARF" | awk '$2 ~ /^[tT]$/ { print $1, $3 }' > "$scan/functions"
xcrun objdump -d --mattr=+sve,+sve2,+sme,+sme2 "$KB" > "$scan/disassembly"
{ grep -E "$blocked" "$scan/disassembly" || true; } \
  | awk -F: '{ a = $1; gsub(/ /, "", a); while (length(a) < 16) a = "0" a; print a }' | sort -u > "$scan/hits"
# Addresses compare as text (beta 34): awk read one like 0000000100004e60 as the number 1e65, stopped there, and put every
# later ExecuTorch hit on the function before it.
awk 'NR == FNR { start[NR] = $1 ""; name[NR] = $2; n = NR; next }
     { a = $1 ""; while (i < n && start[i + 1] <= a) i++; print (i ? name[i] : "?") }' "$scan/functions" "$scan/hits" \
  | sort | uniq -c | sort -rn > "$scan/owners"
hits=$(wc -l < "$scan/hits" | tr -d ' '); owners=$(wc -l < "$scan/owners" | tr -d ' ')
foreign=$(awk '{ print $2 }' "$scan/owners" | grep -vxF -f "$scan/prebuilt" || true)
rm -rf "$scan"
[[ -z "$foreign" ]] || { echo "ERROR: SVE/SME instructions outside ExecuTorch's code, in:"; printf '      %s\n' $foreign | head -10; exit 1; }
echo "    SVE/SME instructions: none in our code (app and keyboard); the keyboard's $hits are all in $owners functions of ExecuTorch's libraries"
KEEP="$ROOT/build-dSYMs/$(date +%F)-build$VERSION"
mkdir -p "$KEEP"
rsync -a --delete "$DERIVED"/Build/Products/Release-iphoneos/*.dSYM "$KEEP"/
echo "    dSYMs kept in $KEEP:"
dwarfdump --uuid "$KEEP"/*.dSYM | sed 's/^/      /'
echo "==> Built: $APP"
if [[ "$CPU" == apple-a20 ]]; then
  echo "    For the iPhone Duo only (iPhone19,4), never an A19 phone."
fi
echo "    Needs an A19 or newer (an iPhone 17 or later): never an older iPhone or an iPad."
echo "    Install: xcrun devicectl device install app --device <UDID> \"$APP\""
