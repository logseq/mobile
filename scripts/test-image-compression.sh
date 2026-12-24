#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
check_dir=$(mktemp -d)
trap 'rm -rf "$check_dir"' EXIT
xcrun swiftc -parse-as-library -O -emit-library -static -emit-module -module-name LogseqModel \
  -emit-module-path "$check_dir/LogseqModel.swiftmodule" \
  apple/Sources/LogseqModel/Models.swift apple/Sources/LogseqModel/GraphLocalStorage.swift \
  -o "$check_dir/libLogseqModel.a"
xcrun swiftc -parse-as-library -O -enable-bare-slash-regex -I "$check_dir" \
  apple/Sources/Logseq/LGImageCompression.swift apple/Sources/Logseq/LGAssetImporter.swift \
  apple/Sources/Logseq/SharedCapture.swift apple/Sources/Logseq/LGInlineImage.swift \
  apple/Sources/Logseq/LocalAssetPath.swift \
  apple/Tests/ImageCompression/ImageCompressionChecks.swift "$check_dir/libLogseqModel.a" \
  -o "$check_dir/check"
"$check_dir/check" "${1:-$check_dir/fixtures}"
