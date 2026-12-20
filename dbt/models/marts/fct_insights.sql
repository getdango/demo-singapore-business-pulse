-- The latest unusual changes, written out in plain words.
--
-- Template text: dbt picks the findings and fills in every number, so nothing can be made up.
-- A language model could later reword these, but would only ever see industry totals.

with changes as (

    select * from {{ ref('fct_changes') }} where is_latest and state <> 'ended'

),

-- What to check, from the industry guide: one row for each kind of reader.
checks as (

    select industry_id, topic, answer, comparison from {{ ref('fct_industry_guide') }} where part = 'checks'

),

-- The kind of business behind most of a change in openings, where one stands out.
drivers as (

    select
        codes.month,
        codes.industry_id,
        case when codes.added > 0 then 'openings up' else 'openings down' end as kind,
        codes.title,
        codes.openings_12m,
        codes.openings_12m_before,
        codes.share_of_change,
        codes.change_2025
    from {{ ref('fct_openings_by_code') }} as codes
    where codes.share_of_change >= 0.3
    qualify row_number() over (
            partition by codes.industry_id, sign(codes.added) order by abs(codes.added) desc, codes.ssic_code
        ) = 1

),

written as (

    select
        changes.*,
        drivers.title as driver,
        drivers.change_2025 as driver_code,
        case changes.kind
            when 'openings up' then changes.industry || ': more businesses opening'
            when 'openings down' then changes.industry || ': fewer businesses opening'
            when 'closures up' then changes.industry || ': more businesses closing'
            when 'sales up' then changes.industry || ': sales growing fast'
            when 'sales down' then changes.industry || ': sales falling'
        end
        || case when changes.codes_check = 'may be new codes' then ' (may be a change of label)' else '' end as headline,
        case
            when changes.kind like 'sales%' then
                'Sales after inflation in the 12 months to ' || strftime(changes.month, '%B %Y') || ' '
                || {{ change_in_words('changes.change') }} || ' on the 12 months before.'
            else
                format('{:,} {} in the {} {}months to {}, {} from {:,} a year earlier ({}). Across all industries the change was {}.',
                    changes.value_now::int,
                    case when changes.kind like 'openings%' then 'opened' else 'closed' end,
                    changes.months_compared,
                    case when changes.months_compared < 12 then 'comparable ' else '' end,
                    strftime(changes.month, '%B %Y'),
                    case when changes.change > 0 then 'up' else 'down' end,
                    changes.value_before::int,
                    {{ signed_percent('changes.change') }},
                    {{ signed_percent('changes.economy_change') }})
        end
        || case
            when changes.last_this_big is null then ''
            else ' It was the biggest ' || case when changes.change > 0 then 'rise' else 'fall' end
                || ' since ' || strftime(changes.last_this_big, '%B %Y') || '.'
        end
        || case
            when changes.codes_finding = 'too few to test'
                then ' Almost all of it is in codes that are new or redefined since May 2026, so it can''t be checked.'
            when changes.codes_finding = 'other direction'
                then ' But leaving out codes that are new or redefined since May 2026, openings went the other way.'
            when changes.codes_finding = 'smaller change'
                then ' Leaving out codes that are new or redefined since May 2026, the change is too small to flag.'
            else ''
        end
        || case
            when drivers.title is null then ''
            else case when drivers.share_of_change >= 0.5 then ' Most of it is in ' else ' The largest part is in ' end
                || lower(left(drivers.title, 1)) || substr(drivers.title, 2)
                || format(' ({:,}, {} from {:,}', drivers.openings_12m,
                    case when changes.change > 0 then 'up' else 'down' end, drivers.openings_12m_before)
                || case
                    when drivers.change_2025 like '%new%' then '; a new code'
                    when drivers.change_2025 like '%redefined%' then '; a code redefined in 2026'
                    else ''
                end
                || ').'
        end as what_happened,
        case
            when changes.codes_check = 'may be new codes' then
                'Don''t read this as growth or decline yet. Some new businesses may simply be choosing a different code, so look at similar industries too.'
            else checks.answer || ' ' || checks.comparison
        end as what_to_check
    from changes
    left join checks
        on checks.industry_id = changes.industry_id
        and checks.topic = case
            when changes.kind like 'openings%' then 'Opening or expanding'
            when changes.kind like 'closures%' then 'Supplying or lending'
            else 'Already running one'
        end
    -- SingStat's openings arrive before ACRA's register. Until the register catches up, name no driver.
    left join drivers
        on drivers.industry_id = changes.industry_id
        and drivers.kind = changes.kind
        and drivers.month = changes.month
        -- ACRA's count can differ slightly from SingStat's. A part can't be bigger than its total.
        and drivers.openings_12m <= changes.value_now
        and drivers.openings_12m_before <= changes.value_before

)

select
    row_number() over (
        order by (state = 'new') desc, (codes_check = 'may be new codes'), strength desc, industry_id, kind
    ) as position,
    month,
    industry_id,
    industry,
    sector_id,
    sector,
    kind,
    state,
    since,
    headline,
    what_happened,
    what_to_check,
    value_now,
    value_before,
    change,
    economy_change,
    months_compared,
    codes_check,
    driver,
    driver_code,
    'template' as written_by
from written
