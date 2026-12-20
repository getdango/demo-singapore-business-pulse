"""Does the method work? Four tests on past data, run before building any dashboard."""

import marimo

app = marimo.App(width="medium")


@app.cell
def intro():
    import marimo as mo

    mo.md(
        """
# Does the method work?

Four tests on past data, run before building any dashboard.

1. Does crowding lead to more closures later?
2. Would simple trend rules have caught events we know happened?
3. Do our opening counts match SingStat's, industry by industry?
4. Do late filings come before a company is struck off?

**Verdict (data to November 2026)**

| Test | Result |
| --- | --- |
| 1. Crowding | **Too weak to use as a warning.** No link in retail and F&B, and only small or fragile ones elsewhere |
| 2. Trend rules | **Work**, once each industry is compared with the whole economy |
| 3. Matching SingStat | **Yes**, within 10% for every industry of some size |
| 4. Late filings | **Yes for single companies.** Not shown to predict which industries will struggle |
"""
    )
    return (mo,)


@app.cell
def setup():
    import os
    from pathlib import Path

    import duckdb
    import numpy as np
    import pandas as pd

    conn = duckdb.connect(
        os.environ.get("DANGO_NOTEBOOK_DB_PATH", "data/warehouse.duckdb"),
        config={"access_mode": "read_only"},
    )
    return Path, conn, np, pd


@app.cell
def about_crowding(mo):
    mo.md(
        """
## 1. Does crowding lead to more closures?

Definitions were fixed before looking at any outcome:

- **Crowded:** openings in a calendar year up at least 10% on the year before, while sales
  (or operating surplus, for broad sectors) were flat or falling. For all industries together
  there are no sales figures, so there it means openings up at least 10%. Sales are after inflation.
- **Outcomes:** the closure rate one, two and three years later, and the share of that year's new
  businesses still open today.
- **Comparison:** each industry against its own normal level and against other industries in the
  same year, so recessions and naturally high-churn industries don't create a false result.

One correction came after a first look: rates for years two and three now divide by the businesses active
when that year began. Before, they counted closures of businesses opened after the crowded year, which
inflated the effect.

The range is a 95% interval from resampling industries. If it spans zero, there's no clear effect.
Closures from December 2024 to June 2025 were distorted for every industry, so one version leaves
out outcomes from 2024 on.
"""
    )
    return


@app.cell
def crowding_data(conn):
    years = conn.execute(
        """
        with months as (
            select *,
                avg(sales_volume) over last_12 as sales,
                count(sales_volume) over last_12 as sales_months,
                avg(operating_surplus) over last_12 as surplus,
                count(operating_surplus) over last_12 as surplus_months
            from intermediate.int_industry_month
            window last_12 as (partition by industry_id order by month rows 11 preceding)
        ),
        december as (select *, year(month) as year from months where month(month) = 12),
        survival as (
            select industry_id, year(registered_on) as year, 100 * avg((status_group = 'live')::int) as still_open
            from (
                select registered_on, status_group, industry_id from intermediate.int_entities_current
                union all
                select registered_on, status_group, sector_id from intermediate.int_entities_current
            )
            group by all
        )
        select now.industry_id, now.industry, now.level, now.year, now.openings_12m as openings,
            now.openings_12m / nullif(before.openings_12m, 0) - 1 as openings_growth,
            case when now.sales_months = 12 and before.sales_months = 12 then now.sales / before.sales - 1 end as sales_growth,
            case when now.surplus_months = 12 and before.surplus_months = 12 and before.surplus > 0
                then now.surplus / before.surplus - 1 end as surplus_growth,
            -- Each year's closures over the businesses active when that year began.
            100 * year1.closures_12m / now.active_estimate as rate1,
            100 * year2.closures_12m / year1.active_estimate as rate2,
            100 * year3.closures_12m / year2.active_estimate as rate3,
            case when now.year <= 2023 then survival.still_open end as still_open
        from december as now
        left join december as before on before.industry_id = now.industry_id and before.year = now.year - 1
        left join december as year1 on year1.industry_id = now.industry_id and year1.year = now.year + 1
        left join december as year2 on year2.industry_id = now.industry_id and year2.year = now.year + 2
        left join december as year3 on year3.industry_id = now.industry_id and year3.year = now.year + 3
        left join survival on survival.industry_id = now.industry_id and survival.year = now.year
        where now.year between 2011 and 2024
        """
    ).fetchdf()
    return (years,)


@app.cell
def effect_function(np):
    def effect(data, outcome, repeats=2000):
        """Difference in an outcome after a crowded year, net of industry and year averages."""
        data = data[["crowded", outcome, "industry_id", "year"]].dropna()
        industry = data.industry_id.astype("category").cat.codes.to_numpy()
        year = data.year.astype("category").cat.codes.to_numpy()

        def net(values):
            values = values.astype(float).copy()
            for _ in range(200):
                for group in (industry, year):
                    values -= (np.bincount(group, values) / np.bincount(group))[group]
            return values

        x, y = net(data.crowded.to_numpy()), net(data[outcome].to_numpy())
        random, count, draws = np.random.default_rng(1), industry.max() + 1, []
        for _ in range(repeats):
            weight = np.bincount(random.integers(0, count, count), minlength=count)[industry]
            if (weight * x * x).sum() > 0:
                draws.append((weight * x * y).sum() / (weight * x * x).sum())
        low, high = np.percentile(draws, [2.5, 97.5])
        return (x @ y) / (x @ x), low, high, int(data.crowded.sum())

    return (effect,)


@app.cell
def crowding_results(effect, mo, pd, years):
    industries = years[years.level == "industry"]
    sectors = years[years.level == "sector"]
    groups = {
        "Retail and F&B categories (sales)": industries[industries.sales_growth.notna() & (industries.openings >= 30)].assign(
            crowded=lambda d: ((d.openings_growth >= 0.1) & (d.sales_growth <= 0)).astype(float)
        ),
        "Broad sectors (operating surplus)": sectors[sectors.surplus_growth.notna() & (sectors.openings >= 30)].assign(
            crowded=lambda d: ((d.openings_growth >= 0.1) & (d.surplus_growth <= 0)).astype(float)
        ),
        "All industries (openings only)": industries[industries.openings >= 100].assign(
            crowded=lambda d: (d.openings_growth >= 0.1).astype(float)
        ),
    }
    groups["Broad sectors, without transport"] = groups["Broad sectors (operating surplus)"].query("industry_id != 'transport'")
    outcomes = {"rate1": 1, "rate2": 2, "rate3": 3}
    rows = []
    for name, data in groups.items():
        for outcome, ahead in outcomes.items():
            for version, used in (("all years", data), ("outcomes before 2024", data[data.year + ahead < 2024])):
                change, low, high, cases = effect(used, outcome)
                rows.append([name, f"Closure rate, year {ahead}", version, change, low, high, cases])
        change, low, high, cases = effect(data, "still_open")
        rows.append([name, "Still open today", "all years", change, low, high, cases])
    crowding = pd.DataFrame(rows, columns=["Group", "Outcome", "Version", "Effect (points)", "Low", "High", "Crowded cases"]).round(2)
    crowding["Clear effect?"] = ((crowding.Low > 0) | (crowding.High < 0)).map({True: "yes", False: "no"})
    mo.vstack([mo.ui.table(crowding, selection=None, page_size=30)])
    return crowding, groups


@app.cell
def crowding_reading(mo):
    mo.md(
        """
**Reading it**

- **Retail and F&B, the only place with real sales figures: nothing.** No outcome shows a clear effect.
- **Broad sectors show more closures for a year or two, but on 12 cases at most.** Without transport, where
  ride-hailing set off a boom and then a clear-out, the first-year effect falls from 1.4 points to 0.4.
  Some versions still show an effect after that, on 6 to 11 cases. It's gone by the third year.
- **Across all industries, a jump in openings is followed by slightly more closures** two to three years
  later, about half a point on a closure rate of about 10%. Larger jumps don't show a larger effect, so it's
  too weak to act on.

**So:** the dashboards can say an industry is getting crowded. They must not say that closures will follow.

Limits: there are few crowded cases, many comparisons, and ACRA lists businesses under today's
industry rather than the one they opened in. This doesn't show that no link exists, only that it's not
strong or steady enough to warn people with.
"""
    )
    return


@app.cell
def dose(effect, groups, mo, pd, years):
    _industries = years[(years.level == "industry") & (years.openings >= 100)]
    _rows = []
    for _threshold in (0.05, 0.1, 0.2):
        _data = _industries.assign(crowded=(_industries.openings_growth >= _threshold).astype(float))
        _change, _low, _high, _cases = effect(_data, "rate3")
        _rows.append([f"{_threshold:.0%}", round(_change, 2), round(_low, 2), round(_high, 2), _cases])
    mo.vstack(
        [
            mo.md("**Do bigger jumps in openings have bigger effects?** All industries, closure rate in year 3:"),
            mo.ui.table(pd.DataFrame(_rows, columns=["Openings up at least", "Effect (points)", "Low", "High", "Cases"]), selection=None),
        ]
    )
    return


@app.cell
def about_rules(mo):
    mo.md(
        """
## 2. Would trend rules have caught known events?

**The rule:** over 12 months, openings or closures changed by 25% or more on the year before, *after taking out
the change in the whole economy*, with at least 100 in one of the two years. Sales: 10% or more after inflation, not compared with the economy.
A flag is new if the industry had none of that kind in the previous six months. No closure flags from December 2024,
because ACRA's catch-up distorts them.

Taking out the economy was added after a first try: without it, ACRA's 2016 clean-up raised
closure flags in dozens of industries at once.

We chose the known events ourselves. This shows the rules catch big changes, not that every flag matters.
"""
    )
    return


@app.cell
def rules(conn, mo, pd):
    flags = conn.execute(
        """
        with months as (
            select month, industry_id, industry, level, openings_12m, closures_12m,
                lag(openings_12m, 12) over by_month as openings_before,
                lag(closures_12m, 12) over by_month as closures_before,
                case when count(sales_volume) over last_12 = 12 then avg(sales_volume) over last_12 end as sales
            from intermediate.int_industry_month
            window by_month as (partition by industry_id order by month),
                last_12 as (partition by industry_id order by month rows 11 preceding)
        ),
        changes as (
            select i.*,
                (i.openings_12m / nullif(i.openings_before, 0)) / (e.openings_12m / e.openings_before) as openings_ratio,
                (i.closures_12m / nullif(i.closures_before, 0)) / (e.closures_12m / e.closures_before) as closures_ratio,
                i.sales / lag(i.sales, 12) over (partition by i.industry_id order by i.month) as sales_ratio
            from months as i
            inner join months as e on e.month = i.month and e.level = 'economy'
            where i.level = 'industry'
        ),
        flagged as (
            select *, unnest([
                {'kind': 'openings up', 'hit': openings_ratio >= 1.25 and greatest(openings_12m, openings_before) >= 100},
                {'kind': 'openings down', 'hit': openings_ratio <= 0.8 and greatest(openings_12m, openings_before) >= 100},
                {'kind': 'closures up', 'hit': closures_ratio >= 1.25 and greatest(closures_12m, closures_before) >= 100
                    and month < date '2024-12-01'},
                {'kind': 'sales up', 'hit': sales_ratio >= 1.1},
                {'kind': 'sales down', 'hit': sales_ratio <= 0.9}
            ], recursive := true)
            from changes
        ),
        fresh as (
            select *, coalesce(max(hit::int) over (
                partition by industry_id, kind order by month rows between 6 preceding and 1 preceding), 0) = 0 as is_new
            from flagged
        )
        select month, industry_id, industry, kind, openings_12m, openings_before, closures_12m, closures_before
        from fresh where hit and is_new and month >= date '2014-01-01' order by month
        """
    ).fetchdf()
    events = [
        ("Ride-hailing boom: drivers register", "49", "openings up", "2014-06", "2015-12"),
        ("Ride-hailing clear-out", "49", "closures up", "2015-06", "2017-12"),
        ("COVID: restaurant sales fall", "56111", "sales down", "2020-03", "2020-12"),
        ("COVID: department store sales fall", "47103", "sales down", "2020-03", "2020-12"),
        ("COVID: fewer travel agencies open", "79", "openings down", "2020-03", "2021-06"),
        ("Online clothing shops surge", "4771", "openings up", "2019-06", "2021-06"),
        ("Delivery boom: couriers", "53", "openings up", "2020-03", "2021-06"),
        ("Takeaway and delivery kiosks", "56123", "openings up", "2020-03", "2021-12"),
    ]
    known = []
    for label, industry_id, kind, start, end in events:
        hit = flags[(flags.industry_id == industry_id) & (flags.kind == kind) & flags.month.between(f"{start}-01", f"{end}-01")]
        known.append([label, kind, hit.month.min().strftime("%b %Y") if len(hit) else "missed"])
    known = pd.DataFrame(known, columns=["Known event", "Flag", "First flagged"])
    recent = flags[flags.month >= "2015-01-01"]
    per_month = recent.groupby("month").size().reindex(pd.date_range("2015-01-01", flags.month.max(), freq="MS"), fill_value=0)
    per_year = pd.crosstab(recent.kind, recent.month.dt.year.astype(str)).reset_index()
    mo.vstack(
        [
            mo.ui.table(known, selection=None),
            mo.md(
                f"**New flags a month since 2015:** typically {per_month.median():.0f}, at most {per_month.max()}"
                f" (in {per_month.idxmax():%B %Y}). {int((per_month == 0).sum())} of {len(per_month)} months had none."
            ),
            mo.ui.table(per_year, selection=None),
        ]
    )
    return known, per_month


@app.cell
def matching(conn, mo):
    match = conn.execute(
        """
        with ours as (
            select industry_id, count(*) as ours from intermediate.int_entities_current
            where year(registered_on) >= 2022 group by 1
        ),
        theirs as (
            select industry_id, industry, sum(openings)::int as singstat from intermediate.int_industry_month
            where level = 'industry' and year(month) >= 2022 group by 1, 2
        )
        select industry, ours, singstat, round(100 * (ours / singstat - 1), 1) as difference_percent
        from theirs left join ours using (industry_id)
        where singstat >= 100 order by abs(ours / singstat - 1) desc
        """
    ).fetchdf()
    mo.vstack(
        [
            mo.md(
                f"""
## 3. Do our openings match SingStat's by industry?

Openings since 2022, counted from ACRA's register using our industry map, against SingStat's own figures.

**{int((match.difference_percent.abs() <= 5).sum())} of {len(match)} industries are within 5%, and
{int((match.difference_percent.abs() <= 10).sum())} within 10%.** The gap in investment holding companies and funds is
SingStat's count of variable capital companies, which ACRA's open data leaves out. Matching gets worse before 2015,
because ACRA lists businesses under today's industry.
"""
            ),
            mo.ui.table(match, selection=None, page_size=10),
        ]
    )
    return (match,)


@app.cell
def late_filings(Path, conn, mo):
    files = sorted(Path("raw-archive/acra-a-2021").glob("*.csv"))
    mo.stop(not files, mo.md("## 4. Late filings\n\nNeeds the January 2021 ACRA file in `raw-archive/`, which isn't in the repo."))
    late = conn.execute(
        f"""
        with struck as (
            select uen, min(struck_off_date) as struck_off from staging.stg_gazette__struck_off
            where struck_off_date >= date '2021-01-15' group by uen
        ),
        companies as (
            select old.uen, cast(old.account_due_date as date) as due, struck.struck_off, current.status_group, current.sector_id,
                date_diff('month', cast(old.account_due_date as date), date '2021-01-01') as months_late
            from read_csv('{files[0]}', all_varchar = true) as old
            left join struck using (uen)
            left join intermediate.int_entities_current as current using (uen)
            where old.entity_type_description = 'Local Company' and old.entity_status_description = 'Live Company'
                and old.account_due_date <> 'na'
        )
        select
            case when due >= date '2021-01-01' then '1. On time' when months_late <= 3 then '2. Up to 3 months late'
                when months_late < 12 then '3. 3 to 12 months late' else '4. Over 12 months late' end as "January 2021",
            count(*) as companies,
            round(100 * avg(coalesce(struck_off < date '2022-01-15', false)::int), 1) as "% struck off in 1 year",
            round(100 * avg(coalesce(struck_off < date '2023-01-15', false)::int), 1) as "% in 2 years",
            round(100 * avg(coalesce(struck_off < date '2026-01-15', false)::int), 1) as "% in 5 years",
            round(100 * avg((status_group <> 'live')::int), 1) as "% no longer live now"
        from companies group by 1 order by 1
        """
    ).fetchdf()
    mo.vstack(
        [
            mo.md(
                """
## 4. Do late filings come before strike-off?

Every live company with a name starting with "A" in January 2021, followed through the gazette.
"""
            ),
            mo.ui.table(late, selection=None),
            mo.md(
                """
**Yes.** The later the filing, the more likely the company was struck off. Part of this is by design, since ACRA strikes
off companies that stop filing.

**It doesn't yet work for whole industries.** In these files, industries with more late filers in January 2021 were only
slightly more likely to lose companies over the next two years (correlation about 0.2), from one letter of the alphabet
and one moment during COVID. So show late filings as a sign of stress now, not a forecast.
"""
            ),
        ]
    )
    return (late,)


if __name__ == "__main__":
    app.run()
