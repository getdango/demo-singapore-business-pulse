-- Where each industry stands now: is demand keeping up with the number of businesses?
--
-- It describes the last 12 months. The method tests found that crowding does not reliably lead
-- to more closures, so don't read these groups as forecasts.
--
-- Demand is sales where an industry has its own figure, else output (real GDP), both after inflation.
-- Receipts aren't used: they are in current prices, and swing with oil, freight and chip prices.
-- Most industries only have figures for a wider group, so they get 'no demand figures'.

with conditions as (

    select * from {{ ref('fct_industry_conditions') }}

),

demand as (

    select industry_id, measure, change, latest_month
    from conditions
    where measure in ('sales', 'output') and applies_to = 'this industry' and level <> 'economy'
    qualify row_number() over (partition by industry_id order by position) = 1

),

scores as (

    select
        industry_id,
        count(*) filter (direction = 'easier') as easier,
        count(*) filter (direction = 'harder') as harder,
        count(*) filter (direction = 'little change') as little_change,
        count(*) filter (applies_to = 'this industry') as own_figures,
        string_agg(condition, ', ' order by position) filter (direction = 'easier') as easier_on,
        string_agg(condition, ', ' order by position) filter (direction = 'harder') as harder_on
    from conditions
    group by industry_id

),

latest as (

    select * from {{ ref('fct_industry_monthly') }} where is_latest

),

-- Each uses its latest year, so the figures match the scorecard. Demand can be a month or two behind.
matched as (

    select
        latest.*,
        demand.measure as demand_measure,
        demand.change as demand_change,
        demand.latest_month as demand_month,
        latest.active_change as businesses_change
    from latest
    left join demand using (industry_id)

)

select
    matched.month,
    matched.industry_id,
    matched.level,
    matched.industry,
    matched.sector_id,
    matched.sector,
    matched.active_estimate as businesses,
    matched.openings_12m,
    matched.openings_change,
    matched.closures_compared,
    matched.closures_change,
    matched.closures_months,
    matched.demand_measure,
    matched.demand_month,
    matched.demand_change,
    matched.businesses_change,
    matched.demand_change - matched.businesses_change as gap,
    case
        when matched.demand_change is null then 'no demand figures'
        when matched.businesses_change is null then 'no fair comparison'
        when matched.active_estimate < {{ var('trend_min_count') }} then 'too few businesses'
        when matched.demand_change < 0 and matched.businesses_change < 0 then 'both shrinking'
        when matched.demand_change - matched.businesses_change >= {{ var('scorecard_change') }} then 'demand growing faster'
        when matched.demand_change - matched.businesses_change <= -{{ var('scorecard_change') }} then 'businesses growing faster'
        else 'keeping pace'
    end as position,
    scores.easier,
    scores.harder,
    scores.little_change,
    scores.own_figures,
    scores.easier_on,
    scores.harder_on
from matched
left join scores using (industry_id)
