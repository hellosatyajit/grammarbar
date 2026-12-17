# External English grammar benchmarks

GrammarBar evaluates **the same correction client used by the app**, including response cleanup, preservation checks, thinking settings, and failure handling. Failed corrections leave the input unchanged for scoring and are also reported as failures. A perfect score on the transport fixture is not evidence of model quality.

## Choose data you have permission to use

| Dataset | Purpose | Access / terms |
| --- | --- | --- |
| [BEA-2019 W&I+LOCNESS](https://www.cl.cam.ac.uk/research/nl/bea2019st/) | Primary correction benchmark; 4,384 development sentences | Non-commercial terms; use locally obtained M2 data. Test scoring requires the task's gold data/evaluation route. |
| [CWEB](https://github.com/SimonHFL/CWEB) | Website text with low error density; tests unnecessary edits | CC BY-NC-SA 4.0; use combined-annotator M2 files from `data/m2`. |
| [JFLEG](https://github.com/keisks/jfleg) | Fluency; four human references | CC BY-NC-SA 4.0. Parallel importer supported; published JFLEG comparisons require its GLEU scorer, not this ERRANT report. |
| [CoNLL-2014](https://www.comp.nus.edu.sg/~nlp/conll14st.html) | Historical learner-English comparison | Check applicable data terms. Published comparisons require official M² scoring; ERRANT is a different scoring protocol. |
| [CTSEG](https://github.com/SDS-NLP/CTSEG) | Targeted grammar skills across 263 items | Research-only, no redistribution. |

No datasets are bundled or automatically downloaded. A public URL does not grant commercial-use rights. Obtain compatible permission before product evaluation, and check any restrictions on sending data to a hosted model. Put data under ignored `benchmark-data/` and outputs under ignored `benchmark-results/`. The `--license` argument records the terms you used; it does not grant permission.

Start with **BEA development + CWEB development**, subject to licensing. Tune on development data; reserve test data for the final comparison. Keep the app's small regression suite for formatting, protected content, and clipboard behavior.

## Install scoring tools

Use Python 3.9–3.12:

```sh
python3 -m venv .venv-benchmarks
.venv-benchmarks/bin/pip install -r Tools/benchmarks/requirements.txt
export PATH="$PWD/.venv-benchmarks/bin:$PATH"
mkdir -p benchmark-data benchmark-results
```

ERRANT, spaCy, and its English model are pinned. Reports record their installed versions. This uses ERRANT 3.0.2; BEA's original leaderboard used 2.0.0, so scores must not be presented as exactly comparable to that leaderboard. All source and reference files must already use the **benchmark's word tokenization**, one sentence per line. Gold M2 offsets, annotator IDs, error types, and noops are retained unchanged. Model hypotheses use the pinned spaCy tokenizer, aligned back to unchanged source words so benchmark tokens such as `cannot` and `well-known` stay intact. Exact no-op and failure-fallback outputs retain source tokens. Reconciliation never rejoins output words separated by whitespace. Gold source tokens and offsets are never changed. Reports identify this protocol as `source-aligned-v1`. Do not lowercase inputs or references.

## Import a dataset

For BEA or CWEB M2 files:

```sh
python Tools/benchmarks/benchmark.py prepare \
  --format m2 --source benchmark-data/dev.m2 \
  --name BEA-2019 --split dev \
  --license 'Record your applicable license/permission here' \
  --revision 'Record release version or source commit here' \
  --output benchmark-data/bea-dev.json
```

For parallel files such as JFLEG, substitute `--format parallel --source dev.src --references dev.ref0 dev.ref1 dev.ref2 dev.ref3`. ERRANT can score this format for internal comparisons, but that is **not JFLEG GLEU**. The source must be the original `.src`, not the spellchecked version.

## Run the production correction client

```sh
./scripts/run-benchmark.sh \
  --dataset benchmark-data/bea-dev.json \
  --output benchmark-results/qwen-no-thinking.jsonl \
  --provider ollama --model qwen3:0.6b \
  --thinking false --timeout 45 --max-output-tokens 4096 --warmup 1
```

Providers are `ollama`, `lmStudio`, or `openRouter`. Local servers support `--endpoint URL`. For OpenRouter, supply the existing `OPENROUTER_API_KEY` environment variable; the runner does not write credentials into results. Requests are sequential so one local model does not compete with itself for memory. Warmup calls are excluded from timing and scored token totals; use the same warmup policy across runs. `--warmup 0` includes the initial cold request.

Repeat with `--thinking true` and a different output path to measure its effect on a supported Ollama model. Do not infer a faster model is better from latency alone. Output files are never overwritten. Interrupted runs retain completed JSONL records for inspection but cannot be scored as full runs; restart with a new output file.

The run records the dataset SHA-256, revision, license, prompt version, model, provider, thinking setting, deadline, output limit, warmup count, per-case latency, token counts/estimation status, and errors. It exports user text; keep the result files private as appropriate for your dataset.

## Score and import into the dashboard

```sh
python Tools/benchmarks/benchmark.py score \
  --dataset benchmark-data/bea-dev.json \
  --run benchmark-results/qwen-no-thinking.jsonl \
  --output benchmark-results/qwen-no-thinking.report.json
```

For hosted models, optionally add `--prompt-price USD_PER_MILLION --completion-price USD_PER_MILLION`. Missing prices, or hosted runs with failures whose usage is unknown, show unknown cost. Local cost means zero API charges, not zero compute or electricity cost. Warmup costs are excluded.

Open **Evals Dashboard → Import benchmark…** and choose the report JSON. Reports show separately from regression scores:

- ERRANT precision, recall, and F₀.₅ (shown on a 0–100 scale).
- Token-equivalent unchanged rate (ignoring tokenizer whitespace) among inputs that at least one reference annotator considered correct; it is N/A when no such inputs exist. This is a conservative preservation diagnostic, not a definitive count of invalid edits.
- Failure rate, p50/p95 latency including failed requests, and estimated API cost per 1,000 corrections.
- Error-category output and dataset/prompt identifiers.

Compare only matching dataset hashes, split, scorer versions, and generation settings. Reference-based scores can penalize valid alternatives; inspect disagreement examples before choosing a model. Reports are imported for the current app session; the report JSON is the durable record.

## Verification

```sh
python3 Tools/benchmarks/test_benchmark.py
./scripts/test-client.sh
./scripts/test-benchmark-pipeline.sh
```

The pipeline check starts a temporary local deterministic HTTP fixture, runs the production Swift client, invokes real ERRANT, verifies the score, imports the report into a live dashboard, and writes `benchmark-results/dashboard.png`. It needs the scoring environment above. It uses project-authored test sentences, not restricted benchmark data. This fixture tests integration only.
