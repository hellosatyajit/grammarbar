import hashlib
import json
from pathlib import Path
import tempfile
import unittest

import benchmark

M2 = """S She have an apple .
A 1 2|||R:VERB:SVA|||has|||REQUIRED|||-NONE-|||0
A 1 2|||R:VERB:SVA|||had|||REQUIRED|||-NONE-|||1

S This is correct .
A -1 -1|||noop|||-NONE-|||REQUIRED|||-NONE-|||0

"""


class BenchmarkTests(unittest.TestCase):
    def test_gold_references_and_noops(self):
        cases = benchmark.m2_cases(M2)
        self.assertEqual(cases[0]["references"], ["She has an apple .", "She had an apple ."])
        self.assertEqual(cases[1]["references"], ["This is correct ."])

    def test_reject_bad_offsets(self):
        with self.assertRaises(ValueError):
            benchmark.m2_cases(M2.replace("A 1 2", "A 1 99"))

    def test_insertions_deletions(self):
        case = benchmark.m2_cases("S I have the apple .\nA 2 3|||R:DET|||an|||REQUIRED|||-NONE-|||0\nA 4 5|||U:PUNCT|||-NONE-|||REQUIRED|||-NONE-|||0\n")[0]
        self.assertEqual(case["references"], ["I have an apple"])

    def test_parse_scorer(self):
        self.assertEqual(benchmark.parse_errant("TP\tFP\tFN\tPrec\tRec\tF0.5\n1\t0\t0\t1.0\t1.0\t1.0\n"), (1, 1, 1))
        with self.assertRaises(ValueError):
            benchmark.parse_errant("nonsense")

    def test_run_integrity(self):
        with tempfile.TemporaryDirectory() as root:
            dataset = Path(root) / "dataset.json"
            run = Path(root) / "run.jsonl"
            dataset.write_text(json.dumps({"cases": benchmark.m2_cases(M2)}))
            cases = benchmark.read_json(dataset)["cases"]
            header = {"type": "run", "schemaVersion": 1, "caseCount": 2, "datasetSHA256": hashlib.sha256(dataset.read_bytes()).hexdigest()}
            results = [{"type": "case", "id": case["id"], "input": case["input"], "output": case["references"][0], "latencySeconds": 0.2} for case in cases]
            records = [header, *results, {"type": "complete", "caseCount": 2}]
            def save():
                run.write_text("\n".join(json.dumps(record) for record in records))
            save()
            self.assertEqual(len(benchmark.load_run(dataset, run)[2]), 2)
            records.pop()
            save()
            with self.assertRaisesRegex(ValueError, "Incomplete"):
                benchmark.load_run(dataset, run)
            records.append({"type": "complete", "caseCount": 2})
            header["datasetSHA256"] = "wrong"
            save()
            with self.assertRaisesRegex(ValueError, "match"):
                benchmark.load_run(dataset, run)

    def test_percentiles(self):
        self.assertEqual(benchmark.percentile([3, 1, 2, 4], 0.5), 2)
        self.assertEqual(benchmark.percentile([3, 1, 2, 4], 0.95), 4)


class TokenizationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        try:
            import spacy
            cls.tokenizer = spacy.load("en_core_web_sm").tokenizer
        except (ImportError, OSError):
            raise unittest.SkipTest("Run in .venv-benchmarks for pinned tokenizer checks")

    def test_noop_and_detokenized_output(self):
        for source in ["I cannot go .", "A well-known fact ."]:
            self.assertEqual(benchmark.tokenize_hypothesis(source, source, self.tokenizer), source)
            self.assertEqual(benchmark.tokenize_hypothesis(source, source.replace(" .", "."), self.tokenizer), source)

    def test_unchanged_word_next_to_correction(self):
        self.assertEqual(benchmark.tokenize_hypothesis("I cannot goes .", "I cannot go.", self.tokenizer), "I cannot go .")
        self.assertEqual(benchmark.tokenize_hypothesis("A well-known fact are here .", "A well-known fact is here.", self.tokenizer), "A well-known fact is here .")

    def test_do_not_rejoin_actual_spacing_edits(self):
        self.assertEqual(benchmark.tokenize_hypothesis("I cannot go .", "I can not go.", self.tokenizer), "I can not go .")
        self.assertEqual(benchmark.tokenize_hypothesis("A well-known fact .", "A well known fact.", self.tokenizer), "A well known fact .")


if __name__ == "__main__":
    unittest.main()
