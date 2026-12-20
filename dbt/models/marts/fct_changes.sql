-- Unusual changes by industry and month: the trend rules tested in notebooks/method_tests.py.
--
-- Openings and closures are judged against the whole economy, so a change that hits everyone
-- doesn't flag every industry. Sales are judged on their own. Thresholds are in dbt_project.yml.
--
-- state: new        no flag like it in the previous six months
--        continuing  flagged before within six months
--        ended       flagged last month, not this month
--
-- codes_check: in May 2026 new businesses moved to the SSIC 2025 industry codes, so a jump in
-- openings may only be a change of label. SingStat lists which codes are new or redefined. This
-- leaves those codes out of the months that straddle the move, and asks if what remains still moved
-- at least half as far as the rule needs. If so the flag holds up.

{% set new_codes = "date '" ~ var('new_codes_from') ~ "'" %}

with industries as (

    select
        industry.*,
        economy.openings_change as economy_openings_change,
        economy.closures_change as economy_closures_change,
        (1 + industry.openings_change) / (1 + economy.openings_change) as openings_ratio,
        (1 + industry.closures_change) / (1 + economy.closures_change) as closures_ratio
    from {{ ref('fct_industry_monthly') }} as industry
    inner join {{ ref('fct_industry_monthly') }} as economy
        on economy.month = industry.month and economy.level = 'economy'
    where industry.level = 'industry'

),

rules as (

    select
        month, industry_id, industry, sector_id, sector,
        'openings up' as kind, openings_12m as value_now, openings_12m_before as value_before,
        openings_change as change, economy_openings_change as economy_change, 12 as months_compared,
        openings_ratio >= 1 + {{ var('trend_rise') }}
            and greatest(openings_12m, openings_12m_before) >= {{ var('trend_min_count') }} as hit
    from industries
    union all
    select
        month, industry_id, industry, sector_id, sector,
        'openings down', openings_12m, openings_12m_before,
        openings_change, economy_openings_change, 12,
        openings_ratio <= 1 - {{ var('trend_fall') }}
            and greatest(openings_12m, openings_12m_before) >= {{ var('trend_min_count') }}
    from industries
    union all
    select
        month, industry_id, industry, sector_id, sector,
        'closures up', closures_compared, closures_before,
        closures_change, economy_closures_change, closures_months,
        closures_ratio >= 1 + {{ var('trend_rise') }}
            and greatest(closures_compared, closures_before) >= {{ var('trend_min_count') }}
    from industries
    union all
    select
        month, industry_id, industry, sector_id, sector,
        'sales up', sales_12m, sales_12m / (1 + sales_change),
        sales_change, null, 12,
        sales_change >= {{ var('trend_sales') }}
    from industries
    union all
    select
        month, industry_id, industry, sector_id, sector,
        'sales down', sales_12m, sales_12m / (1 + sales_change),
        sales_change, null, 12,
        sales_change <= -{{ var('trend_sales') }}
    from industries

),

marked as (

    select
        * exclude (hit),
        coalesce(hit, false) as hit,
        coalesce(lag(hit) over each_rule, false) as hit_last_month,
        coalesce(bool_or(hit) over (
            partition by industry_id, kind order by month
            rows between {{ var('trend_quiet_months') }} preceding and 1 preceding
        ), false) as hit_recently
    from rules
    window each_rule as (partition by industry_id, kind order by month)

),

episodes as (

    select
        *,
        max(case when hit and not hit_recently then month end) over (
            partition by industry_id, kind order by month
        ) as since
    from marked

),

flags as (

    select *
    from episodes
    -- A month that can't be checked doesn't end a run.
    where (hit or hit_last_month) and change is not null and month >= date '2015-01-01'

),

-- All industries: this year's openings for each one a year earlier, month by month.
economy as (

    select month, sum(openings) / sum(openings_year_before) as growth
    from {{ ref('int_code_month') }}
    group by month

),

-- Openings that can be compared like for like, and what they'd be if they had followed the economy.
like_for_like as (

    select
        flags.month,
        flags.industry_id,
        flags.kind,
        sum(codes.openings) as openings,
        sum(codes.openings_year_before) as openings_before,
        sum(codes.openings_year_before * economy.growth) as expected
    from flags
    inner join {{ ref('int_code_month') }} as codes
        on codes.industry_id = flags.industry_id
        and codes.month between flags.month - interval 11 month and flags.month
        and (
            not codes.meaning_changed
            or codes.month < {{ new_codes }}
            or codes.month >= {{ new_codes }} + interval 12 month
        )
    inner join economy on economy.month = codes.month
    where flags.kind like 'openings%'
    group by all

),

checked as (

    select
        flags.*,
        case
            when flags.kind not like 'openings%'
                or flags.month < {{ new_codes }}
                or flags.month >= {{ new_codes }} + interval 23 month then 'not affected'
            when greatest(like_for_like.openings, like_for_like.openings_before) >= 20
                and case
                    when flags.kind = 'openings up'
                        then like_for_like.openings >= like_for_like.expected * (1 + {{ var('trend_rise') }} / 2)
                    else like_for_like.openings <= like_for_like.expected * (1 - {{ var('trend_fall') }} / 2)
                end then 'holds up'
            else 'may be new codes'
        end as codes_check,
        -- Why a flag may be new codes, so the text can say what was found.
        case
            when greatest(coalesce(like_for_like.openings, 0), coalesce(like_for_like.openings_before, 0)) < 20
                then 'too few to test'
            when (flags.kind = 'openings up') = (like_for_like.openings < like_for_like.expected)
                then 'other direction'
            else 'smaller change'
        end as codes_finding
    from flags
    left join like_for_like using (month, industry_id, kind)

),

-- When was a change this big last seen?
last_seen as (

    select flags.industry_id, flags.kind, flags.month, max(earlier.month) as last_this_big
    from flags
    inner join marked as earlier
        on earlier.industry_id = flags.industry_id
        and earlier.kind = flags.kind
        and earlier.month < flags.month
        and greatest(earlier.value_now, earlier.value_before)
            >= case when flags.kind like 'sales%' then 0 else {{ var('trend_min_count') }} end
        and case
            when flags.kind like '%up' then earlier.change >= flags.change
            else earlier.change <= flags.change
        end
    group by all

)

select
    flags.month,
    flags.industry_id,
    flags.industry,
    flags.sector_id,
    flags.sector,
    flags.kind,
    case
        when not flags.hit then 'ended'
        when flags.hit_recently then 'continuing'
        else 'new'
    end as state,
    flags.since,
    date_diff('month', flags.since, flags.month) + 1 as months_running,
    cast(flags.value_now as double) as value_now,
    cast(flags.value_before as double) as value_before,
    flags.change,
    flags.economy_change,
    flags.months_compared,
    flags.codes_check,
    case when flags.codes_check = 'may be new codes' then flags.codes_finding end as codes_finding,
    -- Only worth saying when it was a while ago, and when both compare a full 12 months.
    case
        when flags.months_compared = 12 and date_diff('month', last_seen.last_this_big, flags.month) >= 24
            then last_seen.last_this_big
    end as last_this_big,
    -- How far from what the economy's change would suggest, allowing for the size of the industry.
    -- Used only to put changes in order.
    case
        when flags.kind like 'sales%' then 50 * abs(flags.change)
        else abs(flags.value_now - flags.value_before * (1 + flags.economy_change))
            / sqrt(flags.value_before * (1 + flags.economy_change) + 1)
    end as strength,
    flags.month = (select max(month) from marked where marked.kind = flags.kind and marked.change is not null) as is_latest,
    case
        when flags.kind like 'sales%'
            then {{ signed_percent('flags.change') }} || ' over 12 months'
        else format('{:,} in {} months, was {:,} a year earlier ({}; all industries {})',
            flags.value_now::int, flags.months_compared, flags.value_before::int,
            {{ signed_percent('flags.change') }}, {{ signed_percent('flags.economy_change') }})
    end as reason
from checked as flags
left join last_seen using (industry_id, kind, month)
