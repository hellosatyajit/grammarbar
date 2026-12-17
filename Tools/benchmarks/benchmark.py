#!/usr/bin/env python3
"""Import licensed local GEC data and score GrammarBar's end-to-end corrections."""
import argparse
from difflib import SequenceMatcher
import hashlib
import json
import math
from pathlib import Path
import re
import subprocess
import tempfile


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def write_json(path, value):
    with Path(path).open("x", encoding="utf-8") as file:
        json.dump(value, file, ensure_ascii=False, indent=2, allow_nan=False)
        file.write("\n")


def m2_cases(text):
    cases = []
    for block in re.split(r"\n\s*\n", text.strip()):
        lines = block.splitlines()
        if not lines or not lines[0].startswith("S "):
            raise ValueError("Each M2 block must begin with 'S '.")
        source = lines[0][2:]
        tokens = source.split()
        if not tokens:
            raise ValueError("Empty M2 source.")
        annotators = {}
        for line in lines[1:]:
            if not line.startswith("A "):
                raise ValueError("Unexpected M2 annotation line.")
            fields = line[2:].split("|||")
            if len(fields) != 6:
                raise ValueError("M2 annotations must have six fields.")
            start, end = map(int, fields[0].split())
            edits = annotators.setdefault(fields[5], [])
            if fields[1] in ("noop", "UNK", "Um"):
                continue
            if not 0 <= start <= end <= len(tokens):
                raise ValueError("M2 edit offsets out of range.")
            edits.append((start, end, fields[2]))
        references = []
        for edits in annotators.values():
            corrected = list(tokens)
            previous = len(tokens) + 1
            for start, end, replacement in sorted(edits, key=lambda edit: (edit[0], edit[1]), reverse=True):
                if end > previous:
                    raise ValueError("Overlapping M2 edits are unsupported.")
                corrected[start:end] = [] if replacement == "-NONE-" else replacement.split()
                previous = start
            references.append(" ".join(corrected))
        cases.append({"id": str(len(cases) + 1), "input": source, "references": references or [source]})
    return cases


def prepare(args):
    source = Path(args.source).read_text(encoding="utf-8")
    if args.format == "m2":
        if args.references:
            raise ValueError("M2 already contains references.")
        cases = m2_cases(source)
    else:
        if not args.references:
            raise ValueError("Parallel input requires --references files.")
        inputs = source.splitlines()
        references = [Path(path).read_text(encoding="utf-8").splitlines() for path in args.references]
        if any(len(ref) != len(inputs) for ref in references):
            raise ValueError("Source/reference line counts differ.")
        cases = []
        for index, text in enumerate(inputs):
            refs = [ref[index] for ref in references]
            if not text.strip() and all(not ref.strip() for ref in refs):
                continue
            if not text.strip():
                raise ValueError("Reference supplied for an empty source.")
            cases.append({"id": str(index + 1), "input": text, "references": refs})
    if not cases:
        raise ValueError("No cases found.")
    manifest = {"schemaVersion": 1, "name": args.name, "split": args.split,
                "license": args.license, "revision": args.revision,
                "tokenization": "benchmark", "cases": cases}
    # Preserve gold edit offsets, categories, annotator IDs and noops for official scoring.
    if args.format == "m2":
        manifest["referenceM2"] = source
    write_json(args.output, manifest)
    print(f"Prepared {len(cases)} cases. Dataset content remains local: {args.output}")


def load_run(dataset_path, run_path):
    dataset = read_json(dataset_path)
    records = [json.loads(line) for line in Path(run_path).read_text(encoding="utf-8").splitlines()]
    if len(records) < 3 or records[0].get("type") != "run" or records[-1].get("type") != "complete":
        raise ValueError("Incomplete run: expected run header and complete footer.")
    header, results = records[0], records[1:-1]
    digest = hashlib.sha256(Path(dataset_path).read_bytes()).hexdigest()
    if header.get("schemaVersion") != 1 or header.get("datasetSHA256") != digest:
        raise ValueError("Run does not match this dataset/version.")
    cases = dataset["cases"]
    if len(results) != len(cases) or header.get("caseCount") != len(cases) or records[-1].get("caseCount") != len(cases):
        raise ValueError("Incomplete or mismatched case count.")
    for case, result in zip(cases, results):
        if result.get("type") != "case" or case["id"] != result.get("id") or case["input"] != result.get("input"):
            raise ValueError("Case order or source mismatch.")
        if not isinstance(result.get("output"), str) or "\n" in result["output"] or "\r" in result["output"]:
            raise ValueError("Benchmark output must be one sentence per line.")
        latency = result.get("latencySeconds")
        if not isinstance(latency, (int, float)) or not math.isfinite(latency) or latency < 0:
            raise ValueError("Invalid latency.")
    return dataset, header, results


def percentile(values, fraction):
    values = sorted(values)
    return values[max(0, math.ceil(len(values) * fraction) - 1)]


def parse_errant(output):
    # ERRANT v3 overall output has a tabular P / R / F0.5 summary.
    lines = output.splitlines()
    for index, line in enumerate(lines):
        labels = line.split()
        if labels[-3:] == ["Prec", "Rec", "F0.5"]:
            for row in lines[index + 1:]:
                values = row.split()
                if len(values) == len(labels):
                    try:
                        precision, recall, fscore = map(float, values[-3:])
                    except ValueError:
                        continue
                    if all(math.isfinite(value) and 0 <= value <= 1 for value in [precision, recall, fscore]):
                        return precision, recall, fscore
    raise ValueError("Could not parse ERRANT summary; raw scorer output:\n" + output)


def tokenize_hypothesis(source, output, tokenizer):
    """Keep benchmark token boundaries in unchanged spans; tokenize new text.

    spaCy may split a gold token such as 'cannot' or 'well-known'. Align using
    its smaller units, then restore a gold token only when the same literal
    word is present in the output. Real spacing edits ('cannot' -> 'can not')
    therefore remain edits, while a verb correction elsewhere adds no noise.
    """
    if source == output:
        return source  # Includes failed-request fallbacks.
    source_units, boundaries = [], []
    for word in source.split():
        start = len(source_units)
        source_units.extend(token.text for token in tokenizer(word) if not token.is_space)
        boundaries.append((start, len(source_units), word))
    tokens = [token for token in tokenizer(output) if not token.is_space]
    hypothesis_units = [token.text for token in tokens]
    matches = {}
    for a, b, length in SequenceMatcher(None, source_units, hypothesis_units, autojunk=False).get_matching_blocks():
        matches.update((a + offset, b + offset) for offset in range(length))
    restored = {}
    for start, end, word in boundaries:
        if end - start <= 1 or start not in matches:
            continue
        first = matches[start]
        if all(matches.get(index) == first + index - start for index in range(start, end)):
            last = first + end - start - 1
            literal = output[tokens[first].idx:tokens[last].idx + len(tokens[last].text)]
            if literal == word:
                restored[first] = (last + 1, word)
    words, index = [], 0
    while index < len(tokens):
        end, word = restored.get(index, (index + 1, tokens[index].text))
        words.append(word)
        index = end
    return " ".join(words)


def score(args):
    dataset, header, results = load_run(args.dataset, args.run)
    with tempfile.TemporaryDirectory(prefix="grammarbar-score-") as directory:
        directory = Path(directory)
        source = directory / "source.txt"
        hypothesis = directory / "hypothesis.txt"
        source.write_text("\n".join(case["input"] for case in dataset["cases"]) + "\n", encoding="utf-8")
        # Models return natural punctuation even when the source is tokenized.
        # Retokenize hypotheses only; gold source offsets must remain unchanged.
        import spacy
        tokenizer = spacy.load("en_core_web_sm").tokenizer
        tokenized = [tokenize_hypothesis(case["input"], result["output"], tokenizer) for case, result in zip(dataset["cases"], results)]
        hypothesis.write_text("\n".join(tokenized) + "\n", encoding="utf-8")
        gold = directory / "gold.m2"
        if "referenceM2" in dataset:
            gold.write_text(dataset["referenceM2"], encoding="utf-8")
        else:
            count = max(len(case["references"]) for case in dataset["cases"])
            references = []
            for index in range(count):
                reference = directory / f"reference-{index}.txt"
                reference.write_text("\n".join(case["references"][min(index, len(case["references"]) - 1)] for case in dataset["cases"]) + "\n", encoding="utf-8")
                references.append(str(reference))
            subprocess.run(["errant_parallel", "-orig", str(source), "-cor", *references, "-out", str(gold)], check=True, capture_output=True, text=True)
        hyp_m2 = directory / "hypothesis.m2"
        subprocess.run(["errant_parallel", "-orig", str(source), "-cor", str(hypothesis), "-out", str(hyp_m2)], check=True, capture_output=True, text=True)
        overall = subprocess.run(["errant_compare", "-hyp", str(hyp_m2), "-ref", str(gold)], check=True, capture_output=True, text=True).stdout
        categories = subprocess.run(["errant_compare", "-hyp", str(hyp_m2), "-ref", str(gold), "-cat", "3"], check=True, capture_output=True, text=True).stdout
    precision, recall, fscore = parse_errant(overall)
    from importlib.metadata import version
    clean = [(case, output) for case, output in zip(dataset["cases"], tokenized) if any(case["input"].split() == ref.split() for ref in case["references"])]
    latencies = [result["latencySeconds"] for result in results]
    tokens_estimated = any(result.get("tokensEstimated", False) for result in results)
    failures = sum("error" in result for result in results)
    cost = None
    if header["provider"] != "OpenRouter":
        cost = 0.0
    elif args.prompt_price is not None and args.completion_price is not None and failures == 0:
        cost = sum(result.get("inputTokens", 0) * args.prompt_price + result.get("outputTokens", 0) * args.completion_price for result in results) / 1_000_000
    report = {"schemaVersion": 1, "dataset": header["dataset"], "split": header["split"],
              "model": header["model"], "provider": header["provider"], "caseCount": len(results),
              "metric": "ERRANT F0.5", "precision": precision, "recall": recall, "f05": fscore,
              "unchangedRate": sum(case["input"].split() == output.split() for case, output in clean) / len(clean) if clean else None,
              "cleanCaseCount": len(clean), "failureRate": failures / len(results),
              "p50Latency": percentile(latencies, 0.5), "p95Latency": percentile(latencies, 0.95),
              "costPerThousand": cost / len(results) * 1000 if cost is not None else None,
              "tokensEstimated": tokens_estimated, "run": header,
              "scorer": {"errant": version("errant"), "spacy": version("spacy"), "en_core_web_sm": version("en-core-web-sm"), "hypothesisTokenization": "source-aligned-v1"},
              "overallOutput": overall, "categoryOutput": categories}
    write_json(args.output, report)
    print(overall)
    print(f"Report: {args.output}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    prepare_parser = sub.add_parser("prepare", help="Import locally licensed, benchmark-tokenized data. No downloading or redistribution.")
    prepare_parser.add_argument("--format", choices=["m2", "parallel"], required=True)
    for name in ["source", "name", "split", "license", "revision", "output"]:
        prepare_parser.add_argument("--" + name, required=True)
    prepare_parser.add_argument("--references", nargs="+")
    prepare_parser.set_defaults(function=prepare)
    score_parser = sub.add_parser("score", help="Run pinned ERRANT against a completed run.")
    for name in ["dataset", "run", "output"]:
        score_parser.add_argument("--" + name, required=True)
    score_parser.add_argument("--prompt-price", type=float, help="USD per million input tokens, optional")
    score_parser.add_argument("--completion-price", type=float, help="USD per million output tokens, optional")
    score_parser.set_defaults(function=score)
    args = parser.parse_args()
    if args.command == "score":
        prices = [args.prompt_price, args.completion_price]
        if any(price is not None and (not math.isfinite(price) or price < 0) for price in prices):
            parser.error("Prices must be finite and non-negative.")
        if (prices[0] is None) != (prices[1] is None):
            parser.error("Supply both prices or neither.")
    try:
        args.function(args)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Error: {error}\n" + (getattr(error, "stderr", "") or ""))


if __name__ == "__main__":
    main()
