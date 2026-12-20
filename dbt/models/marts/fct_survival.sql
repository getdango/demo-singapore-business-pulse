-- Of the businesses registered in each year, how many are still open today?
--
-- 'Still open' means live on ACRA's latest register. Businesses being wound up or struck off
-- don't count as open. Those that converted to another legal form are left out, because the
-- business carried on. Industry is today's, so a business that switched counts under its new one.

with entities as (

    select
        year(registered_on) as start_year,
        data_month,
        industry_id,
        sector_id,
        entity_type_group,
        status_group = 'live' as is_open
    from {{ ref('int_entities_current') }}
    where status_group <> 'converted' and year(registered_on) >= 2005

),

counted as (

    select
        entities.start_year,
        levels.industry_id,
        types.entity_type_group,
        max(entities.data_month) as data_month,
        count(*) as started,
        count(*) filter (entities.is_open) as still_open
    from entities
    cross join lateral (
        select unnest(['all', entities.sector_id, entities.industry_id]) as industry_id
    ) as levels
    cross join lateral (
        select unnest(['all types', entities.entity_type_group]) as entity_type_group
    ) as types
    group by all

)

select
    counted.start_year,
    counted.industry_id,
    industries.level,
    industries.industry,
    industries.sector_id,
    counted.entity_type_group,
    counted.data_month,
    counted.started,
    counted.still_open,
    -- A share of a handful of businesses says little.
    case when counted.started >= 50 then counted.still_open / counted.started end as share_open
from counted
left join {{ ref('industries') }} as industries using (industry_id)
