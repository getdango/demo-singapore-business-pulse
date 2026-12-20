-- Which kinds of business are opening? New businesses by five-digit industry code over the latest
-- 12 months, against the 12 before.
--
-- This breaks each industry into its parts, so a change can be traced to what is behind it. Counts
-- come from ACRA's register and can differ slightly from SingStat's industry totals.

with latest as (

    select max(month) as month from {{ ref('int_code_month') }}

),

codes as (

    select
        latest.month,
        code_month.ssic_code,
        code_month.title,
        code_month.industry_id,
        code_month.change_2025,
        code_month.meaning_changed,
        sum(code_month.openings)::bigint as openings_12m,
        sum(code_month.openings_year_before)::bigint as openings_12m_before
    from {{ ref('int_code_month') }} as code_month
    cross join latest
    where code_month.month > latest.month - interval 12 month
    group by all

),

added as (

    select
        *,
        openings_12m - openings_12m_before as added,
        -- Share of the industry's rise, or of its fall: only codes moving the same way count.
        (openings_12m - openings_12m_before) / nullif(sum(openings_12m - openings_12m_before) over (
            partition by industry_id, sign(openings_12m - openings_12m_before)
        ), 0) as share_of_change
    from codes

)

select
    added.month,
    added.ssic_code,
    added.title,
    added.industry_id,
    industries.industry,
    industries.sector_id,
    sectors.industry as sector,
    added.openings_12m,
    added.openings_12m_before,
    added.added,
    case when added.openings_12m_before >= 20
        then added.openings_12m / added.openings_12m_before - 1 end as openings_change,
    case when added.added <> 0 then added.share_of_change end as share_of_change,
    added.change_2025,
    added.meaning_changed
from added
left join {{ ref('industries') }} as industries using (industry_id)
left join {{ ref('industries') }} as sectors on sectors.industry_id = industries.sector_id
