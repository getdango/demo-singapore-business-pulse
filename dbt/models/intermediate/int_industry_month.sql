-- Every available measure for each industry and month, at three levels: economy, sector, industry.
--
-- Quarterly figures appear on all three months of their quarter. A blank means the source has
-- no figure for that month yet, or none for that industry. Check the match columns in the
-- industries seed before comparing industries: many share a broader series.

with industries as (

    select * from {{ ref('industries') }}

),

singstat as (

    select dataset, series, period_start, value
    from {{ ref('stg_singstat__observations') }}
    where value is not null

),

months as (

    select
        openings.period_start as month,
        industries.*,
        openings.value as openings,
        closures.value as closures
    from industries
    inner join singstat as openings
        on openings.dataset = 'openings_by_industry' and openings.series = industries.openings_series
    inner join singstat as closures
        on closures.dataset = 'closures_by_industry'
        and closures.series = industries.openings_series
        and closures.period_start = openings.period_start

),

-- Businesses on the register now, including those being closed, at each level.
register as (

    select levels.industry_id, count(*) as entity_count
    from {{ ref('int_entities_current') }} as entities
    cross join lateral (
        select unnest(['all', entities.sector_id, entities.industry_id]) as industry_id
    ) as levels
    where entities.status_group in ('live', 'closing')
    group by levels.industry_id

),

counted as (

    select
        *,
        sum(openings) over last_12 as openings_12m,
        sum(closures) over last_12 as closures_12m,
        count(*) over last_12 as months_in_12m,
        sum(openings - closures) over (partition by industry_id order by month) as net_to_date
    from months
    window last_12 as (partition by industry_id order by month rows between 11 preceding and current row)

),

mom as (

    select
        make_date(cast(left(quarter, 4) as int), 3 * cast(right(quarter, 1) as int) - 2, 1) as quarter_start,
        industry,
        try_cast(job_vacancy_rate as double) as vacancy_rate,
        cast(null as double) as retrenched
    from {{ ref('stg_mom__job_vacancy_rates') }}
    union all
    select
        make_date(cast(left(quarter, 4) as int), 3 * cast(right(quarter, 1) as int) - 2, 1),
        industry,
        null,
        try_cast(retrench as double)
    from {{ ref('stg_mom__retrenchments') }}

),

mom_by_quarter as (

    select quarter_start, industry, max(vacancy_rate) as vacancy_rate, max(retrenched) as retrenched
    from mom
    group by quarter_start, industry
    union all
    -- The ministry gives no total for job cuts, so add up the three parts it does give.
    select quarter_start, 'all', null, sum(retrenched)
    from mom
    where industry in ('manufacturing', 'construction', 'services')
    group by quarter_start
    having count(retrenched) = 3

)

select
    counted.month,
    counted.industry_id,
    counted.level,
    counted.industry,
    counted.sector_id,

    counted.openings,
    counted.closures,
    case when counted.months_in_12m = 12 then counted.openings_12m end as openings_12m,
    case when counted.months_in_12m = 12 then counted.closures_12m end as closures_12m,
    -- Today's register, less every opening since and plus every closure since. It drifts further
    -- back, because ACRA lists each business under its current industry: before 2010 a few
    -- small industries fall below zero, so it is left blank.
    case
        when counted.month >= date '2010-01-01'
            then coalesce(register.entity_count, 0) + counted.net_to_date - at_register.net_to_date
    end as active_estimate,

    sales.value as sales_index,
    volume.value as sales_volume,
    receipts.value as receipts,
    surplus.value as operating_surplus,
    gdp.value as gdp_real,
    labour_cost.value as unit_labour_cost,
    mom.vacancy_rate,
    mom.retrenched,
    try_cast(rent.index as double) as rent_index,

    -- ACRA paused its clean-up of dormant businesses in December 2024, then caught up in bursts.
    counted.month between date '{{ var('closures_distorted_from') }}' and date '{{ var('closures_distorted_to') }}' as closures_distorted,
    -- A month with a one-off ACRA clean-up. See closure_bursts in dbt_project.yml.
    strftime(counted.month, '%Y-%m-%d') in ('{{ var('closure_bursts') | join("', '") }}') as closures_burst
from counted
left join register using (industry_id)
left join counted as at_register
    on at_register.industry_id = counted.industry_id
    -- If ACRA's month is ahead of SingStat's, start from the latest month SingStat has.
    and at_register.month = (
        select max(month) from counted
        where month <= (select max(data_month) from {{ ref('int_entities_current') }})
    )
left join singstat as sales
    on sales.dataset = counted.sales_dataset
    and sales.series = counted.sales_series
    and sales.period_start = counted.month
-- The same series with price changes taken out.
left join singstat as volume
    on volume.dataset = replace(counted.sales_dataset, '_index', '_volume')
    and volume.series = counted.sales_series
    and volume.period_start = counted.month
left join singstat as receipts
    on receipts.dataset = 'services_receipts'
    and receipts.series = counted.receipts_series
    and receipts.period_start = date_trunc('quarter', counted.month)
left join singstat as surplus
    on surplus.dataset = 'operating_surplus'
    and surplus.series = case when counted.level = 'economy' then 'Total' else counted.gdp_series end
    and surplus.period_start = date_trunc('quarter', counted.month)
left join singstat as gdp
    on gdp.dataset = 'gdp_real'
    and gdp.series = counted.gdp_series
    and gdp.period_start = date_trunc('quarter', counted.month)
left join singstat as labour_cost
    on labour_cost.dataset = 'unit_labour_cost'
    and labour_cost.series = 'Unit Labour Cost Of '
        || case when counted.level = 'economy' then 'Overall Economy' else counted.gdp_series end
    and labour_cost.period_start = date_trunc('quarter', counted.month)
left join mom_by_quarter as mom
    on mom.industry = case when counted.level = 'economy' then 'all' else counted.mom_industry end
    and mom.quarter_start = date_trunc('quarter', counted.month)
left join {{ ref('stg_ura__commercial_rental_index') }} as rent
    on rent.property_type = counted.rent_property_type
    and rent.quarter = year(counted.month) || '-Q' || quarter(counted.month)
