-- How many new businesses register at a shared office address, and does leaving them out change the
-- picture? Totals over 12 months, at each level, from ACRA's register.
--
-- ACRA publishes each business's address today, not the one it opened at, so compare recent years only.

with opened as (

    select
        cast(date_trunc('month', entities.registered_on) as date) as month,
        unnest(['all', entities.sector_id, entities.industry_id]) as industry_id,
        shared.postal_code is not null as is_shared
    from {{ ref('int_entities_current') }} as entities
    left join {{ ref('int_shared_addresses') }} as shared using (postal_code)
    where entities.registered_on >= date '2014-01-01' and entities.registered_on <= last_day(entities.data_month)

),

counted as (

    select month, industry_id, count(*) as openings, count(*) filter (is_shared) as shared
    from opened
    group by all

),

months as (

    select months.month, industries.industry_id, industries.level, industries.industry
    from (select distinct month from counted) as months
    cross join {{ ref('industries') }} as industries

),

totals as (

    select
        months.*,
        sum(coalesce(counted.openings, 0)) over last_12 as openings_12m,
        sum(coalesce(counted.shared, 0)) over last_12 as shared_12m,
        count(*) over last_12 as months_counted
    from months
    left join counted using (month, industry_id)
    window last_12 as (partition by months.industry_id order by months.month rows 11 preceding)

),

compared as (

    select
        *,
        lag(openings_12m, 12) over each_industry as openings_12m_before,
        lag(shared_12m, 12) over each_industry as shared_12m_before
    from totals
    where months_counted = 12
    window each_industry as (partition by industry_id order by month)

)

select
    month,
    industry_id,
    level,
    industry,
    openings_12m::bigint as openings_12m,
    shared_12m::bigint as shared_12m,
    case when openings_12m >= 50 then shared_12m / openings_12m end as shared_share,
    case when openings_12m_before >= 50 then openings_12m / openings_12m_before - 1 end as openings_change,
    case when openings_12m_before - shared_12m_before >= 50
        then (openings_12m - shared_12m) / (openings_12m_before - shared_12m_before) - 1
    end as openings_change_elsewhere,
    month = max(month) over () as is_latest
from compared
