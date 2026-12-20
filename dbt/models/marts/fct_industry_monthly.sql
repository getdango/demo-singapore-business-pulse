-- Openings, closures, businesses and sales for each industry and month, compared with a year earlier.
--
-- Closures need care. ACRA's figures are distorted for seven months (see dbt_project.yml), so a
-- normal 12-month comparison is wrong until both years are clear of them. Until then, closures are
-- compared over the clean months only: closures_months says how many. Below three it is blank.
-- Months with a one-off clean-up (closure_bursts) are left out the same way, in both years.
--
-- Sales are after inflation: sales_12m and sales_change come from SingStat's volume index. The
-- sales_value columns are the same thing in current prices.
--
-- Where SingStat changed what it counts for an industry (scope_changes in dbt_project.yml), changes
-- are blank until both years are on the new basis.

{% set scope_changed %}
(
    false
    {% for industry_id, changed_from in var('scope_changes').items() %}
    or (
        now.industry_id = '{{ industry_id }}'
        and now.month >= date '{{ changed_from }}'
        and now.month < date '{{ changed_from }}' + interval 23 month
    )
    {% endfor %}
)
{% endset %}
{% set bad_from = "date '" ~ var('closures_distorted_from') ~ "'" %}
{% set bad_to = "date '" ~ var('closures_distorted_to') ~ "'" %}

with months as (

    select
        base.*,
        sector.industry as sector,
        -- A month counts in the comparison if neither it nor the same month a year earlier is distorted.
        -- Months straddling the distortion (say October 2025 against October 2024) don't count either.
        (base.month < {{ bad_from }} or base.month > {{ bad_to }} + interval 12 month)
            and not base.closures_distorted and not base.closures_burst
            and not coalesce(lag(base.closures_distorted or base.closures_burst, 12) over each_industry, true)
            as closures_comparable,
        lag(base.closures, 12) over each_industry as closures_year_before,
        case
            when count(base.sales_volume) over last_12 = 12 then avg(base.sales_volume) over last_12
        end as sales_12m,
        case
            when count(base.sales_index) over last_12 = 12 then avg(base.sales_index) over last_12
        end as sales_value_12m,
        -- Blank from the first distorted month until enough clean months have passed.
        base.month < {{ bad_from }} or date_diff('month', {{ bad_to }}, base.month) >= 15 as closures_can_compare
    from {{ ref('int_industry_month') }} as base
    left join {{ ref('industries') }} as sector on sector.industry_id = base.sector_id
    window
        each_industry as (partition by base.industry_id order by base.month),
        last_12 as (partition by base.industry_id order by base.month rows 11 preceding)

),

with_closures as (

    select
        *,
        case when closures_can_compare then count(*) filter (closures_comparable) over last_12 end as closures_months,
        sum(closures) filter (closures_comparable) over last_12 as closures_in_months,
        sum(closures_year_before) filter (closures_comparable) over last_12 as closures_in_months_before
    from months
    window last_12 as (partition by industry_id order by month rows 11 preceding)

),

compared as (

    select
        now.*,
        {{ scope_changed }} as scope_changed,
        before.openings_12m as openings_12m_before,
        before.active_estimate as active_before,
        before.sales_12m as sales_12m_before,
        before.sales_value_12m as sales_value_12m_before,
        case when now.closures_months >= 3 then now.closures_in_months end as closures_compared,
        case when now.closures_months >= 3 then now.closures_in_months_before end as closures_before
    from with_closures as now
    left join with_closures as before
        on before.industry_id = now.industry_id
        and before.month = now.month - interval 12 month

)

select
    month,
    industry_id,
    level,
    industry,
    sector_id,
    sector,
    openings,
    closures,
    closures_distorted,
    closures_burst,
    openings_12m,
    openings_12m_before,
    case when not scope_changed then openings_12m / nullif(openings_12m_before, 0) - 1 end as openings_change,
    closures_12m,
    openings_12m - closures_12m as net_12m,
    case when closures_months >= 3 then closures_months end as closures_months,
    closures_compared,
    closures_before,
    case when not scope_changed then closures_compared / nullif(closures_before, 0) - 1 end as closures_change,
    active_estimate,
    case when not scope_changed then active_estimate / nullif(active_before, 0) - 1 end as active_change,
    sales_volume,
    sales_12m,
    sales_12m / sales_12m_before - 1 as sales_change,
    sales_index,
    sales_value_12m,
    sales_value_12m / sales_value_12m_before - 1 as sales_value_change,
    (sales_value_12m / sales_value_12m_before) / (sales_12m / sales_12m_before) - 1 as price_change,
    scope_changed,
    month = max(month) over () as is_latest
from compared
