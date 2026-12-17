#!/bin/zsh
set -euo pipefail
repo_dir="${0:A:h:h}"
temp_dir="$(mktemp -d)"
trap 'rm -rf "$temp_dir"' EXIT
swiftc -parse-as-library \
    "$repo_dir/Sources/GrammarBar/AppSettings.swift" \
    "$repo_dir/Sources/GrammarBar/CorrectionSafety.swift" \
    "$repo_dir/Sources/GrammarBar/GrammarClient.swift" \
    "$repo_dir/Tools/GrammarClientSmoke.swift" \
    -o "$temp_dir/GrammarClientSmoke"
"$temp_dir/GrammarClientSmoke"
