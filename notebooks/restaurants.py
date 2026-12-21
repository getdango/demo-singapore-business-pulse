"""Why is it getting harder to run a restaurant in Singapore? A worked example."""

import marimo

app = marimo.App(width="medium")


@app.cell
def intro():
    import marimo as mo

    mo.md(
        """
# Why is it getting harder to run a restaurant?

The dashboards show restaurants under pressure. This notebook asks why, whether more
are closing, and what it would take for things to improve.

Two things to keep in mind throughout:

- **Businesses aren't outlets.** One business can run ten restaurants, so "sales per business" shows a direction, not what
  a restaurant takes in.
- **These are national averages.** They say nothing about a particular street or concept.
"""
    )
    return (mo,)


@app.cell
def setup():
    import os

    import altair as alt
    import duckdb
    import pandas as pd

    conn = duckdb.connect(
        os.environ.get("DANGO_NOTEBOOK_DB_PATH", "data/warehouse.duckdb"),
        config={"access_mode": "read_only"},
    )
    BLUE, ORANGE, GREY = "#257de0", "#f47230", "#8c8c8c"
    return BLUE, GREY, ORANGE, alt, conn, pd


@app.cell
def sales_data(conn):
    sales = conn.execute(
        """
        with restaurants as (
            select month, sales_12m, sales_value_12m, active_estimate
            from marts.fct_industry_monthly
            where industry = 'Restaurants' and sales_12m is not null and month >= date '2010-12-01'
        )
        select
            month,
            100 * sales_12m / first(sales_12m) over start as sales,
            100 * sales_value_12m / first(sales_value_12m) over start as sales_value,
            100 * active_estimate / first(active_estimate) over start as businesses,
            100 * (sales_12m / active_estimate) / first(sales_12m / active_estimate) over start as per_business
        from restaurants
        window start as (order by month)
        order by month
        """
    ).fetchdf()
    return (sales,)


@app.cell
def sales_chart(BLUE, GREY, ORANGE, alt, mo, sales):
    _names = {
        "businesses": "Restaurant businesses",
        "sales": "Total sales, after inflation",
        "per_business": "Sales per business, after inflation",
    }
    _long = sales.melt("month", list(_names), "line", "index").replace({"line": _names})
    _last = sales.iloc[-1]
    _before = sales[sales.month.dt.strftime("%Y-%m") == "2019-12"].iloc[0]
    _chart = (
        alt.Chart(_long)
        .mark_line(strokeWidth=2)
        .encode(
            x=alt.X("month:T", title=None),
            y=alt.Y("index:Q", title="December 2010 = 100"),
            color=alt.Color(
                "line:N",
                title=None,
                scale=alt.Scale(domain=list(_names.values()), range=[ORANGE, GREY, BLUE]),
                legend=alt.Legend(orient="top", labelLimit=300),
            ),
            tooltip=[
                alt.Tooltip("month:T", format="%b %Y"),
                alt.Tooltip("line:N", title="Line"),
                alt.Tooltip("index:Q", format=".0f", title="Index"),
            ],
        )
        .properties(height=320, width="container")
    )
    mo.vstack(
        [
            mo.md(
                f"""
## 1. More restaurants are sharing less spending

Since the end of 2010, the number of restaurant businesses has risen **{_last.businesses - 100:.0f}%** while total sales
after inflation have fallen **{100 - _last.sales:.0f}%**. Sales per business are down **{100 - _last.per_business:.0f}%**.

In current prices, total sales fell only {100 - _last.sales_value:.0f}%. Higher menu prices hid most of the drop.

COVID explains part of it, not all. By the end of 2019 sales were already {100 - _before.sales:.0f}% down. They have recovered
from the 2021 low, but not to where they were. Over the latest year both lines barely moved.
"""
            ),
            _chart,
            mo.md("*Averages over 12 months. SingStat sales index, and our estimate of live businesses from ACRA's register.*"),
        ]
    )
    return


@app.cell
def cost_data(conn):
    costs = conn.execute(
        """
        select month, measure, 100 * value / first(value) over (partition by measure order by month) as index
        from marts.fct_condition_trends
        where industry = 'Restaurants' and measure in ('unit_labour_cost', 'rent_index', 'operating_surplus')
            and month >= date '2015-12-01'
        order by month
        """
    ).fetchdf()
    return (costs,)


@app.cell
def cost_chart(BLUE, GREY, ORANGE, alt, costs, mo):
    _names = {
        "unit_labour_cost": "Labour cost per unit of output, F&B",
        "rent_index": "Retail rent",
        "operating_surplus": "Operating profit, F&B",
    }
    _latest = costs.sort_values("month").groupby("measure")["index"].last() - 100
    _chart = (
        alt.Chart(costs.replace({"measure": _names}))
        .mark_line(strokeWidth=2)
        .encode(
            x=alt.X("month:T", title=None),
            y=alt.Y("index:Q", title="End of 2015 = 100", scale=alt.Scale(zero=False)),
            color=alt.Color(
                "measure:N",
                title=None,
                scale=alt.Scale(domain=list(_names.values()), range=[ORANGE, GREY, BLUE]),
                legend=alt.Legend(orient="top", labelLimit=300),
            ),
            tooltip=[
                alt.Tooltip("month:T", format="%b %Y"),
                alt.Tooltip("measure:N", title="Line"),
                alt.Tooltip("index:Q", format=".0f", title="Index"),
            ],
        )
        .properties(height=300, width="container")
    )
    mo.vstack(
        [
            mo.md(
                f"""
## 2. Labour costs have risen, shop rents haven't

Since the end of 2015, labour cost per unit of output in F&B is **{_latest["unit_labour_cost"]:+.0f}%**. Retail rents are
**{_latest["rent_index"]:+.0f}%**. F&B's total operating profit is **{_latest["operating_surplus"]:+.0f}%**, spread over many more
businesses.

Rent is an index for all shop space, so it can hide sharp rises in particular malls or streets. Labour cost and profit
cover all of F&B, because SingStat doesn't publish them for restaurants alone.
"""
            ),
            _chart,
            mo.md("*Averages over four quarters. Profit is in current prices.*"),
        ]
    )
    return


@app.cell
def age_data(conn):
    ages = conn.execute(
        """
        with companies as (
            select
                case when industry in ('Restaurants', 'Cafes') then industry else 'Every other industry' end as kind,
                date_diff('month', registered_on, last_day(data_month) + interval 1 day) // 12 as age,
                status_group = 'live' as is_open
            from intermediate.int_entities_current
            inner join seeds.industries using (industry_id)
            where entity_type_group = 'company' and status_group <> 'converted'
        )
        select kind, age, count(*) as started, avg(is_open::int) as share_open
        from companies
        where age between 1 and 10
        group by kind, age
        order by kind, age
        """
    ).fetchdf()
    return (ages,)


@app.cell
def year_data(conn):
    # The same five months each year. They avoid ACRA's pause (December 2024 to June 2025) and its March 2026 clean-up.
    by_year = conn.execute(
        """
        select
            if(industry = 'Restaurants', industry, 'All industries') as kind,
            year(month)::int as year,
            sum(closures) as closed,
            sum(closures) / avg(active_estimate) * 12 / 5 as rate
        from marts.fct_industry_monthly
        where industry in ('Restaurants', 'All industries') and month(month) between 7 and 11 and month >= date '2014-01-01'
        group by all
        having count(closures) = 5
        order by year, kind
        """
    ).fetchdf()
    return (by_year,)


@app.cell
def age_chart(BLUE, GREY, ORANGE, ages, alt, by_year, conn, mo):
    _kinds = ["Restaurants", "Cafes", "Every other industry"]
    _open = ages.pivot(index="age", columns="kind", values="share_open")
    _chart = (
        alt.Chart(ages)
        .mark_line(strokeWidth=2, point=True)
        .encode(
            x=alt.X("age:O", title="Years since the company was registered", axis=alt.Axis(labelAngle=0)),
            y=alt.Y("share_open:Q", title="Still open", axis=alt.Axis(format="%"), scale=alt.Scale(domain=[0, 1])),
            color=alt.Color(
                "kind:N",
                title=None,
                scale=alt.Scale(domain=_kinds, range=[BLUE, ORANGE, GREY]),
                legend=alt.Legend(orient="top", labelLimit=300),
            ),
            tooltip=[
                alt.Tooltip("kind:N", title="Industry"),
                alt.Tooltip("age:O", title="Years old"),
                alt.Tooltip("share_open:Q", format=".0%", title="Still open"),
                alt.Tooltip("started:Q", format=",", title="Companies registered"),
            ],
        )
        .properties(height=300, width="container")
    )
    _wide = by_year.pivot(index="year", columns="kind", values="rate")
    _latest, _before = _wide.iloc[-1], _wide.iloc[:-1]
    _years_above = int((_before.Restaurants > _before["All industries"]).sum())
    _closures, _to = conn.execute(
        """
        select closures_change, strftime(month, '%B')
        from marts.fct_industry_monthly where industry = 'Restaurants' and is_latest
        """
    ).fetchone()
    _trend = (
        alt.Chart(by_year)
        .mark_line(strokeWidth=2, point=True)
        .encode(
            x=alt.X("year:O", title="July to November of each year", axis=alt.Axis(labelAngle=0)),
            y=alt.Y("rate:Q", title="Closed, yearly rate", axis=alt.Axis(format="%"), scale=alt.Scale(domainMin=0)),
            color=alt.Color(
                "kind:N",
                title=None,
                scale=alt.Scale(domain=["Restaurants", "All industries"], range=[BLUE, GREY]),
                legend=alt.Legend(orient="top", labelLimit=300),
            ),
            tooltip=[
                alt.Tooltip("kind:N", title="Industry"),
                alt.Tooltip("year:O", title="Year"),
                alt.Tooltip("rate:Q", format=".1%", title="Closed"),
                alt.Tooltip("closed:Q", format=",", title="Businesses"),
            ],
        )
        .properties(height=240, width="container")
    )
    mo.vstack(
        [
            mo.md(
                f"""
## 3. Restaurants haven't closed more often than others, but closures rose this year

Of restaurant companies registered five to six years ago, **{_open.Restaurants.loc[5]:.0%}** are still open. That is no worse than
companies in other industries ({_open["Every other industry"].loc[5]:.0%}). Cafes do a little worse ({_open.Cafes.loc[5]:.0%}).

**This year restaurants caught up.** The second chart counts every type of business closing in the same five months each year.
In {_latest.name} restaurants closed at a rate of {_latest.Restaurants:.1%} a year, against {_latest["All industries"]:.1%} for all industries. Their
highest rate before that, back to {_before.index[0]}, was {_before.Restaurants.max():.1%}, and they were above the overall rate in
{"none" if _years_above == 0 else _years_above} of those {len(_before)} years. From July to {_to}, restaurant closures were {_closures:+.0%} on a year earlier.

It is one year, and the rate jumps around. A closure is often recorded months after trading stops, so it shows trouble late.
"""
            ),
            _chart,
            _trend,
            mo.md(
                "*First chart: companies on ACRA's latest register, by age. Each point is a different group of companies, so the "
                "line can rise as well as fall. Second chart: SingStat's closures, divided by our estimate of live businesses.*"
            ),
        ]
    )
    return


@app.cell
def what_if_controls(mo):
    sales_growth = mo.ui.slider(-5, 10, value=2, step=0.5, label="Sales growth a year, after inflation (%)", show_value=True)
    business_growth = mo.ui.slider(-5, 5, value=0, step=0.5, label="Growth in restaurant businesses a year (%)", show_value=True)
    mo.vstack(
        [
            mo.md(
                """
## 4. What would it take to recover?

Move the sliders to see when sales per business would be back to where they were in 2019. This is arithmetic, not a
forecast.
"""
            ),
            sales_growth,
            business_growth,
        ]
    )
    return business_growth, sales_growth


@app.cell
def what_if_result(business_growth, mo, pd, sales, sales_growth):
    import math

    _target = sales.loc[sales.month == pd.Timestamp("2019-12-01"), "per_business"].iloc[0]
    _now = sales.per_business.iloc[-1]
    _pace = (1 + sales_growth.value / 100) / (1 + business_growth.value / 100)
    if _pace <= 1:
        _answer = "**Never.** Businesses would be growing at least as fast as sales, so each one would have no more to go round."
    else:
        _years = math.log(_target / _now) / math.log(_pace)
        _answer = f"**About {_years:.0f} years.**"
    mo.md(
        f"""
{_answer}

Sales per business are **{1 - _now / _target:.0%}** below 2019, so they need to rise **{_target / _now - 1:.0%}** to get back.
"""
    )
    return


@app.cell
def so_what(mo):
    mo.md(
        """
## 5. What this means

- **If you're opening a restaurant:** plan on taking share from others, not on a growing market. Test the plan against higher
  wages before higher rent.
- **If you lease to or lend to restaurants:** check sales per outlet rather than the number of openings, and
  look out for late annual filings. Companies that file late are more likely to close.
- **What this can't tell you:** how any one location is doing, how many outlets a business runs, or why a particular
  restaurant closed. ACRA's addresses are registered offices, so they don't show where restaurants trade.

*For another industry, start with the One industry dashboard.*
"""
    )
    return


if __name__ == "__main__":
    app.run()
