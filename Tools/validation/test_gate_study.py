import io
import unittest

from gate_study import INTERVALS, load_rows, summarise


def attempt(identity, athlete="A", state="saved", demo="false", flagged=False, shift=0.0):
    row = dict(run_id=identity, session_id="s", athlete=athlete, state=state, demo=demo,
               flags="trackingGap" if flagged else "", profile="speed", analysis_version="pilot",
               pose_model="vision", gate_equipment="reference")
    for split in INTERVALS:
        row["app_" + split + "_s"] = str(1.0 + shift)
        row["gate_" + split + "_s"] = "1.0"
    return row


class StudyTests(unittest.TestCase):
    def test_coverage_and_agreement(self):
        rows = [attempt("1", shift=0.125), attempt("2", "B", shift=-0.125, flagged=True),
                attempt("3", state="rejected"), attempt("4", demo="true")]
        counts, records = summarise(rows)
        self.assertEqual(counts["attempts"], 4)
        all_runs, clean = records[:2]
        self.assertEqual(all_runs[6:11], (3, 2, 2, 0.0, 0.125))
        self.assertEqual(clean[6:11], (3, 1, 1, 0.125, 0.125))
        self.assertIsNone(clean[-1])

    def test_partial_and_protocols(self):
        a, b = attempt("1"), attempt("2")
        a["gate_0_20_s"] = ""
        b["profile"] = "detail"
        _, records = summarise([a,b])
        self.assertEqual(len(records), 20)
        self.assertTrue(any(r[4] == "0_20" and r[7] == 0 for r in records))

    def test_bad_input(self):
        with self.assertRaises(ValueError):
            list(load_rows(io.StringIO("run_id\n1\n")))
        row = attempt("1")
        row["gate_0_5_s"] = "nan"
        with self.assertRaises(ValueError):
            summarise([row])
