"""Fail if a source is late with its next update, so a stalled source doesn't go unnoticed.

    python scripts/check_data_age.py

Dango warns when a sync hasn't run. This checks the other case: syncs run, but the publisher has
stopped updating, or has moved the data. The expected dates are in marts.fct_data_dates.

Runs daily from .dango/schedules.yml. When it fails, Dango marks the run as failed and sends an
alert if a webhook is set up.
"""

import os
import sys
import time
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

import duckdb

PROJECT = Path(os.environ.get("DANGO_PROJECT_ROOT") or Path(__file__).resolve().parent.parent)


def connect() -> duckdb.DuckDBPyConnection:
    """Open the warehouse to read, waiting up to five minutes if a sync has it open."""
    for attempt in range(61):
        try:
            return duckdb.connect(str(PROJECT / "data" / "warehouse.duckdb"), read_only=True)
        except duckdb.IOException:
            if attempt == 60:
                raise
            time.sleep(5)
    raise AssertionError


def main() -> None:
    today = datetime.now(ZoneInfo("Asia/Singapore")).date()
    with connect() as con:
        rows = con.execute(
            "select source, covers_up_to, next_expected_by from marts.fct_data_dates order by position"
        ).fetchall()
    if not rows:
        sys.exit("marts.fct_data_dates is empty. Run `dango run`.")
    late = 0
    for source, covers, due in rows:
        overdue = today > due
        late += overdue
        print(f"{'LATE' if overdue else 'ok  '}  {source}: has {covers}, next due by {due}")
    if late:
        sys.exit(f"{late} of {len(rows)} sources are late. Check the publisher's page, then the last sync.")


if __name__ == "__main__":
    main()
