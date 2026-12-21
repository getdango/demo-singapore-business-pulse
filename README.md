# Singapore Business Pulse

Which industries in Singapore are getting easier or harder to do business in, and what changed this month?

This project answers that from public government data, refreshed on a schedule. It is also a worked example of
[Dango](https://github.com/getdango/dango), an open-source data platform for small teams.

It describes conditions across whole industries. It suggests what to check, but it doesn't predict closures, rate single businesses
or tell anyone what to do.

## What it shows

Figures to November 2026. The dashboards have the rest, and refresh themselves.

- **Food and beverage has the most measures getting harder.** Over a year, operating profit fell 10%, labour cost per unit of output rose 3%, and there
  are 3% more businesses while sales after inflation fell 1%. None got easier.
- **Restaurants are sharing less spending.** Since the end of 2010 the number of restaurant businesses has risen 81%, while sales
  after inflation have fallen 39%, about half of it before COVID. In current prices the fall looks like only 8%.
- **Restaurant closures rose this year.** They were up 21% from July to November, while the economy's fell 5%. One year isn't a trend yet.
- **Most other sectors are growing after inflation.** Manufacturing and wholesale trade improved on the most measures.
- **Not every jump is real.** New industry codes arrived in May 2026. Three of this month's 21 flags on openings may only be
  businesses choosing a different label, and they are marked.

![The first dashboard: a short summary, key numbers, and a table of sectors coloured orange for harder and blue for easier](docs/images/this-month.jpg)

## Where to look

With Dango running, everything is at http://localhost:8810. Start with the first dashboard and follow the links.

| Open | To see |
| --- | --- |
| **1. This month** | What changed, and which sectors are getting easier or harder |
| **2. One industry** | How one industry compares, what to check before opening, supplying or lending, and the history behind it |
| **3. Compare industries** | Where demand is keeping up with the number of businesses |
| **4. Survival and stress** | How long businesses last, and who is filing late |
| `restaurants` notebook | The restaurant story, with assumptions you can change |
| `label_changes` notebook | Why some jumps are marked as a change of label |
| `method_tests` notebook | Whether the method works on past data |

| One industry | Survival and stress |
| --- | --- |
| ![Food and beverage compared with the whole economy, with what to check](docs/images/one-industry.jpg) | ![Share of businesses still open by the year they started](docs/images/survival-and-stress.jpg) |

The written insights and advice are built by the models from the latest figures, so they change with the data. Tests check that every
number in them matches the tables.

## How it works

```
government data → raw → staging → intermediate → marts → dashboards and notebooks
                  load   clean     combine        answer   explain
```

| Part | Where |
| --- | --- |
| Sources and their settings | `.dango/sources.yml`, `custom_sources/` |
| Models, tests and descriptions | `dbt/models/` |
| Industry groupings and code titles | `dbt/seeds/` |
| Limits and thresholds | `vars` in `dbt/dbt_project.yml` |
| When things run | `.dango/schedules.yml` |
| Alerts on unusual figures | `.dango/monitors.yml` |
| Dashboards, as files | `scripts/dashboards/` |
| Late-source check, dashboard loader, history backup | `scripts/` |
| Analysis | `notebooks/` |
| Datasets and licences | `DATA_SOURCES.md` |

## Running it

You need Python 3.11, Docker and about 4 GB of free memory for the first load. No keys or accounts are needed. Clone this repo, then run
these from its folder:

```bash
python3.11 -m venv venv && source venv/bin/activate
pip install getdango==1.0.15 -r requirements.txt

# Create your login. Do this first, or Metabase isn't set up. It prints a temporary password.
dango migrate run
dango auth add-user you@example.com --role admin --password

dango sync                           # 15 to 20 minutes. Ends with an error, see below
dango run                            # loads the code lists and builds everything
dango start
python scripts/load_dashboards.py
```

Then open http://localhost:8810.

The first `dango sync` stops at the models that need the code lists in `dbt/seeds/`. The data is loaded by then, and `dango run` finishes
the job. Later syncs need nothing extra.

These steps were tested from a fresh clone on a Mac, and gave the same figures. A server running Ubuntu also gave the same figures.
Windows hasn't been tried.

- **Ports:** if one is taken, change it in both `.dango/project.yml` and `docker-compose.yml`.
- **Schedules:** data.gov.sg limits how fast you can download without a key. Put a free one in `.env` as `DATA_GOV_SG_API_KEY` before
  relying on the schedules.
- **History:** ACRA publishes only its latest register. Month-to-month changes and late filing history start with the first month you load.
- **Dashboards:** after changing a dashboard file, run the loader again. Changes made in Metabase are overwritten.

## Deploying it

Follow Dango's guide to [using your own server](https://docs.getdango.dev/deployment/byos). It needs Ubuntu, 8 GB of memory and a web
address. This part covers only what is particular to this project.

First put a free [data.gov.sg key](https://data.gov.sg) in `.env` as `DATA_GOV_SG_API_KEY`, and commit your changes. Then:

```bash
dango deploy --domain your.address.example     # choose "own server" when asked
dango remote push --yes                        # also installs the Python packages this project adds

# About 30 minutes in all. Each ends with an error the first time, as above
for source in mom ura singstat acra; do dango remote sync $source --wait; done
```

Next, log in to the server as root and build everything once:

```bash
cd /srv/dango/project
sudo -u dango -H /srv/dango/venv/bin/dango run
sudo -u dango -H /srv/dango/venv/bin/python scripts/load_dashboards.py
```

From then on the schedules keep it up to date. To change something, commit it and run `dango remote push`. If you changed a dashboard
file, run the loader on the server again.

**Backups:** `dango remote backup enable` makes one a day, but keeps only the newest, on the same server. ACRA's month-to-month changes
can't be downloaded again, so save a copy elsewhere after each monthly release:

```bash
dango remote backup download --from-server -o backups/server.tar.gz
```

Backups stop the site for a few minutes at 02:00 in the server's own time zone. Set that to UTC, so they don't meet a scheduled load.

## When it updates

| Source | Checked | Published |
| --- | --- | --- |
| ACRA business register | Daily | Monthly, mid-month |
| SingStat | Daily | Monthly and quarterly |
| MOM and URA | Mondays | Quarterly |
| Is any source late? | Daily | `scripts/check_data_age.py` fails if one is |

Schedules only run while Dango is running. A missed run happens once when it starts again. Failures show in Dango, but
nobody is told unless you add a webhook in `.dango/schedules.yml`.

## What to know before quoting a figure

- **Businesses aren't outlets.** One business can run many shops, or none.
- **Industry is what a business lists today.** ACRA publishes no history, so earlier years use today's label.
- **The newest month is provisional.** ACRA's register is usually a few percent short for it.
- **Closures are distorted** from December 2024 to June 2025, when ACRA paused and then caught up on removals, and by a clean-up in March
  2026. Comparisons skip those months, but 12-month totals include them.
- **Inflation:** sales and output are after inflation. Profits and receipts are in current prices, and receipts aren't rated.
- **Output isn't sales.** Outside retail and F&B there are no sales figures, so we use real GDP, which counts value added.
- **Wider groups:** many industries have no demand or cost figures of their own and show their group's. The dashboards say so.
- **Addresses** are registered offices. About a third of new businesses use one of 66 shared office postal codes.
- **Crowding doesn't predict closures.** We tested it, and the link was too weak to use as a warning.

Select the **i** on any chart for the rules behind it.

## What Dango did, and what we wrote

We spent our time on the questions and the data. Dango ran everything around them.

| | Dango did | We wrote |
| --- | --- | --- |
| **Setup** | Set up and started the database, dbt, Metabase, logins and web pages with one command | Settings, and three commands to load this project |
| **Loading** | Ran each load, remembered where it got to, and swapped new data in only when complete | Sources for ACRA and SingStat, whose formats don't suit a ready-made connector. MOM and URA needed settings only |
| **Models** | Rebuilt and tested only what depends on the new data, in the right order | The models and the decisions in them, in standard dbt |
| **Running** | Schedules, retries, catch-up after downtime and a history of every run | Five schedules and a late-source check |
| **Looking** | Served dashboards and notebooks behind one login, and refreshed Metabase after each build | The dashboards, and a script that loads them from files |

An AI agent could write Dango's column too, but then you would own it: building it, testing it and fixing it when something changes. We
haven't measured how much work that is.

### See it at work

| Page | What to look at |
| --- | --- |
| **Sources** | Last load, rows and schedule for each source. Load one with a click |
| **Catalog** | Every table with its description, tests and last update. **Lineage** draws the path from source to final table |
| **Schedules** | Next run and the result of the last one |
| **Logs** | What ran, when, and what went wrong |

### What happens when something goes wrong

We tried each of these on a copy of the project.

| What went wrong | What happened |
| --- | --- |
| A file was missing, half published, from the wrong month or had impossible dates | Our source stopped the load. Dango kept the last good data, so the dashboards still worked |
| A download failed | The same, and the next run picked it up |
| Dango was off when a load was due | It ran once when Dango started again |
| A new month arrived with 5,454 known changes | All were found, with none extra. Loading the month again changed nothing |
| The whole project was rebuilt in an empty folder | Every final table came back the same, row for row, in about 13 minutes |

## Data sources

Public data from ACRA, the Singapore Department of Statistics, the Ministry of Manpower and the Urban Redevelopment Authority, mostly
through [data.gov.sg](https://data.gov.sg). This project isn't affiliated with any of them.

[DATA_SOURCES.md](DATA_SOURCES.md) lists every dataset and its licence.

## Licence

The code is under the [Apache License 2.0](LICENSE), the same as Dango. The data is not: see [DATA_SOURCES.md](DATA_SOURCES.md).
