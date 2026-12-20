-- What happened to each entity and when: one row per event.
--
-- date_source says how we know the date:
--   register  ACRA's registration date
--   gazette   the exact strike-off date, for companies and LLPs since 2020
--   snapshot  seen by comparing two monthly releases, so only the month is known
--
-- Closures found only in the first release have no date, so they are not events.

with entities as (

    select * from {{ ref('int_entities_current') }}

),

opened as (

    select
        uen,
        'opened' as event,
        registered_on as event_date,
        'register' as date_source,
        cast(null as varchar) as from_value,
        ssic_code as to_value
    from entities

),

struck_off as (

    select uen, 'closed', struck_off_date, 'gazette', null, 'struck off'
    from {{ ref('stg_gazette__struck_off') }}

),

-- Only entities with more than one row in the change log have changed.
versions as (

    select
        log.uen,
        log.published_at,
        last_day(log.data_month) as seen_on,
        statuses.status_group,
        lpad(log.primary_ssic_code, 5, '0') as ssic_code
    from {{ ref('int_entity_versions') }} as log
    left join {{ ref('entity_statuses') }} as statuses using (entity_status)
    where log.uen in (
        select uen from {{ ref('int_entity_versions') }} where change_type = 'changed'
    )

),

steps as (

    select
        *,
        lag(status_group) over each_entity as old_group,
        lag(ssic_code) over each_entity as old_ssic_code,
        row_number() over each_entity as step
    from versions
    window each_entity as (partition by uen order by published_at)

),

status_changes as (

    select
        steps.uen,
        case steps.status_group
            when 'closed' then 'closed'
            when 'converted' then 'converted'
            when 'closing' then 'started closing'
            when 'live' then 'returned to live'
        end as event,
        steps.seen_on,
        'snapshot',
        steps.old_group,
        steps.status_group
    from steps
    where steps.step > 1
        and steps.status_group is distinct from steps.old_group
        -- The gazette has the exact date of a strike-off, so don't count it twice.
        and not (
            steps.status_group = 'closed'
            and exists (
                select 1
                from {{ ref('stg_gazette__struck_off') }} as gazette
                where gazette.uen = steps.uen
                    and gazette.struck_off_date between steps.seen_on - interval 100 day and steps.seen_on
            )
        )

),

industry_changes as (

    select uen, 'changed industry', seen_on, 'snapshot', old_ssic_code, ssic_code
    from steps
    where step > 1 and ssic_code is distinct from old_ssic_code

),

events as (

    select * from opened
    union all
    select * from struck_off
    union all
    select * from status_changes
    union all
    select * from industry_changes

)

select
    events.uen,
    events.event,
    events.event_date,
    cast(date_trunc('month', events.event_date) as date) as event_month,
    events.date_source,
    events.from_value,
    events.to_value,
    entities.entity_type_group,
    entities.industry_id,
    entities.sector_id
from events
left join entities using (uen)
