-- The history behind every easier or harder rating: each measure for each industry, month by month.
--
-- value is the average of the latest 12 months (or four quarters). retrenched is the total, closures is a count over the
-- months that can fairly be compared, and businesses is the number at month end. change compares
-- value with a year earlier: percentage points for job vacancies, a share for the rest.
--
-- Sales and output are after inflation. Output is SingStat's real GDP: value added, not sales. Receipts and operating profit are in current prices, because SingStat
-- publishes no inflation-adjusted version of them.

{% set averaged = ['gdp_real', 'receipts', 'operating_surplus', 'unit_labour_cost', 'vacancy_rate', 'rent_index'] %}

with rolling as (

    select
        month,
        industry_id,
        {% for measure in averaged %}
        case when count({{ measure }}) over last_12 = 12 then avg({{ measure }}) over last_12 end as {{ measure }}
        {%- if not loop.last %},{% endif %}
        {% endfor %}
    from {{ ref('int_industry_month') }}
    window last_12 as (partition by industry_id order by month rows 11 preceding)

),

measured as (

    {% for measure in averaged %}
    select
        month,
        industry_id,
        '{{ 'output' if measure == 'gdp_real' else measure }}' as measure,
        {{ measure }} as value,
        lag({{ measure }}, 12) over (partition by industry_id order by month) as value_before
    from rolling
    union all
    {% endfor %}
    -- Monthly rows repeat each quarter's figure three times, so divide by three for the year's total.
    select month, industry_id, 'retrenched', retrenched_12m,
        lag(retrenched_12m, 12) over (partition by industry_id order by month)
    from (
        select month, industry_id,
            case when count(retrenched) over last_12 = 12 then sum(retrenched) over last_12 / 3 end as retrenched_12m
        from {{ ref('int_industry_month') }}
        window last_12 as (partition by industry_id order by month rows 11 preceding)
    )
    union all
    select month, industry_id, 'sales', sales_12m, sales_12m / (1 + sales_change)
    from {{ ref('fct_industry_monthly') }}
    union all
    select month, industry_id, 'businesses', active_estimate, active_estimate / (1 + active_change)
    from {{ ref('fct_industry_monthly') }}
    union all
    select month, industry_id, 'closures', closures_compared, closures_before
    from {{ ref('fct_industry_monthly') }}
    where not scope_changed

)

select
    measured.month,
    measured.industry_id,
    industries.level,
    industries.industry,
    measured.measure,
    measured.value,
    measured.value_before,
    case
        when measured.measure = 'vacancy_rate' then measured.value - measured.value_before
        when measured.value_before > 0 then measured.value / measured.value_before - 1
    end as change
from measured
inner join {{ ref('industries') }} as industries using (industry_id)
where measured.value is not null and measured.month >= date '2010-01-01'
