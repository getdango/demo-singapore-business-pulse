-- What happened to businesses on ACRA's register each month, by industry.
--
-- ACRA publishes no history, so most of this comes from comparing two monthly releases. Those columns
-- are blank for the first release we saved (November 2026), not zero. Registrations and strike-offs have
-- dates of their own, so they are filled in from the start.
--
-- Industry is the one a business lists now, so "joined" counts businesses that switched into it.

with releases as (

    select data_month, row_number() over (order by data_month) as release_number
    from (select distinct data_month from {{ ref('int_filing_due_months') }})

),

events as (

    select
        events.event_month as month,
        unnest(['all', events.sector_id, events.industry_id]) as industry_id,
        events.event,
        events.date_source,
        events.from_value
    from {{ ref('int_entity_events') }} as events
    where events.event_month in (select data_month from releases)

),

moved as (

    select events.*, map.industry_id as from_industry_id, map.sector_id as from_sector_id
    from events
    left join {{ ref('int_industry_map') }} as map
        on events.event = 'changed industry' and map.ssic_code = events.from_value

),

counted as (

    select
        month,
        industry_id,
        count(*) filter (event = 'opened') as registered,
        count(*) filter (event = 'closed' and date_source = 'gazette') as struck_off,
        count(*) filter (event = 'closed' and date_source = 'snapshot') as closed_other,
        count(*) filter (event = 'started closing') as started_closing,
        count(*) filter (event = 'returned to live') as returned,
        -- A change of code inside the same industry isn't a move.
        count(*) filter (
            event = 'changed industry'
            and from_industry_id is distinct from industry_id
            and from_sector_id is distinct from industry_id
            and industry_id <> 'all'
        ) as joined
    from moved
    group by all

)

select
    releases.data_month as month,
    releases.data_month = max(releases.data_month) over () as is_latest,
    releases.release_number = 1 as is_first_release,
    industries.industry_id,
    industries.level,
    industries.industry,
    coalesce(counted.registered, 0) as registered,
    coalesce(counted.struck_off, 0) as struck_off,
    case when releases.release_number > 1 then coalesce(counted.closed_other, 0) end as closed_other,
    case when releases.release_number > 1 then coalesce(counted.started_closing, 0) end as started_closing,
    case when releases.release_number > 1 then coalesce(counted.returned, 0) end as returned,
    case when releases.release_number > 1 and industries.level <> 'economy'
        then coalesce(counted.joined, 0) end as joined
from releases
cross join {{ ref('industries') }} as industries
left join counted on counted.month = releases.data_month and counted.industry_id = industries.industry_id
