"""Tests use artificial predictions and are not ISL evaluation results."""
import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from evaluate_isl_continuous import evaluate_predictions_jsonl


class EvaluationProvenanceTests(unittest.TestCase):
    def evaluate(self, row):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "predictions.jsonl"
            path.write_text(json.dumps(row) + "\n", encoding="utf-8")
            return evaluate_predictions_jsonl(path)

    def test_english_derived_or_unknown_glosses_do_not_produce_gloss_wer(self):
        row = {"reference_english": "Hello", "hypothesis_english": "Hello",
               "reference_glosses": ["hello"], "hypothesis_glosses": ["hello"]}
        report = self.evaluate(row)
        self.assertIsNone(report["gloss_wer"])
        self.assertEqual(report["gloss_reference_status"], "unverified")
        self.assertEqual(report["signer_independence"], "not_checked")
        self.assertIsNone(report["semantic_preservation"]["number_preservation_rate"])
        self.assertIsNone(report["semantic_preservation"]["negation_preservation_rate"])

    def test_declared_glosses_report_wer_without_claiming_signer_independence(self):
        row = {"reference_english": "Hello", "hypothesis_english": "Hello",
               "reference_glosses": ["HELLO"], "hypothesis_glosses": ["HELP"],
               "glosses_verified": True, "gloss_provenance": "human reference"}
        report = self.evaluate(row)
        self.assertEqual(report["gloss_wer"], 1.0)
        self.assertEqual(report["substitutions"], 1)
        self.assertEqual(report["signer_independence"], "not_checked")


if __name__ == "__main__":
    unittest.main()
