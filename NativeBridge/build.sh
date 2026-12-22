#!/bin/sh
set -eu
src=$1
contract=$2
out=$3
work="$out/Intermediate"
mkdir -p "$work"
# Compile only the interface. Never link the placeholder implementations.
sdk=$(xcrun --sdk macosx --show-sdk-path)
compile() {
    xcrun --sdk macosx swiftc -sdk "$sdk" -target arm64-apple-macosx14.0 \
        -module-cache-path "$work/cache" -swift-version 6 "$@"
}
compile -emit-module -enable-library-evolution -module-name DeviceKit \
    "$src/Declarations.swift" -emit-module-path "$work/DeviceKit.swiftmodule"
compile -emit-library -module-name DeviceChromeBridge -I "$work" \
    "$contract" "$src/Bridge.swift" -Xlinker -undefined -Xlinker dynamic_lookup \
    -o "$out/DeviceChromeBridge.dylib"
xcrun nm -u -j "$out/DeviceChromeBridge.dylib" | sed -n 's/^_\(\$s9DeviceKit.*\)$/\1/p' > "$out/DeviceChromeSymbols.txt"
test -s "$out/DeviceChromeSymbols.txt"
