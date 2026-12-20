"""ACRA's register of business entities from data.gov.sg: 27 CSV files, replaced monthly.

Tables:
    entities  every registered entity as ACRA publishes it today (replaced)
    files     what each loaded file contained (replaced together with entities)
    checks    one row per sync, saying what was found (appended)

ACRA publishes once a month but this runs daily. When nothing is new, only `checks`
is loaded and the other two tables are left alone. Values are kept as published,
including ACRA's "na" for missing; cleaning happens in dbt staging.

Everything is downloaded and checked before anything is loaded, so a failed or
incomplete download leaves the existing tables as they were.

`dango sync acra --full-refresh` does not download an unchanged release again, and it
clears the `checks` history. A load that was interrupted is noticed and repeated.
"""

import hashlib
import json
import os
import tempfile
import time
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Iterator

import dlt
import duckdb
import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.csv as pa_csv
from dlt.sources.helpers import requests

COLLECTION_URL = "https://api-production.data.gov.sg/v2/public/api/collections/2/metadata"
METADATA_URL = "https://api-production.data.gov.sg/v2/public/api/datasets/{id}/metadata"
DOWNLOAD_URL = "https://api-open.data.gov.sg/v1/public/api/datasets/{id}/{step}"

EXPECTED_FILES = 27
# The files of one release are published within minutes of each other.
RELEASE_WINDOW = timedelta(hours=24)
# Closed businesses stay listed, so the register should only grow.
MIN_SHARE_OF_PREVIOUS_ROWS = 0.95
REQUIRED_COLUMNS = {
    "uen",
    "entity_name",
    "entity_type_description",
    "entity_status_description",
    "registration_incorporation_date",
    "postal_code",
    "primary_ssic_code",
    "account_due_date",
    "annual_return_date",
}

# Retries rate limits (429) and server errors, waiting longer each time.
client = requests.Client(
    request_timeout=120, request_max_attempts=8, request_backoff_factor=3, request_max_retry_delay=60
)


def _get(url: str) -> dict[str, Any]:
    """GET JSON from data.gov.sg. The key is optional and raises the rate limit."""
    api_key = os.environ.get("DATA_GOV_SG_API_KEY")
    headers = {"x-api-key": api_key} if api_key else {}
    return client.get(url, headers=headers).json()["data"]


def _letter(name: str) -> str:
    """"ACRA Information on Corporate Entities ('A')" -> "a"."""
    return name.split("('")[1].split("')")[0].lower()


# --- Where the files come from -------------------------------------------------------


def list_published() -> list[dict[str, Any]]:
    """The files data.gov.sg offers now, without downloading them."""
    files = []
    for dataset_id in _get(COLLECTION_URL)["collectionMetadata"]["childDatasets"]:
        metadata = _get(METADATA_URL.format(id=dataset_id))
        files.append(
            {
                "letter": _letter(metadata["name"]),
                "dataset_id": dataset_id,
                "published_at": datetime.fromisoformat(metadata["lastUpdatedAt"]),
            }
        )
    return files


def list_local(folder: Path) -> list[dict[str, Any]]:
    """The same, from a folder with a manifest.json. For tests and recovery only."""
    return [
        {
            "letter": _letter(entry["name"]),
            "dataset_id": entry["dataset_id"],
            "published_at": datetime.fromisoformat(entry["last_updated"]),
            "path": folder / entry["file"],
        }
        for entry in json.loads((folder / "manifest.json").read_text())
        if "dataset_id" in entry
    ]


def download(file: dict[str, Any], folder: Path) -> Path:
    """Download one file: ask data.gov.sg to prepare it, wait for the link, then fetch it."""
    _get(DOWNLOAD_URL.format(id=file["dataset_id"], step="initiate-download"))
    for _ in range(30):
        link = _get(DOWNLOAD_URL.format(id=file["dataset_id"], step="poll-download")).get("url")
        if link:
            break
        time.sleep(5)
    else:
        raise RuntimeError(f"File {file['letter']}: data.gov.sg did not prepare the download")

    path = folder / f"{file['letter']}.csv"
    response = client.get(link, stream=True)  # a storage link: the API key is not sent
    with path.open("wb") as out:
        for chunk in response.iter_content(1 << 20):
            out.write(chunk)
    expected = response.headers.get("Content-Length")
    if expected and not response.headers.get("Content-Encoding"):
        if path.stat().st_size != int(expected):
            raise RuntimeError(f"File {file['letter']}: download was cut short")
    return path


# --- Reading and checking ------------------------------------------------------------


def read_csv(path: Path) -> pa.Table:
    """Read one file with every column as text, exactly as published."""
    with path.open(encoding="utf-8-sig") as handle:
        columns = handle.readline().strip().replace('"', "").split(",")
    return pa_csv.read_csv(
        path,
        parse_options=pa_csv.ParseOptions(newlines_in_values=True),
        convert_options=pa_csv.ConvertOptions(
            column_types={column: pa.string() for column in columns}, strings_can_be_null=False
        ),
    )


def describe(file: dict[str, Any], path: Path) -> dict[str, Any]:
    """Check one downloaded file and summarise it."""
    table = read_csv(path)
    missing = REQUIRED_COLUMNS - set(table.column_names)
    if missing:
        raise RuntimeError(f"File {file['letter']}: columns missing: {sorted(missing)}")
    if table.num_rows == 0:
        raise RuntimeError(f"File {file['letter']}: no rows")
    if pc.any(pc.equal(table["uen"], "")).as_py():
        raise RuntimeError(f"File {file['letter']}: rows without a UEN")
    dates = pc.utf8_slice_codeunits(table["registration_incorporation_date"], 0, 10)
    dates = dates.filter(pc.match_substring_regex(dates, r"^\d{4}-\d{2}-\d{2}$"))
    return {
        "letter": file["letter"],
        "dataset_id": file["dataset_id"],
        "published_at": file["published_at"],
        "row_count": table.num_rows,
        "column_names": ",".join(table.column_names),
        "size_bytes": path.stat().st_size,
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
        "latest_registration": date.fromisoformat(pc.max(dates).as_py()),
    }


def latest_full_month(latest_registration: date) -> date:
    """First day of the last month the data covers to its end.

    Businesses register almost every day, so a file whose newest registration is
    within three days of month end covers that month.
    """
    next_month = (latest_registration.replace(day=1) + timedelta(days=32)).replace(day=1)
    if (next_month - latest_registration).days <= 3:
        return latest_registration.replace(day=1)
    return (latest_registration.replace(day=1) - timedelta(days=1)).replace(day=1)


def already_loaded(warehouse: Path, schema: str) -> dict[str, tuple[datetime, int]]:
    """Dataset ID -> (published_at, rows) for what the warehouse holds in full.

    Empty if nothing is loaded, or if `entities` does not match `files`, which means
    an earlier load was interrupted and must be repeated.
    """
    if not warehouse.exists():
        return {}
    with duckdb.connect(str(warehouse), read_only=True) as connection:
        tables = connection.execute(
            "select table_name from information_schema.tables where table_schema = ?", [schema]
        ).fetchall()
        if not {("entities",), ("files",)} <= set(tables):
            return {}
        files = connection.execute(
            f'select dataset_id, letter, epoch(published_at), row_count from "{schema}".files'
        ).fetchall()
        counts = dict(
            connection.execute(
                f'select source_file, count(*) from "{schema}".entities group by 1'
            ).fetchall()
        )
    if counts != {letter: rows for _, letter, _, rows in files}:
        return {}
    return {
        dataset_id: (datetime.fromtimestamp(published, timezone.utc), rows)
        for dataset_id, _, published, rows in files
    }


# --- The source ----------------------------------------------------------------------


@dlt.source(name="acra", max_table_nesting=0)
def acra(
    letters: list[str] | None = None,
    local_folder: str | None = None,
    warehouse: str = "data/warehouse.duckdb",
    schema: str = "raw_acra",
):
    """ACRA entities.

    letters: load only these files ("a" to "z", "others"), for trying things out.
    local_folder: read saved files instead of downloading. For tests and recovery only.
    warehouse, schema: where Dango stores this source, to see what is already loaded.
    """
    published = list_local(Path(local_folder)) if local_folder else list_published()
    if letters:
        published = [file for file in published if file["letter"] in letters]
    expected = len(letters) if letters else EXPECTED_FILES
    if len(published) != expected:
        raise RuntimeError(f"Expected {expected} ACRA files, found {len(published)}")

    loaded = already_loaded(Path(warehouse), schema)
    times = [file["published_at"] for file in published]
    if {f["dataset_id"]: f["published_at"] for f in published} == {
        dataset_id: published_at for dataset_id, (published_at, _) in loaded.items()
    }:
        result = "unchanged"
    # Part way through a release, some files are new and the newest is fresh. Once a day has passed
    # with no more, it is a late or corrected file instead, so load it. The month check below stops a
    # half-published release from being loaded.
    elif (
        max(times) - min(times) > RELEASE_WINDOW
        and datetime.now(timezone.utc) - max(times) < RELEASE_WINDOW
    ):
        if not loaded:
            raise RuntimeError("ACRA is part way through publishing a release. Try again later.")
        result = "release_in_progress"
    else:
        result = "loaded"

    check = {
        "checked_at": datetime.now(timezone.utc),
        "result": result,
        "file_count": len(published),
        "published_at": max(times),
    }

    @dlt.resource(name="checks", write_disposition="append")
    def checks() -> Iterator[dict[str, Any]]:
        yield check

    if result != "loaded":
        return checks

    temporary = tempfile.TemporaryDirectory(prefix="acra_")
    paths = {
        file["letter"]: file.get("path") or download(file, Path(temporary.name))
        for file in published
    }
    summaries = [describe(file, paths[file["letter"]]) for file in published]

    if len({summary["column_names"] for summary in summaries}) != 1:
        raise RuntimeError("The ACRA files do not all have the same columns")
    row_count = sum(summary["row_count"] for summary in summaries)
    if set(loaded) == {file["dataset_id"] for file in published}:
        previous = sum(rows for _, rows in loaded.values())
        if row_count < previous * MIN_SHARE_OF_PREVIOUS_ROWS:
            raise RuntimeError(f"The new release has {row_count:,} rows, down from {previous:,}")
    # Every file gets new registrations each month, so they must all end in the same one.
    newest = {summary["letter"]: summary["latest_registration"] for summary in summaries}
    if not letters and len({day.replace(day=1) for day in newest.values()}) != 1:
        raise RuntimeError(f"The ACRA files end in different months: {newest}")
    if max(newest.values()) > max(times).date() + timedelta(days=1):
        raise RuntimeError(f"A registration is dated after the files were published: {newest}")
    data_month = latest_full_month(max(summary["latest_registration"] for summary in summaries))
    loaded_at = datetime.now(timezone.utc)

    @dlt.resource(name="entities", write_disposition="replace", primary_key="uen")
    def entities() -> Iterator[pa.Table]:
        assert temporary  # keeps the downloaded files until they are loaded
        for letter, path in paths.items():
            table = read_csv(path)
            table = table.append_column(
                "source_file", pa.array([letter] * table.num_rows, pa.string())
            ).append_column("data_month", pa.array([data_month] * table.num_rows, pa.date32()))
            # `uen` is the key, so mark it as never null to agree with dlt's own schema.
            uen = table.schema.get_field_index("uen")
            yield table.cast(
                table.schema.set(uen, table.schema.field(uen).with_nullable(False))
            )

    @dlt.resource(name="files", write_disposition="replace", primary_key="dataset_id")
    def files() -> Iterator[dict[str, Any]]:
        for summary in summaries:
            yield {**summary, "data_month": data_month, "loaded_at": loaded_at}

    return entities, files, checks
