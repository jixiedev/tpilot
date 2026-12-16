"""Import the metric catalog and its models from docorder's ``model_assign`` output.

Inputs:

- ``--assign-dir``: docorder ``examples/data-governance/model_assign/runs/.staging`` with
  ``final_root.csv``, ``root_member.csv`` and ``root_member_assign.json``: the ontology
  (Hive roots and members plus the ones the Tableau models added) and the placement of every
  metric of the Hive and Tableau models on it, each model tagged ``kind: hive|tableau``.
- ``--models-dir``: data-governance ``semantic_layer/models``, with ``hive/<db>/<model>`` and
  ``tableau/<project>/<workbook>/<model>`` (``.yml`` and ``.sql``).

Outputs:

- ``config/metrics/``: the three files, copied as they are (one catalog for both kinds).
- ``semantic_models/hive_models/<db>/<model>.{yml,sql}``: every Hive model in the catalog,
  copied (added or refreshed; other Hive models there are kept).
- ``semantic_models/bi-models/semantic_bi/<model>.{yml,sql}``: every Tableau model in the
  catalog, flat; this folder is rewritten, so it holds exactly the catalog's Tableau models.

Usage::

    uv run python scripts/import_semantic_layer.py \\
        --assign-dir ~/sbox/docorder/examples/data-governance/model_assign/runs/.staging \\
        --models-dir ~/wbox/data-governance/semantic_layer/models
"""

from __future__ import annotations

import argparse
import json
import shutil
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
METRICS_DIR = ROOT / "config" / "metrics"
HIVE_DIR = ROOT / "semantic_models" / "hive_models"
TABLEAU_DIR = ROOT / "semantic_models" / "bi-models" / "semantic_bi"
FILES = ("final_root.csv", "root_member.csv", "root_member_assign.json")


def _copy_model(source: Path, target_dir: Path, name: str) -> None:
    yml = source.with_suffix(".yml")
    if not yml.is_file():
        raise SystemExit(f"no model file {yml}")
    target_dir.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(yml, target_dir / f"{name}.yml")
    sql = source.with_suffix(".sql")
    if sql.is_file():
        shutil.copyfile(sql, target_dir / f"{name}.sql")


def run(assign_dir: Path, models_dir: Path) -> Counter:
    missing = [name for name in FILES if not (assign_dir / name).is_file()]
    if missing:
        raise SystemExit(f"{assign_dir} lacks {missing}; run docorder's model_assign first")
    models = json.loads((assign_dir / "root_member_assign.json").read_text(encoding="utf-8"))["models"]

    METRICS_DIR.mkdir(parents=True, exist_ok=True)
    for name in FILES:
        shutil.copyfile(assign_dir / name, METRICS_DIR / name)

    if TABLEAU_DIR.exists():
        shutil.rmtree(TABLEAU_DIR)
    counts: Counter = Counter()
    for model in models:
        source = models_dir / model["path"]
        if model["kind"] == "hive":
            _copy_model(source, HIVE_DIR / model["database"], model["model"])
        elif model["kind"] == "tableau":
            _copy_model(source, TABLEAU_DIR, model["model"])
        else:
            raise SystemExit(f"{model['model']}: unknown kind {model['kind']!r}")
        counts[model["kind"]] += 1
    return counts


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("--assign-dir", type=Path, required=True)
    parser.add_argument("--models-dir", type=Path, required=True)
    args = parser.parse_args()
    counts = run(args.assign_dir.expanduser(), args.models_dir.expanduser())
    print(
        f"catalog -> {METRICS_DIR.relative_to(ROOT)}; "
        f"{counts['hive']} Hive models -> {HIVE_DIR.relative_to(ROOT)}, "
        f"{counts['tableau']} Tableau models -> {TABLEAU_DIR.relative_to(ROOT)}"
    )


if __name__ == "__main__":
    main()
