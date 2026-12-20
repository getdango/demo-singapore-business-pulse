-- What period each source covers, and when the next one should be in.
--
-- next_expected_by is the end of the next month or quarter plus the longest wait we'd call normal.
-- The waits are our own estimates from how each source has published, not official release dates.
-- scripts/check_data_age.py fails when a date has passed, so a stalled source shows up.

-- A source with several tables is as recent as its oldest one, so one stalled table shows up even
-- when the others are up to date.

with singstat as (

    select
        case
            when observations.dataset like 'openings%' or observations.dataset like 'closures%' then 2
            when observations.frequency = 'month' then 3
            else 4
        end as position,
        observations.dataset,
        max(observations.frequency) as frequency,
        max(observations.period_start) as last_period,
        max(datasets.last_updated_at)::date as updated_on
    from {{ ref('stg_singstat__observations') }} as observations
    left join {{ ref('stg_singstat__datasets') }} as datasets using (dataset)
    where observations.value is not null
    group by all

),

mom as (

    select max(quarter) as quarter from {{ ref('stg_mom__job_vacancy_rates') }}
    union all
    select max(quarter) from {{ ref('stg_mom__retrenchments') }}

),

periods as (

    select 1 as position, 'month' as frequency, 30 as normal_wait, max(data_month) as last_period,
        max(published_at)::date as published_on
    from {{ ref('stg_acra__files') }}

    union all

    select
        position,
        max(frequency),
        case position when 2 then 20 when 3 then 50 else 75 end,
        min(last_period),
        arg_min(updated_on, last_period)
    from singstat
    group by position

    union all

    select 5, 'month', 25, date_trunc('month', max(struck_off_date))::date, null
    from {{ ref('stg_gazette__struck_off') }}

    union all

    select 6, 'quarter', 50, make_date(left(max(quarter), 4)::int, 3 * right(max(quarter), 1)::int - 2, 1), null
    from {{ ref('stg_ura__commercial_rental_index') }}

    union all

    select 7, 'quarter', 115, make_date(left(min(quarter), 4)::int, 3 * right(min(quarter), 1)::int - 2, 1), null
    from mom

)

select
    position,
    case position
        when 1 then 'ACRA business register'
        when 2 then 'SingStat openings and closures'
        when 3 then 'SingStat retail and F&B sales'
        when 4 then 'SingStat output, profits and labour costs'
        when 5 then 'Government Gazette strike-off notices'
        when 6 then 'URA commercial rents'
        when 7 then 'MOM job vacancies and job cuts'
    end as source,
    case position
        when 1 then 'Number of businesses, survival, late filings'
        when 2 then 'Openings and closures by industry'
        when 3 then 'Demand in retail and F&B'
        when 4 then 'Conditions by sector'
        when 5 then 'Exact strike-off dates'
        when 6 then 'Rent'
        when 7 then 'Hiring and job losses'
    end as used_for,
    case frequency
        when 'quarter' then 'Q' || quarter(last_period) || ' ' || year(last_period)
        else strftime(last_period, '%b %Y')
    end as covers_up_to,
    published_on,
    cast(
        last_day(last_period + case frequency when 'quarter' then interval 5 month else interval 1 month end)
        + to_days(normal_wait) as date
    ) as next_expected_by
from periods
