"""Are the jumps real, or did businesses just change label? Evidence behind the May 2026 warnings."""

import marimo

app = marimo.App(width="medium")


@app.cell
def intro():
    import marimo as mo

    mo.md(
        """
# Real change, or only a new label?

Singapore updated its list of industry codes (SSIC 2025), and new businesses began using it in May 2026. When a code appears
or is redefined, an industry can seem to boom or shrink though nothing changed on the ground.

This notebook shows when the switch happened, two flags that it explains, and how widespread the problem is. It is the
evidence behind **may be a change of label** on the dashboards.
"""
    )
    return (mo,)


@app.cell
def setup():
    import os

    import altair as alt
    import duckdb
    import numpy as np
    import pandas as pd

    conn = duckdb.connect(
        os.environ.get("DANGO_NOTEBOOK_DB_PATH", "data/warehouse.duckdb"),
        config={"access_mode": "read_only"},
    )
    BLUE, ORANGE, GREY = "#257de0", "#f47230", "#8c8c8c"
    return BLUE, GREY, ORANGE, alt, conn, np, pd


@app.cell
def examples(BLUE, GREY, alt, conn, mo, pd):
    def _chart(code):
        data = conn.execute(
            """
            with months as (
                select distinct month from intermediate.int_code_month where month >= date '2025-01-01'
            )
            select months.month, coalesce(sum(codes.openings), 0) as opened
            from months left join intermediate.int_code_month as codes
                on codes.month = months.month and codes.ssic_code = ?
            group by 1 order by 1
            """,
            [code],
        ).fetchdf()
        data["switch"] = (data.month >= "2026-05-01").map({True: "After the switch", False: "Before"})
        return (
            alt.Chart(data)
            .mark_bar()
            .encode(
                x=alt.X("yearmonth(month):O", title=None, axis=alt.Axis(format="%b %y", labelAngle=-45)),
                y=alt.Y("opened:Q", title="New businesses"),
                color=alt.Color(
                    "switch:N",
                    title=None,
                    scale=alt.Scale(domain=["Before", "After the switch"], range=[GREY, BLUE]),
                    legend=alt.Legend(orient="top"),
                ),
                tooltip=[alt.Tooltip("yearmonth(month):O", title="Month"), alt.Tooltip("opened:Q", title="Opened")],
            )
            .properties(height=220, width="container")
        )

    def _totals(code):
        return conn.execute(
            """
            select
                sum(openings) filter (month between date '2025-06-01' and date '2025-11-01')::int,
                sum(openings) filter (month between date '2026-06-01' and date '2026-11-01')::int
            from intermediate.int_code_month where ssic_code = ?
            """,
            [code],
        ).fetchone()

    _social, _civil = _totals("60302"), _totals("42100")
    mo.vstack(
        [
            mo.md(
                f"""
## 1. Two flags that look like labels only

**"Broadcasting" is up, but nobody is opening TV stations.** A new code, 60302, covers social network sites and other content
channels, and it sits under broadcasting. New businesses choosing it went from {_social[0]} in June to November 2025 to
{_social[1]} in the same months of 2026.
"""
            ),
            _chart("60302"),
            mo.md(
                f"""
**Civil engineering probably isn't collapsing either.** The general contractor code, 42100, was redrawn. New businesses choosing it
fell from {_civil[0]} to {_civil[1]} over the same months, starting the month of the switch.
"""
            ),
            _chart("42100"),
        ]
    )
    return


@app.cell
def spread_data(conn, np):
    spread = conn.execute(
        """
        with economy as (
            select month, sum(openings) / sum(openings_year_before) as growth
            from intermediate.int_code_month group by month
        )
        select
            year(month) as year, ssic_code,
            case when meaning_changed then 'New or redefined in 2025' else 'Same meaning' end as code,
            sum(openings) as opened,
            sum(openings_year_before * growth) as expected
        from intermediate.int_code_month inner join economy using (month)
        where month(month) between 6 and 11 and year(month) between 2022 and 2026
        group by all
        having sum(openings_year_before * growth) >= 20 and sum(openings) > 0
        """
    ).fetchdf()
    spread["big_move"] = np.abs(np.log(spread.opened.astype(float) / spread.expected.astype(float))) > np.log(1.25)
    return (spread,)


@app.cell
def spread_result(BLUE, GREY, alt, mo, np, spread):
    _shares = spread.groupby(["year", "code"]).big_move.mean().reset_index()
    _wide = _shares.pivot(index="year", columns="code", values="big_move")
    _gap = _wide["New or redefined in 2025"] - _wide["Same meaning"]
    _now = spread[spread.year == 2026]
    _a = _now[_now.code == "New or redefined in 2025"].big_move.to_numpy().astype(float)
    _b = _now[_now.code == "Same meaning"].big_move.to_numpy().astype(float)
    _rng = np.random.default_rng(0)
    _draws = [_rng.choice(_a, len(_a)).mean() - _rng.choice(_b, len(_b)).mean() for _ in range(4000)]
    _low, _high = np.percentile(_draws, [2.5, 97.5])
    _chart = (
        alt.Chart(_shares)
        .mark_bar()
        .encode(
            x=alt.X("year:O", title=None, axis=alt.Axis(labelAngle=0)),
            xOffset="code:N",
            y=alt.Y("big_move:Q", title="Codes that moved by more than a quarter", axis=alt.Axis(format="%")),
            color=alt.Color(
                "code:N",
                title=None,
                scale=alt.Scale(domain=["New or redefined in 2025", "Same meaning"], range=[BLUE, GREY]),
                legend=alt.Legend(orient="top", labelLimit=300),
            ),
            tooltip=["year:O", alt.Tooltip("code:N", title="Codes"), alt.Tooltip("big_move:Q", format=".0%", title="Moved")],
        )
        .properties(height=280, width="container")
    )
    mo.vstack(
        [
            mo.md(
                f"""
## 2. Is it happening everywhere?

If relabelling were widespread, new and redefined codes would jump around far more than the rest from 2026, but not before.
Each bar is the share of codes whose openings in June to November moved by more than a quarter, after allowing for growth
across the economy.

In 2026 that was **{_wide.loc[2026, "New or redefined in 2025"]:.0%}** of new or redefined codes and
**{_wide.loc[2026, "Same meaning"]:.0%}** of the others: a gap of {100 * _gap[2026]:.0f} points, with a likely range of
{100 * _low:.0f} to {100 * _high:.0f}. In earlier years, before the switch, the gap ran from {100 * _gap[[2022, 2023, 2024, 2025]].min():.0f}
to {100 * _gap[[2022, 2023, 2024, 2025]].max():.0f} points.

**So this isn't proof of a general problem.** A redefined code is a reason to check a jump, not to dismiss it. That's why the
dashboards test each flag one by one instead of doubting all {len(_a)} codes.
"""
            ),
            _chart,
            mo.md("*Codes with at least 20 expected openings. New codes with nothing a year earlier can't be compared, so they aren't here.*"),
        ]
    )
    return


@app.cell
def flags(conn, mo):
    flagged = conn.execute(
        """
        select
            industry as "Industry", kind as "Change", round(100 * change)::int || '%' as "Size",
            case codes_check when 'holds up' then 'Holds up' else 'May be a change of label' end as "Result",
            driver as "Mostly in", driver_code as "How the code changed"
        from marts.fct_insights
        where codes_check <> 'not affected'
        order by codes_check desc, position
        """
    ).fetchdf()
    _doubtful = (flagged.Result != "Holds up").sum()
    mo.vstack(
        [
            mo.md(
                f"""
## 3. Which of this month's flags hold up?

Each flag on openings is worked out again without codes that are new or redefined since May 2026. It holds up if what's left
still moves at least half as far from the rest of the economy as the rule asks. This month **{len(flagged) - _doubtful} of
{len(flagged)}** hold up.
"""
            ),
            mo.ui.table(flagged, selection=None, page_size=20),
            mo.md(
                """
**What to do with a doubtful one:** look at neighbouring industries. If one rose as the other fell, businesses probably moved
label. The doubt fades from May 2027, as both years being
compared start to use the new codes, and is gone by April 2028.
"""
            ),
        ]
    )
    return


if __name__ == "__main__":
    app.run()
