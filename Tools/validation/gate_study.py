"""Describe a four-station pilot from SpeedApp's attempts CSV (standard library)."""
import argparse
import csv
import math
import statistics
import sys
from collections import Counter, defaultdict

INTERVALS = ("0_5", "5_10", "10_20", "0_10", "0_20")


def load_rows(stream):
    reader = csv.DictReader(stream)
    required = {"run_id", "session_id", "state", "demo", "flags", "athlete", "profile",
                "analysis_version", "pose_model", "gate_equipment"}
    required.update(f"{kind}_{interval}_s" for kind in ("app", "gate") for interval in INTERVALS)
    missing = required.difference(reader.fieldnames or ())
    if missing:
        raise ValueError("Missing columns: " + ", ".join(sorted(missing)))
    seen = set()
    for row in reader:
        if not row["run_id"] or row["run_id"] in seen:
            raise ValueError("Missing or repeated run ID: " + row["run_id"])
        seen.add(row["run_id"])
        yield row


def seconds(row, column):
    if not row[column]:
        return None
    value = float(row[column])
    if not math.isfinite(value) or value <= 0:
        raise ValueError(f"Invalid {column} for {row['run_id']}")
    return value


def summarise(rows):
    """Rows are attempts. Separate equipment, capture profile, model and algorithm versions."""
    cohorts = defaultdict(list)
    counts = Counter()
    for row in rows:
        counts["attempts"] += 1
        if row["demo"] == "true":
            counts["demo"] += 1
            continue
        counts[row["state"]] += 1
        key = tuple(row[k] for k in ("gate_equipment", "profile", "pose_model", "analysis_version"))
        cohorts[key].append(row)
    output = []
    for key, group in sorted(cohorts.items()):
        for interval in INTERVALS:
            for subset in ("all_completed", "unflagged"):
                pairs = []
                subjects = set()
                for row in group:
                    if row["state"] not in ("review", "saved") or (subset == "unflagged" and row["flags"]):
                        continue
                    a = seconds(row, f"app_{interval}_s")
                    g = seconds(row, f"gate_{interval}_s")
                    if a is not None and g is not None:
                        pairs.append(a - g)
                        subjects.add(row["athlete"])
                n = len(pairs)
                mean = statistics.mean(pairs) if pairs else None
                sd = statistics.stdev(pairs) if n > 1 else None
                output.append((*key, interval, subset, len(group), n, len(subjects),
                               mean, statistics.mean(map(abs, pairs)) if pairs else None,
                               mean - 1.96 * sd if sd is not None else None,
                               mean + 1.96 * sd if sd is not None else None))
    return counts, output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("attempts")
    args = parser.parse_args()
    with open(args.attempts, newline="", encoding="utf-8-sig") as stream:
        counts, result = summarise(load_rows(stream))
    print(" ".join(f"{k}={n}" for k, n in sorted(counts.items())), file=sys.stderr)
    writer = csv.writer(sys.stdout)
    writer.writerow(("equipment", "profile", "pose_model", "analysis", "interval_m", "subset",
                     "field_attempts", "paired_n", "athlete_labels", "bias_s", "mae_s",
                     "descriptive_lower_loa_s", "descriptive_upper_loa_s"))
    writer.writerows(result)


if __name__ == "__main__":
    main()
