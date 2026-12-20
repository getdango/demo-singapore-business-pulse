-- Of the businesses now one, three and five years old, how many are still open?
--
-- Each group is a rolling 12 months of registrations, so it is always the same age: "1" means
-- registered 12 to 24 months before the latest release. Calendar years would jump each February,
-- when last year's newcomers, some a month old, would start counting as one year old.
--
-- 'Still open' and the businesses left out are as in fct_survival.

with entities as (

    select
        entities.*,
        -- Full years between registration and the end of the release's month.
        date_diff('month', registered_on, last_day(data_month) + interval 1 day) // 12 as years_old
    from {{ ref('int_entities_current') }} as entities
    where status_group <> 'converted'

),

counted as (

    select
        entities.years_old,
        levels.industry_id,
        types.entity_type_group,
        max(entities.data_month) as data_month,
        count(*) as started,
        count(*) filter (entities.status_group = 'live') as still_open
    from entities
    cross join lateral (
        select unnest(['all', entities.sector_id, entities.industry_id]) as industry_id
    ) as levels
    cross join lateral (
        select unnest(['all types', entities.entity_type_group]) as entity_type_group
    ) as types
    where entities.years_old in (1, 3, 5)
    group by all

)

select
    counted.years_old,
    counted.industry_id,
    industries.level,
    industries.industry,
    industries.sector_id,
    counted.entity_type_group,
    counted.data_month,
    counted.started,
    counted.still_open,
    case when counted.started >= 50 then counted.still_open / counted.started end as share_open
from counted
left join {{ ref('industries') }} as industries using (industry_id)
