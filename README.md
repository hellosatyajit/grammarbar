# GrammarBar

A native Swift macOS menu-bar app that fixes grammar in the focused text field using OpenRouter, Ollama, or LM Studio.

## Build and run

Requires macOS 14+ and Xcode Command Line Tools.

```sh
chmod +x scripts/build-app.sh
./scripts/build-app.sh
open dist/GrammarBar.app
```

Run `./scripts/verify.sh` to create and validate a signed release bundle.
If Ollama is running, `./scripts/test-ollama.sh qwen3:0.6b` verifies the configured local model.

## Model evals

Choose **Evals Dashboard…** from the menu-bar menu. Refresh OpenRouter, Ollama, or LM Studio to discover available models, select the models to compare, and run either the representative 12-case quick suite or the full 38-case suite.

The built-in suite is a regression check, not a grammar benchmark. Exact match preserves case and whitespace; protected-content/formatting failures cap the regression score. The dashboard reports p50/p95 latency, failure rate, and estimated API cost per 1,000 corrections. Unknown pricing stays unknown. Local providers show zero API charges.

For established English benchmarks, import locally licensed BEA/CWEB M2 or parallel reference files, run the production correction client, and score with pinned ERRANT. Import the report with **Import benchmark…** in the dashboard. See [benchmark setup, licenses, commands, and metric definitions](Tools/benchmarks/README.md). No restricted dataset is bundled.

For a terminal benchmark of an Ollama model, run `./scripts/benchmark-ollama.sh qwen3:0.6b 12`.

On first launch, grant Accessibility permission. Choose a provider and model in Settings. Select text (or leave nothing selected to correct the entire focused field), then press **Right Command + Right Option**. The shortcut is configurable.

OpenRouter keys are stored in macOS Keychain. Ollama defaults to `http://127.0.0.1:11434`; LM Studio defaults to `http://127.0.0.1:1234`.

## Correction safety and latency

Ollama thinking defaults to off; enable it in Settings for supported models or compare it with the benchmark runner. Requests have a 45-second network timeout and a 4,096-token output limit; truncated responses are rejected. Protected URLs, code, numbers, and structural formatting are checked before applying the result. Surrounding whitespace and Markdown separators are retained.

Before pasting, GrammarBar checks the original application, focused field, full text, and selection. If these changed or the field cannot be verified, it retains the valid result under **Copy Last Correction** instead of pasting. Identical results skip replacement. **Cancel Correction** stops an in-flight request.

For direct clipboard/focus runtime verification, run `./scripts/test-text-bridge.sh` with Accessibility access. It opens a temporary native test editor and checks successful replacement, stale-target rejection, and clipboard ownership. For the external scoring pipeline, install the documented Python environment and run `./scripts/test-benchmark-pipeline.sh`.
