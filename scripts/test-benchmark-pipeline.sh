#!/bin/zsh
set -euo pipefail
repo_dir="${0:A:h:h}"
python_bin="$repo_dir/.venv-benchmarks/bin/python"
if [[ ! -x "$python_bin" ]]; then
    echo "Install Tools/benchmarks/requirements.txt in .venv-benchmarks first." >&2
    exit 1
fi
export PATH="$repo_dir/.venv-benchmarks/bin:$PATH"
"$python_bin" "$repo_dir/Tools/benchmarks/test_benchmark.py"
temp_dir="$(mktemp -d)"
server_pid=""
trap 'if [[ -n "$server_pid" ]]; then kill "$server_pid" 2>/dev/null || true; fi; rm -rf "$temp_dir"' EXIT
cat > "$temp_dir/fixture.m2" <<'EOF'
S She have an apple .
A 1 2|||R:VERB:SVA|||has|||REQUIRED|||-NONE-|||0

S This is correct .
A -1 -1|||noop|||-NONE-|||REQUIRED|||-NONE-|||0

S I cannot go .
A -1 -1|||noop|||-NONE-|||REQUIRED|||-NONE-|||0

S A well-known fact .
A -1 -1|||noop|||-NONE-|||REQUIRED|||-NONE-|||0

S I cannot fail .
A -1 -1|||noop|||-NONE-|||REQUIRED|||-NONE-|||0

S She have a well-known apple .
A 1 2|||R:VERB:SVA|||has|||REQUIRED|||-NONE-|||0

EOF
"$python_bin" "$repo_dir/Tools/benchmarks/benchmark.py" prepare --format m2 --source "$temp_dir/fixture.m2" --name "Transport fixture (not model quality)" --split test --license "Project-authored test fixture" --revision 1 --output "$temp_dir/dataset.json"
"$python_bin" "$repo_dir/Tools/benchmarks/fixture_server.py" "$temp_dir/port" &
server_pid=$!
for attempt in {1..40}; do
    [[ -s "$temp_dir/port" ]] && break
    sleep 0.05
done
port="$(cat "$temp_dir/port")"
"$repo_dir/scripts/run-benchmark.sh" --dataset "$temp_dir/dataset.json" --output "$temp_dir/run.jsonl" --provider ollama --model fixture --endpoint "http://127.0.0.1:$port" --warmup 1
"$python_bin" "$repo_dir/Tools/benchmarks/benchmark.py" score --dataset "$temp_dir/dataset.json" --run "$temp_dir/run.jsonl" --output "$temp_dir/report.json"
"$python_bin" - "$temp_dir/report.json" <<'PY'
import json, sys
report = json.load(open(sys.argv[1]))
assert report['f05'] == 1
assert report['unchangedRate'] == 1
assert report['failureRate'] == 1 / 6
assert report['caseCount'] == 6
assert report['cleanCaseCount'] == 4
assert report['scorer']['errant'] == '3.0.2'
PY
mkdir -p "$repo_dir/benchmark-results"
cp "$temp_dir/report.json" "$repo_dir/benchmark-results/fixture-report.json"
GRAMMARBAR_TEST_REPORT="$temp_dir/report.json" GRAMMARBAR_TEST_SCREENSHOT="$repo_dir/benchmark-results/dashboard.png" "$repo_dir/scripts/test-evals.sh"
echo "Benchmark pipeline passed: import → production client → JSONL → ERRANT → dashboard"
