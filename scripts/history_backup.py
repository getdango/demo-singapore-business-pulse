"""Back up and restore the two tables that can't be downloaded again.

ACRA publishes only its latest register, so int_entity_versions and int_filing_due_months
are the only record of earlier months. Everything else can be rebuilt by syncing.

    python scripts/history_backup.py                     back up, if anything changed
    python scripts/history_backup.py restore FOLDER      put a backup back

Add `--folder PATH` before `restore` to keep backups somewhere else, such as another disk.

Each backup is a folder of Parquet files plus a manifest, and is compared with the
warehouse before it counts as done. Old backups are never deleted. Restoring first saves
what is there now, in a folder starting "before-restore". Both wait for a running sync.

Exits with an error if a backup fails, or if history in the last backup has gone missing.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

import duckdb

from dango.exceptions import DbtLockError
from dango.utils.dbt_lock import DbtLock

SCHEMA = "intermediate"
TABLES = ["int_entity_versions", "int_filing_due_months"]
PROJECT = Path(os.environ.get("DANGO_PROJECT_ROOT") or Path(__file__).resolve().parent.parent)
WAREHOUSE = PROJECT / "data" / "warehouse.duckdb"


def connect(read_only: bool) -> duckdb.DuckDBPyConnection:
    """Open the warehouse, waiting up to a minute if another program has it open."""
    if not WAREHOUSE.exists():
        sys.exit(f"No warehouse at {WAREHOUSE}")
    for attempt in range(13):
        try:
            return duckdb.connect(str(WAREHOUSE), read_only=read_only)
        except duckdb.IOException:
            if attempt == 12:
                raise
            time.sleep(5)
    raise AssertionError


def table_columns(con: duckdb.DuckDBPyConnection, table: str) -> dict[str, str]:
    """Column name -> type, in order. Empty if the table doesn't exist."""
    return dict(
        con.execute(
            "select column_name, data_type from information_schema.columns"
            " where table_schema = ? and table_name = ? order by ordinal_position",
            [SCHEMA, table],
        ).fetchall()
    )


def same_rows(con: duckdb.DuckDBPyConnection, table: str, file: Path) -> bool:
    """Whether the table and the Parquet file hold exactly the same rows."""
    ours, theirs = f"from {SCHEMA}.{table}", f"from read_parquet({quoted(file)})"
    if con.execute(f"select (select count(*) {ours}) <> (select count(*) {theirs})").fetchone()[0]:
        return False
    return not con.execute(
        f"select exists (select * {ours} except all select * {theirs})"
    ).fetchone()[0]


def quoted(path: Path) -> str:
    return "'" + str(path).replace("'", "''") + "'"


def sha256(path: Path) -> str:
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def read_backup(folder: Path) -> dict:
    """Read a backup's manifest and check its files are undamaged."""
    manifest_path = folder / "manifest.json"
    if not manifest_path.exists():
        raise RuntimeError(f"{folder} is not a backup: it has no manifest.json")
    tables = json.loads(manifest_path.read_text())["tables"]
    for table, details in tables.items():
        file = folder / f"{table}.parquet"
        if not file.exists() or sha256(file) != details["sha256"]:
            raise RuntimeError(f"{file} is missing or damaged")
    return tables


def save(con: duckdb.DuckDBPyConnection, tables: list[str], folder: Path) -> None:
    """Copy tables to a new backup folder, checking each copy against the warehouse."""
    partial = folder.with_name(f".partial-{folder.name}")
    partial.mkdir(parents=True)
    try:
        details = {}
        for table in tables:
            file = partial / f"{table}.parquet"
            con.execute(
                f"copy {SCHEMA}.{table} to {quoted(file)} (format parquet, compression zstd)"
            )
            if not same_rows(con, table, file):
                raise RuntimeError(f"The copy of {table} doesn't match the warehouse")
            rows, latest_month = con.execute(
                f"select count(*), max(data_month) from {SCHEMA}.{table}"
            ).fetchone()
            details[table] = {
                "rows": rows,
                "latest_month": str(latest_month),
                "columns": table_columns(con, table),
                "sha256": sha256(file),
            }
        manifest = {"created_at": datetime.now(timezone.utc).isoformat(), "tables": details}
        (partial / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
        partial.rename(folder)  # only a finished backup gets its real name
    finally:
        shutil.rmtree(partial, ignore_errors=True)
    print(f"Backed up to {folder}")
    describe(details)


def describe(tables: dict) -> None:
    for table, details in tables.items():
        print(f"  {table}: {details['rows']:,} rows, up to {details['latest_month'][:7]}")


def new_folder(destination: Path, prefix: str = "") -> Path:
    return destination / f"{prefix}{datetime.now(timezone.utc):%Y%m%dT%H%M%S%fZ}"


def latest_backup(destination: Path, prefix: str = "") -> tuple[Path, dict] | None:
    """The newest undamaged backup. Incomplete and before-restore copies only count if asked for."""
    for manifest in sorted(destination.glob(f"{prefix}[0-9]*/manifest.json"), reverse=True):
        try:
            return manifest.parent, read_backup(manifest.parent)
        except (RuntimeError, ValueError, KeyError) as error:
            print(f"WARNING: skipping a damaged backup: {error}")
    return None


def is_current(con: duckdb.DuckDBPyConnection, found: tuple[Path, dict] | None) -> bool:
    """Whether a backup holds exactly what is in the warehouse now."""
    if not found:
        return False
    folder, tables = found
    return all(
        list(tables[table]["columns"].items()) == list(table_columns(con, table).items())
        and same_rows(con, table, folder / f"{table}.parquet")
        for table in TABLES
    )


def lost_history(con: duckdb.DuckDBPyConnection, table: str, file: Path) -> int:
    """How much of a backup is no longer in the warehouse.

    Counting rows isn't enough: if the table was deleted, dbt rebuilds it from the current
    register, with about as many rows but none of the history.
    """
    if table == "int_entity_versions":  # rows are only ever added
        missing = "before.uen = now.uen and before.published_at = now.published_at"
    else:  # a corrected release replaces its month, with a later published_at
        missing = "before.data_month = now.data_month and before.published_at <= now.published_at"
    return con.execute(
        f"select count(*) from read_parquet({quoted(file)}) as before"
        f" where not exists (select 1 from {SCHEMA}.{table} as now where {missing})"
    ).fetchone()[0]


def backup(con: duckdb.DuckDBPyConnection, destination: Path) -> bool:
    """Back up both tables if anything changed. Returns False if history has gone missing."""
    missing = [table for table in TABLES if not table_columns(con, table)]
    if missing:
        raise RuntimeError(
            f"Not in the warehouse: {', '.join(missing)}. Nothing was backed up."
            " If there is an earlier backup, restore it before running dbt."
        )

    latest = latest_backup(destination)
    if is_current(con, latest):
        print(f"Nothing new since {latest[0]}")
        return True

    lost = {}
    if latest:
        lost = {t: lost_history(con, t, latest[0] / f"{t}.parquet") for t in TABLES}
    if not any(lost.values()):
        save(con, TABLES, new_folder(destination))
        return True

    # Keep this copy apart, so the last complete backup stays the one to compare and restore.
    if not is_current(con, latest_backup(destination, "incomplete-")):
        save(con, TABLES, new_folder(destination, "incomplete-"))
    for table, rows in lost.items():
        if rows:
            print(f"WARNING: {rows:,} backed-up rows of {table} are no longer in the warehouse.")
    print(f"To put them back: python scripts/history_backup.py restore {latest[0]}")
    print('If you removed them on purpose, take "incomplete-" off the new folder\'s name.')
    return False


def restore(folder: Path, destination: Path) -> None:
    """Replace both tables with a backup's, or change nothing."""
    tables = read_backup(folder)
    with connect(read_only=False) as con:
        present = [table for table in tables if table_columns(con, table)]
        if present:
            print("First, saving what is there now.")
            save(con, present, new_folder(destination, "before-restore-"))
        con.execute("begin")
        con.execute(f"create schema if not exists {SCHEMA}")
        for table, details in tables.items():
            file = folder / f"{table}.parquet"
            con.execute(
                f"create or replace table {SCHEMA}.{table} as"
                f" select * from read_parquet({quoted(file)})"
            )
            if table_columns(con, table) != details["columns"] or not same_rows(con, table, file):
                raise RuntimeError(f"{table} didn't restore correctly. Nothing was changed.")
        con.execute("commit")  # an error before this line undoes both tables
    print(f"Restored from {folder}")
    describe(tables)
    print("Now run `dango run` to catch up with the register that is loaded.")


def main() -> None:
    parser = argparse.ArgumentParser(description="Back up or restore the history tables.")
    parser.add_argument("--folder", type=Path, default=PROJECT / "backups" / "history")
    commands = parser.add_subparsers(dest="command")
    commands.add_parser("backup", help="the default")
    commands.add_parser("restore").add_argument("backup_folder", type=Path)
    args = parser.parse_args()
    try:
        with DbtLock(PROJECT, source="script", operation="history backup"):
            if args.command == "restore":
                restore(args.backup_folder.resolve(), args.folder.resolve())
                return
            with connect(read_only=True) as con:
                complete = backup(con, args.folder.resolve())
    except (RuntimeError, DbtLockError, duckdb.Error, OSError) as error:
        sys.exit(f"Failed: {error}")
    if not complete:
        sys.exit(1)


if __name__ == "__main__":
    main()
