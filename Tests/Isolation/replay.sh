#!/bin/bash
# Compile the actual delegate against inert UI boundaries. Never start NSApplication.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
cleanup() {
    for file in "$tmp/replay" "$tmp/Delegate.swift"; do
        if [[ -f "$file" ]]; then unlink "$file"; fi
    done
    rmdir "$tmp"
}
trap cleanup EXIT
echo "import Foundation" > "$tmp/Delegate.swift"
sed -n '/^@MainActor final class Delegate:/,/^}/p' Sources/Rhythm/App.swift >> "$tmp/Delegate.swift"
swiftc -parse-as-library Tests/Isolation/Desktop.swift "$tmp/Delegate.swift" -o "$tmp/replay"
if otool -L "$tmp/replay" | grep -Eq 'AppKit|SwiftUI|CoreGraphics'; then
    echo "Unexpected desktop dependency" >&2
    exit 1
fi
result=0
"$tmp/replay" || result=1
"$tmp/replay" --show || result=1
exit "$result"
