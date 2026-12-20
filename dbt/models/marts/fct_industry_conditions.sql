-- A scorecard: is each condition getting easier or harder for a business in this industry?
--
-- One row per industry and measure, comparing the latest 12 months (or four quarters) with the
-- 12 before. fct_condition_trends has the history behind each figure.
--
-- Sales and output are after inflation. Receipts are in current prices, and rose far more than output
-- in several sectors, so they are shown but not rated. Profits have no version after inflation, so
-- they are rated with that caution. Job losses aren't rated: it isn't clear whether they help or hurt
-- the businesses that remain.
--
-- More businesses only counts as harder when their number grows faster than sales or output, for a
-- wider group if the industry has no figure of its own. Without either, it is against all industries.
--
-- applies_to says whether the figure is for this industry or a wider group it belongs to.
-- Two industries sharing a wider figure will show the same value for it.

{% set small = var('scorecard_change') %}

with industries as (

    select * from {{ ref('industries') }}

),

latest as (

    select industry_id, measure, month, value as value_now, value_before, change
    from {{ ref('fct_condition_trends') }}
    where value_before > 0
        -- Leave a measure out rather than show an old figure as if it were current.
        and month > (select max(month) from {{ ref('fct_industry_monthly') }}) - interval 12 month
    qualify row_number() over (partition by industry_id, measure order by month desc) = 1

),

-- How much faster the number of businesses grew than demand. Each uses its latest year, as shown on
-- the dashboards. Demand can be a month or two behind.
demand as (

    select latest.industry_id, latest.change
    from latest
    where latest.measure in ('sales', 'output')
    qualify row_number() over (partition by latest.industry_id order by latest.measure = 'sales' desc) = 1

),

crowding as (

    select
        latest.industry_id,
        coalesce(
            latest.change - demand.change,
            latest.change - (select change from latest where industry_id = 'all' and measure = 'businesses')
        ) as excess
    from latest
    left join demand using (industry_id)
    where latest.measure = 'businesses'

),

labelled as (

    select
        latest.*,
        crowding.excess,
        industries.level,
        industries.industry,
        industries.sector_id,
        industries.mom_industry,
        sectors.industry as sector,
        case latest.measure
            when 'sales' then 1 when 'output' then 2 when 'operating_surplus' then 3
            when 'businesses' then 4 when 'closures' then 5 when 'rent_index' then 6
            when 'unit_labour_cost' then 7 when 'vacancy_rate' then 8
            when 'receipts' then 9 when 'retrenched' then 10
        end as position,
        case latest.measure
            when 'sales' then 'Sales, after inflation'
            when 'output' then 'Output, after inflation'
            when 'receipts' then 'Receipts, in current prices'
            when 'retrenched' then 'Jobs cut'
            when 'operating_surplus' then 'Operating profit'
            when 'businesses' then 'Number of businesses'
            when 'closures' then 'Closures'
            when 'rent_index' then 'Rent (' || industries.rent_property_type || ' space)'
            when 'unit_labour_cost' then 'Labour cost per unit of output'
            when 'vacancy_rate' then 'Job vacancy rate'
        end as condition,
        case
            when latest.measure in ('businesses', 'closures') then 'exact'
            when latest.measure = 'sales' then industries.sales_match
            when latest.measure = 'receipts' then industries.receipts_match
            when latest.measure in ('output', 'operating_surplus', 'unit_labour_cost') then industries.gdp_match
            when latest.measure = 'retrenched' and industries.level = 'economy' then 'exact'
            when latest.measure in ('vacancy_rate', 'retrenched') then industries.mom_match
            when latest.measure = 'rent_index' then 'broader'
        end as match,
        -- +1 when a rise helps a business in the industry, -1 when it hurts.
        case
            when latest.measure in ('sales', 'output', 'operating_surplus') then 1 else -1
        end as rise_helps
    from latest
    inner join industries using (industry_id)
    left join industries as sectors on sectors.industry_id = industries.sector_id
    left join crowding using (industry_id)

)

select
    industry_id,
    level,
    industry,
    sector_id,
    position,
    measure,
    condition,
    month as latest_month,
    value_now,
    value_before,
    change,
    case
        when measure = 'vacancy_rate' and round(change, 1) = 0 then '0 points'
        when measure = 'vacancy_rate' then printf('%+.1f points', change)
        else {{ signed_percent('change') }}
    end as change_text,
    case
        when measure in ('receipts', 'retrenched') then 'not rated'
        when measure = 'businesses' and change > 0 and excess >= {{ small }} then 'harder'
        when measure = 'businesses' and change > -{{ small }} then 'little change'
        when measure = 'closures' and greatest(value_now, value_before) < {{ var('trend_min_count') }} then 'too few to say'
        when abs(change) < case
            when measure = 'vacancy_rate' then 0.2
            -- Closures swing more than the other measures.
            when measure = 'closures' then 0.10
            else {{ small }}
        end then 'little change'
        when change * rise_helps > 0 then 'easier'
        else 'harder'
    end as direction,
    case
        when measure = 'rent_index' then 'all ' || split_part(split_part(condition, '(', 2), ' ', 1) || ' space'
        when match in ('exact', 'close') then 'this industry'
        else 'wider group'
    end as applies_to,
    -- The name of whatever the figure covers, for readers.
    case
        when measure = 'rent_index' then 'All ' || split_part(split_part(condition, '(', 2), ' ', 1) || ' space'
        when match in ('exact', 'close') then 'This ' || case level when 'economy' then 'economy' else level end
        when measure in ('vacancy_rate', 'retrenched') and mom_industry is not null then upper(left(mom_industry, 1)) || regexp_replace(substr(mom_industry, 2), ', *', ', ', 'g')
        else sector
    end as covers
from labelled
