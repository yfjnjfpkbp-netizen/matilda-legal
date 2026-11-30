#!/bin/bash
set -euo pipefail

source_root="$(cd "$(dirname "$0")" && pwd)"
output_app="${1:-$source_root/.build/MatildaLegal.app}"
if [[ -e "$output_app" ]]; then
  echo "Choose an empty output path for this local build." >&2
  exit 1
fi
if [[ "$(uname -m)" != arm64 ]]; then
  echo "This development build requires Apple silicon." >&2
  exit 1
fi
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

swiftc="$(/usr/bin/xcrun --sdk macosx --find swiftc)"
sdk="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
plugins="$(dirname "$(dirname "$sdk")")/usr/lib/swift/host/plugins"
if [[ ! -d "$plugins" ]]; then
  echo "Select a full Xcode installation with its macOS SwiftUI plugins." >&2
  exit 1
fi
mkdir -p "$(dirname "$output_app")"
build_dir="$(mktemp -d "$(dirname "$output_app")/native-build.XXXXXXXX")"
trap 'rm -rf "$build_dir"' EXIT
app="$build_dir/MatildaLegal.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$build_dir/modules"
flags=(-sdk "$sdk" -plugin-path "$plugins" -module-cache-path "$build_dir/modules" -target arm64-apple-macos13.0 -framework AppKit -framework SwiftUI -framework Security -framework Vision -framework PDFKit)
"$swiftc" -parse-as-library -emit-library -emit-module -module-name MatildaLegalCore "${flags[@]}" \
  -Xlinker -install_name -Xlinker @rpath/libMatildaLegalCore.dylib \
  "$source_root"/Sources/MatildaLegalCore/*.swift \
  -emit-module-path "$build_dir/MatildaLegalCore.swiftmodule" \
  -o "$app/Contents/Frameworks/libMatildaLegalCore.dylib"
"$swiftc" -parse-as-library -emit-executable "${flags[@]}" \
  -I "$build_dir" -L "$app/Contents/Frameworks" -lMatildaLegalCore \
  "$source_root/Sources/MatildaLegal/MatildaLegalApp.swift" \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -o "$app/Contents/MacOS/MatildaLegal"
cp "$source_root/Info.plist" "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --deep --strict "$app"
mv "$app" "$output_app"
echo "Built $output_app"
