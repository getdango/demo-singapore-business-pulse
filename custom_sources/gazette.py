"""Strike-off dates from ACRA's Final Gazette: PDF notices published since 2020.

ACRA's open data says a company is struck off but not when. The gazette lists each
company and LLP with its date. Sole proprietors, partnerships and companies that were
wound up are not in it, and notices for investment funds (VCCs) are skipped because
those are not in ACRA's open data.

Tables:
    struck_off  one row per entity and strike-off date
    documents   one row per PDF: how many entities it listed, and any problem reading it

Each sync reads only documents it has not read before. A document with a problem is
recorded and tried again next time, so it never blocks the others.
"""

import html
import io
import logging
import re
from datetime import date, datetime, timezone
from typing import Any, Iterator
from urllib.parse import quote

import dlt
from dlt.sources.helpers import requests
from pypdf import PdfReader

SITE = "https://www.acra.gov.sg"
INDEX_URL = f"{SITE}/resources/gazettes/final-gazette/"

# A document is a run of blocks: legal basis (since February 2026), date, count, then rows.
PATTERN = re.compile(
    r"Struck\s+Off\s+Date(?:\s*&\s*Time)?\s*:?\s*(?P<day>\d{1,2})\s*(?P<month>[A-Za-z]{3})[a-z]*\s*(?P<year>\d{4})"
    r"|No\.?\s+of\s+(?:Compan\w+|Limited\s+Liability\s+Partnerships?|LLPs)\s*:?\s*(?P<count>[\d,]+)"
    r"|STRIKING\s+OFF\s+UNDER\s+(?P<section>S\d+[A-Z]*)"
    r"|\b(?P<uen>\d{8,9}[A-Z]|[TSR]\d{2}[A-Z]{2}\d{4}[A-Z])\b",
    re.IGNORECASE,
)

logging.getLogger("pypdf").setLevel(logging.ERROR)  # it warns about harmless PDF flaws
client = requests.Client(request_timeout=90, request_max_attempts=5, request_backoff_factor=2)


def _get(url: str) -> requests.Response:
    return client.get(quote(url, safe=":/%()"), headers={"User-Agent": "singapore-business-pulse"})


def list_documents() -> list[dict[str, Any]]:
    """Every company and LLP notice linked from ACRA's yearly pages."""
    years = sorted(set(re.findall(r"struck-off-final-gazette-(\d{4})", _get(INDEX_URL).text)))
    if not years:
        raise RuntimeError("ACRA's Final Gazette page has changed: no yearly pages found")
    documents = {}
    for year in years:
        page = _get(f"{INDEX_URL}struck-off-final-gazette-{year}/").text
        for link, text in re.findall(r'<a[^>]+href="([^"]+)"[^>]*>(.*?)</a>', page, re.DOTALL):
            url = html.unescape(link)
            name = url.rsplit("/", 1)[-1].lower()
            if not name.endswith(".pdf") or "gazette/" in url or re.search(r"vcc|[-_]sf[-_s]", name):
                continue
            title = " ".join(html.unescape(re.sub(r"<[^>]+>", "", text)).split())
            documents[url] = {
                "url": url,
                "page_year": int(year),
                "title": title.split(" [PDF")[0],
            }
    return list(documents.values())


def parse(text: str) -> tuple[list[dict[str, Any]], int, int]:
    """Read the notices in one document.

    Returns the rows, the total ACRA printed, and how many blocks list a different
    number from the one printed. Those are usually ACRA's typing errors.
    """
    blocks: list[dict[str, Any]] = []
    section = None
    for match in PATTERN.finditer(text):
        if match["section"]:
            section = match["section"].upper()
        elif match["day"]:
            struck_off = datetime.strptime(
                f"{match['day']} {match['month']} {match['year']}", "%d %b %Y"
            ).date()
            blocks.append({"date": struck_off, "section": section, "printed": None, "uens": []})
        elif not blocks:
            raise ValueError("an entity or count appears before any date")
        elif match["count"]:
            blocks[-1]["printed"] = int(match["count"].replace(",", ""))
        else:
            blocks[-1]["uens"].append(match["uen"].upper())
    rows = [
        {"uen": uen, "struck_off_date": block["date"], "legal_section": block["section"]}
        for block in blocks
        for uen in block["uens"]
    ]
    mismatched = sum(block["printed"] != len(block["uens"]) for block in blocks)
    return rows, sum(block["printed"] or 0 for block in blocks), mismatched


def read_document(document: dict[str, Any]) -> dict[str, Any]:
    """Download and read one PDF."""
    rows: list[dict[str, Any]] = []
    printed = mismatched = pages = 0
    problem = None
    content = _get(document["url"]).content
    try:
        reader = PdfReader(io.BytesIO(content))
        pages = len(reader.pages)
        rows, printed, mismatched = parse("\n".join(page.extract_text() for page in reader.pages))
        if not rows:
            problem = "no entities found (it may be a scanned image)"
        elif any(row["struck_off_date"].year != document["page_year"] for row in rows):
            problem, rows = "a date falls outside the year of the page it is on", []
    except Exception as error:  # one unreadable PDF must not stop the rest
        problem, rows = f"{type(error).__name__}: {error}"[:300], []
    return {
        **document,
        "page_count": pages,
        "entity_count": len(rows),
        "printed_count": printed,
        "mismatched_blocks": mismatched,
        "problem": problem,
        "read_at": datetime.now(timezone.utc),
        "rows": rows,
    }


@dlt.source(name="gazette", max_table_nesting=0)
def gazette(page_years: list[int] | None = None):
    """Strike-off notices. page_years limits the load to some years, for trying things out."""

    @dlt.resource(name="new_documents", selected=False)
    def new_documents() -> Iterator[dict[str, Any]]:
        already_read = dlt.current.source_state().setdefault("documents_read", [])
        for document in list_documents():
            if document["url"] in already_read:
                continue
            if page_years and document["page_year"] not in page_years:
                continue
            result = read_document(document)
            if not result["problem"]:
                already_read.append(document["url"])
            yield result

    @dlt.transformer(
        name="documents",
        data_from=new_documents,
        write_disposition="merge",
        primary_key="url",
        columns={"problem": {"data_type": "text"}},
    )
    def documents(document: dict[str, Any]) -> dict[str, Any]:
        return {key: value for key, value in document.items() if key != "rows"}

    @dlt.transformer(
        name="struck_off",
        data_from=new_documents,
        write_disposition="merge",
        primary_key=("uen", "struck_off_date"),
        columns={"legal_section": {"data_type": "text"}},
    )
    def struck_off(document: dict[str, Any]) -> list[dict[str, Any]]:
        return [{**row, "document_url": document["url"]} for row in document["rows"]]

    return documents, struck_off
