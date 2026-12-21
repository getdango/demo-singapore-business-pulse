"""Create or update the Metabase dashboards from scripts/dashboards/*.yml.

    python scripts/load_dashboards.py

Run it after changing a dashboard file, and once on a new server. It updates dashboards in place,
so their links keep working. A dashboard changed by hand in Metabase is overwritten.

These dashboards have filters, text and links, so they are loaded here rather than with
`dango metabase load`. Login and the address come from Dango, so there is no password here.
"""

import csv
import json
import os
import re
import sys
from pathlib import Path

import requests
import yaml
from dango.visualization.dashboard_manager import DashboardManager

PROJECT = Path(__file__).resolve().parent.parent
COLLECTION = "Shared"

# On a server, Dango finds the Metabase login only with this set. Its own service sets it, but a
# command you run yourself doesn't have it.
if PROJECT == Path("/srv/dango/project"):
    os.environ.setdefault("DANGO_CLOUD_MODE", "true")


class Metabase:
    def __init__(self):
        manager = DashboardManager(PROJECT)
        if not manager.session_token:
            sys.exit("Couldn't log in to Metabase. Is Dango running? Try `dango start`.")
        self.url = manager.metabase_url
        self.session = requests.Session()
        self.session.headers["X-Metabase-Session"] = manager.session_token

    def call(self, method, path, body=None):
        response = self.session.request(method, f"{self.url}/api{path}", json=body, timeout=60)
        if not response.ok:
            sys.exit(f"Metabase refused {method} {path}: {response.status_code} {response.text[:500]}")
        return response.json() if response.content else None


def choices(name):
    """Options for a filter, from the industries seed."""
    with open(PROJECT / "dbt/seeds/industries.csv", newline="", encoding="utf-8") as file:
        rows = list(csv.DictReader(file))
    sectors = sorted(row["industry"] for row in rows if row["level"] == "sector")
    industries = sorted(row["industry"] for row in rows if row["level"] == "industry")
    everything = ["All industries", *sectors]
    if name == "industries":
        # A sector and an industry can share a name, so list each name once.
        everything += [name for name in industries if name not in everything]
    return everything


def filters(dashboard):
    return [
        {
            "id": item["id"],
            "slug": item["id"],
            "name": item["name"],
            "type": "string/=",
            "sectionId": "string",
            "isMultiSelect": False,
            "required": True,
            "default": [item["default"]],
            "values_query_type": "list",
            "values_source_type": "static-list",
            "values_source_config": {"values": item.get("values") or choices(item["choices"])},
        }
        for item in dashboard.get("filters", [])
    ]


def card_body(card, dashboard, database_id):
    used = set(re.findall(r"{{\s*(\w+)\s*}}", card["sql"]))
    defaults = {item["id"]: item for item in dashboard.get("filters", [])}
    if unknown := used - set(defaults):
        sys.exit(f"{card['title']}: no filter called {', '.join(sorted(unknown))}")
    return {
        "name": card["title"],
        "description": card.get("note"),
        "display": card["display"],
        "dataset_query": {
            "type": "native",
            "database": database_id,
            "native": {
                "query": card["sql"],
                "template-tags": {
                    name: {
                        "id": name,
                        "name": name,
                        "display-name": defaults[name]["name"],
                        "type": "text",
                        "required": True,
                        "default": defaults[name]["default"],
                    }
                    for name in sorted(used)
                },
            },
        },
        "visualization_settings": card.get("settings", {}),
    }, used


def find_or_create(metabase, dashboards, collection_id):
    """Dashboard name -> Metabase ID. All must exist before any card can link to another."""
    items = metabase.call("GET", f"/collection/{collection_id}/items?models=dashboard&limit=1000")["data"]
    ids = {item["name"]: item["id"] for item in items}
    for dashboard in dashboards:
        if dashboard["name"] not in ids:
            body = {"name": dashboard["name"], "collection_id": collection_id}
            ids[dashboard["name"]] = metabase.call("POST", "/dashboard", body)["id"]
    return ids


def link_settings(link, ids):
    """Clicking `column` opens dashboard `to`, with its filter set to the row's value of `using`."""
    name = link["filter"]
    return {
        "column_settings": {
            json.dumps(["name", link["column"]], separators=(",", ":")): {
                "click_behavior": {
                    "type": "link",
                    "linkType": "dashboard",
                    "targetId": ids[link["to"]],
                    "parameterMapping": {
                        name: {
                            "id": name,
                            "source": {"type": "column", "id": link["using"], "name": link["using"]},
                            "target": {"type": "parameter", "id": name},
                        }
                    },
                }
            }
        }
    }


def load(metabase, dashboard, ids, database_id):
    dashboard_id = ids[dashboard["name"]]
    placed = metabase.call("GET", f"/dashboard/{dashboard_id}")["dashcards"]
    old_cards = {item["card"]["name"]: item for item in placed if item.get("card_id")}

    layout = []
    for number, card in enumerate(dashboard["cards"], start=1):
        column, row, width, height = card["place"]
        position = {"id": -number, "col": column, "row": row, "size_x": width, "size_y": height}
        if "text" in card:
            kind = "heading" if card.get("heading") else "text"
            position |= {
                "card_id": None,
                "visualization_settings": {
                    "text": card["text"],
                    "dashcard.background": False,
                    "virtual_card": {"name": None, "display": kind, "dataset_query": {}, "visualization_settings": {}},
                },
            }
        else:
            body, used = card_body(card, dashboard, database_id)
            old = old_cards.pop(card["title"], None)
            if old:
                card_id = old["card_id"]
                position["id"] = old["id"]
                metabase.call("PUT", f"/card/{card_id}", body)
            else:
                card_id = metabase.call("POST", "/card", body | {"dashboard_id": dashboard_id})["id"]
            position |= {
                "card_id": card_id,
                "parameter_mappings": [
                    {"parameter_id": name, "card_id": card_id, "target": ["variable", ["template-tag", name]]}
                    for name in sorted(used)
                ],
                "visualization_settings": link_settings(card["link"], ids) if "link" in card else {},
            }
        layout.append(position)

    metabase.call(
        "PUT",
        f"/dashboard/{dashboard_id}",
        {
            "description": dashboard["description"],
            "parameters": filters(dashboard),
            "dashcards": layout,
            "width": "fixed",
        },
    )
    # Cards no longer in the file. Archived cards can be restored from Metabase's trash.
    for old in old_cards.values():
        metabase.call("PUT", f"/card/{old['card_id']}", {"archived": True})

    failed = 0
    for item in metabase.call("GET", f"/dashboard/{dashboard_id}")["dashcards"]:
        if item.get("card_id"):
            result = metabase.call("POST", f"/card/{item['card_id']}/query")
            if result.get("status") != "completed":
                failed += 1
                print(f"  {item['card']['name']}: {str(result.get('error'))[:300]}")
    print(f"{dashboard['name']}: {len(layout)} cards, {failed} failing  {metabase.url}/dashboard/{dashboard_id}")
    return failed


def main():
    metabase = Metabase()
    databases = [item for item in metabase.call("GET", "/database")["data"] if item["engine"] == "duckdb"]
    collections = [item for item in metabase.call("GET", "/collection") if item["name"] == COLLECTION]
    if len(databases) != 1 or len(collections) != 1:
        sys.exit(f"Expected one DuckDB database and one '{COLLECTION}' collection in Metabase.")
    paths = sorted((PROJECT / "scripts/dashboards").glob("*.yml"))
    dashboards = [yaml.safe_load(path.read_text(encoding="utf-8")) for path in paths]
    ids = find_or_create(metabase, dashboards, collections[0]["id"])
    failed = sum(load(metabase, dashboard, ids, databases[0]["id"]) for dashboard in dashboards)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
