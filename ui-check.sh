#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

swift build
bin=$(swift build --show-bin-path)
mkdir -p .build/previews

objects=()
include_flags=("-I" "$bin")
if [[ -d "$bin/Modules" ]]; then
    include_flags+=("-I" "$bin/Modules")
fi

for module in LensCore PrivacyKit CopyStore; do
    if [[ -f "$bin/$module.o" ]]; then
        objects+=("$bin/$module.o")
    else
        for file in Sources/"$module"/*.swift; do
            objects+=("$bin/$module.build/${file##*/}.o")
        done
    fi
done

swiftc -parse-as-library -target "$(uname -m)-apple-macosx14.0" "${include_flags[@]}" \
    "${objects[@]}" Tools/UISmoke.swift \
    Sources/OfflineCopy/{CaptureReview,HistoryView,AboutPrivacyView,Clipboard}.swift \
    -o .build/ui-check

.build/ui-check
