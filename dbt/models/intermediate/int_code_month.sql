-- New businesses by five-digit industry code and month since 2020, with the same month a year earlier.
--
-- Counted from ACRA's register, because SingStat only publishes wider industries. ACRA converted
-- every business to the SSIC 2025 codes, so each is counted under its current code.

with counted as (

    select
        cast(date_trunc('month', registered_on) as date) as month,
        ssic_code,
        industry_id,
        count(*) as openings
    from {{ ref('int_entities_current') }}
    where registered_on >= date '2019-01-01' and registered_on <= last_day(data_month)
        and ssic_code is not null
    group by all

),

with_year_before as (

    select month, ssic_code, industry_id, openings, 0 as openings_year_before
    from counted
    union all
    select cast(month + interval 12 month as date), ssic_code, industry_id, 0, openings
    from counted

)

select
    counted.month,
    counted.ssic_code,
    counted.industry_id,
    codes.title,
    codes.change_2025,
    codes.meaning_changed,
    sum(counted.openings)::bigint as openings,
    sum(counted.openings_year_before)::bigint as openings_year_before
from with_year_before as counted
left join {{ ref('ssic_codes') }} as codes using (ssic_code)
where counted.month >= date '2020-01-01'
    and counted.month <= (select max(data_month) from {{ ref('int_entities_current') }})
group by all
