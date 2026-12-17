#!/bin/zsh
set -euo pipefail
repo_dir="${0:A:h:h}"
temp_dir="$(mktemp -d)"
fixture_pid=""
trap 'if [[ -n "$fixture_pid" ]]; then kill "$fixture_pid" 2>/dev/null || true; fi; rm -rf "$temp_dir"' EXIT
app_dir="$temp_dir/TextBridgeFixture.app"
mkdir -p "$app_dir/Contents/MacOS"
cat > "$app_dir/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.grammarbar.TextBridgeFixture</string><key>CFBundleExecutable</key><string>TextBridgeFixture</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
EOF
swiftc -parse-as-library "$repo_dir/Tools/TextBridgeFixture.swift" -o "$app_dir/Contents/MacOS/TextBridgeFixture"
codesign --force --sign - "$app_dir"
swiftc -parse-as-library "$repo_dir/Sources/GrammarBar/TextBridge.swift" "$repo_dir/Tools/TextBridgeSmoke.swift" -o "$temp_dir/TextBridgeSmoke"
open -n "$app_dir" --args "$temp_dir"
for attempt in {1..100}; do
    [[ -s "$temp_dir/pid" ]] && break
    sleep 0.05
done
fixture_pid="$(cat "$temp_dir/pid")"
"$temp_dir/TextBridgeSmoke" "$temp_dir"
