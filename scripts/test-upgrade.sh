#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
ditto -x -k "dist/CaptureGaming-$1.zip" "$d/a"
ditto -x -k "dist/CaptureGaming-$2.zip" "$d/b"
sed '/@MainActor final class Updates/,$d' Updates.swift > "$d/main.swift"
cat >> "$d/main.swift" <<'EOF'
let a=URL(fileURLWithPath:CommandLine.arguments[1]).resolvingSymlinksInPath()
let b=URL(fileURLWithPath:CommandLine.arguments[2]).resolvingSymlinksInPath()
let old=CommandLine.arguments[3],new=CommandLine.arguments[4]
do {
    try ReleaseAPI.validate(b,version:new)
    precondition((try? ReleaseAPI.validate(a,version:new))==nil)
    try swapApplications(a,b)
    try ReleaseAPI.validate(a,version:new)
    try swapApplications(a,b)
    try ReleaseAPI.validate(a,version:old)
    print("OK · version rejection, exchange and rollback on temporary bundles")
} catch {print(error.localizedDescription);exit(1)}
EOF
swiftc -module-cache-path "$d/modules" "$d/main.swift" Release.swift -o "$d/probe"
"$d/probe" "$d/a/Capture Gaming.app" "$d/b/Capture Gaming.app" "$1" "$2"
