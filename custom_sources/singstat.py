"""SingStat time series from data.gov.sg, loaded as rows instead of columns.

SingStat publishes each table with one column per month or quarter, so every
release adds a column. This source turns those columns into rows while loading:
a new month adds rows, and the table shape never changes.

Tables:
    observations  one row per dataset, series and period
    datasets      one row per dataset, with its name and last update time

Both are replaced on every sync. All datasets are downloaded before anything is
loaded, so a failed download leaves the existing tables as they were.
"""

import os
import re
from datetime import date, datetime, timezone
from typing import Any, Iterator

import dlt
from dlt.sources.helpers import requests

DATA_URL = "https://data.gov.sg/api/action/datastore_search"
METADATA_URL = "https://api-production.data.gov.sg/v2/public/api/datasets/{dataset_id}/metadata"
ROW_LIMIT = 1000

MONTHS = {
    name: number
    for number, name in enumerate(
        ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], 1
    )
}
MISSING = {"", "na", "n.a.", "-", "nan"}


# Retries rate limits (429) and server errors, waiting longer each time.
client = requests.Client(
    request_timeout=60, request_max_attempts=7, request_backoff_factor=2, request_max_retry_delay=60
)


def _get(url: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
    """GET JSON from data.gov.sg. The key is optional and raises the rate limit."""
    api_key = os.environ.get("DATA_GOV_SG_API_KEY")
    headers = {"x-api-key": api_key} if api_key else {}
    return client.get(url, params=params, headers=headers).json()


def parse_period(label: str) -> tuple[str, date] | None:
    """Return (frequency, first day of the period), or None if it is not a period column."""
    if match := re.fullmatch(r"(\d{4})([A-Z][a-z]{2})", label):
        if match[2] in MONTHS:
            return "month", date(int(match[1]), MONTHS[match[2]], 1)
    if match := re.fullmatch(r"(\d{4})([1-4])Q", label):
        return "quarter", date(int(match[1]), 3 * int(match[2]) - 2, 1)
    if re.fullmatch(r"\d{4}", label):
        return "year", date(int(label), 1, 1)
    return None


def parse_value(raw: Any) -> float | None:
    """Return the number, or None for SingStat's missing markers. Anything else is an error."""
    if raw is None or str(raw).strip().lower() in MISSING:
        return None
    return float(str(raw).replace(",", ""))


def unpivot(dataset: str, records: list[dict[str, Any]]) -> Iterator[dict[str, Any]]:
    """Turn one wide SingStat table into one row per series and period.

    Indentation in the series name shows the hierarchy (4 spaces a level). The same
    name can appear under two parents, so each row also carries its full path.
    """
    parents: list[str] = []
    for record in sorted(records, key=lambda row: int(row["_id"])):
        label = record["DataSeries"]
        series = label.strip()
        level = (len(label) - len(label.lstrip())) // 4
        parents = parents[:level] + [series]
        path = " > ".join(parents)
        for column, raw in record.items():
            period = parse_period(column)
            if period is None:
                continue
            frequency, period_start = period
            yield {
                "dataset": dataset,
                "series_number": int(record["_id"]),
                "series": series,
                "series_path": path,
                "series_level": level,
                "frequency": frequency,
                "period_start": period_start,
                "period_label": column,
                "value": parse_value(raw),
            }


def fetch(dataset: str, dataset_id: str) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    """Download one dataset and check that it is complete."""
    metadata = _get(METADATA_URL.format(dataset_id=dataset_id))["data"]
    result = _get(DATA_URL, {"resource_id": dataset_id, "limit": ROW_LIMIT})["result"]
    records = result["records"]
    if not records or len(records) != int(result["total"]):
        raise RuntimeError(f"{dataset}: got {len(records)} of {result['total']} series")
    rows = list(unpivot(dataset, records))
    if not rows:
        raise RuntimeError(f"{dataset}: no month, quarter or year columns found")
    summary = {
        "dataset": dataset,
        "dataset_id": dataset_id,
        "name": metadata["name"],
        "agency": metadata.get("managedBy"),
        "last_updated_at": metadata.get("lastUpdatedAt"),
        "series_count": len(records),
        "latest_period": max(row["period_start"] for row in rows if row["value"] is not None),
        "checked_at": datetime.now(timezone.utc),
    }
    return summary, rows


@dlt.source(name="singstat")
def singstat(datasets: dict[str, str]):
    """SingStat tables. `datasets` maps a short name to its data.gov.sg dataset ID."""
    downloaded = [fetch(name, dataset_id) for name, dataset_id in datasets.items()]

    @dlt.resource(
        name="observations",
        write_disposition="replace",
        primary_key=["dataset", "series_number", "period_start"],
        columns={"value": {"data_type": "double"}, "period_start": {"data_type": "date"}},
    )
    def observations() -> Iterator[list[dict[str, Any]]]:
        for _, rows in downloaded:
            yield rows

    @dlt.resource(name="datasets", write_disposition="replace", primary_key="dataset")
    def dataset_list() -> Iterator[dict[str, Any]]:
        for summary, _ in downloaded:
            yield summary

    return observations, dataset_list
