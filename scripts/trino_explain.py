"""Check that Trino can plan one SQL statement (EXPLAIN only; nothing runs).

Reads the statement on stdin. ``${start_dt}`` and ``${end_dt}`` placeholders are
replaced with a fixed week first. Exit codes:

- ``0``: Trino plans it.
- ``1``: Trino rejects it (a user error such as an unknown column or a type
  mismatch); the error is printed on stdout.
- ``2``: the check itself failed (no connection, auth, timeout); the error is
  printed on stdout. Callers should not blame the SQL for it.

Used by docorder's golden_query job (``GOLDEN_SQL_CHECK``) to reject reference
SQL that does not compile, so the case writer can fix it.

Usage::

    echo "SELECT 1" | uv run --project ~/wbox/tahoepilot python ~/wbox/tahoepilot/scripts/trino_explain.py
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PLACEHOLDERS = {"${start_dt}": "2026-11-01", "${end_dt}": "2026-11-07"}


def main() -> int:
    sql = sys.stdin.read().strip()
    if not sql:
        print("no SQL on stdin")
        return 2
    for placeholder, value in PLACEHOLDERS.items():
        sql = sql.replace(placeholder, value)
    # Run as tahoepilot from anywhere: its packages, .env and config.
    os.chdir(ROOT)
    sys.path.insert(0, str(ROOT))
    try:
        from evals.checks import explain_sql

        error = explain_sql(sql)
    except Exception as exc:  # noqa: BLE001 - a broken check is exit 2, not a bad SQL
        print(f"{type(exc).__name__}: {exc}"[:300])
        return 2
    if not error:
        return 0
    print(error)
    return 1 if error.startswith("TrinoUserError") else 2


if __name__ == "__main__":
    sys.exit(main())
