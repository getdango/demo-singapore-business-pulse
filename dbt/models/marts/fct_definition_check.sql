-- Where our own counts differ from official ones, and other checks worth showing on a dashboard.
--
-- Dango hides dbt test warnings during a sync, so checks that only warn are shown here as well.

with ours as (

    select year(registered_on) as year, industry_id, count(*) as openings
    from {{ ref('int_entities_current') }}
    group by all

),

-- Only whole years, plus this year up to the month both sources cover.
singstat as (

    select year(month) as year, industry_id, industry, sum(openings) as openings
    from {{ ref('int_industry_month') }}
    where level = 'industry'
        and month >= date '2015-01-01'
        and month <= (select max(data_month) from {{ ref('int_entities_current') }})
    group by all

),

missing as (

    select count(*) as entities
    from (select distinct uen from {{ ref('int_entity_versions') }})
    where uen not in (select uen from {{ ref('int_entities_current') }})

)

select
    'Openings against SingStat' as check_name,
    singstat.year,
    singstat.industry_id,
    singstat.industry,
    coalesce(ours.openings, 0) as our_count,
    singstat.openings::bigint as official_count,
    coalesce(ours.openings, 0) / nullif(singstat.openings, 0) - 1 as difference,
    case
        when singstat.openings < {{ var('trend_min_count') }} then 'too few to judge'
        when abs(coalesce(ours.openings, 0) / singstat.openings - 1) <= 0.1 then 'fine'
        else 'look closer'
    end as result
from singstat
left join ours using (year, industry_id)

union all

select
    'Businesses missing from the latest ACRA release',
    (select year(max(data_month)) from {{ ref('int_entities_current') }}),
    'all',
    'All industries',
    missing.entities,
    0,
    null,
    case when missing.entities = 0 then 'fine' else 'look closer' end
from missing

union all

-- One notice, from September 2023, is a scan with no text. More than that means something changed.
select
    'Gazette notices that could not be read',
    (select year(max(data_month)) from {{ ref('int_entities_current') }}),
    'all',
    'All industries',
    count(*),
    0,
    null,
    case when count(*) <= 1 then 'fine' else 'look closer' end
from {{ ref('stg_gazette__documents') }}
where problem is not null
