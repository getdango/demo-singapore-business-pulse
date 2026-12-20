-- Signs of strain in each industry at each month end, from ACRA releases we have saved.
--
-- Companies only. Most sole proprietors don't file annually, and over half of LLPs have an old
-- unfiled date, so including them would swamp the figures.
--
-- Late filing comes before strike-off for single companies, but the method tests didn't show
-- that it predicts which industries will lose businesses. Read it as strain now.
-- Late filing is seasonal: compare with the same month a year earlier.

with registered as (

    select
        counts.data_month,
        map.industry_id,
        map.sector_id,
        statuses.status_group,
        sum(counts.entity_count) as companies
    from {{ ref('int_filing_due_months') }} as counts
    left join {{ ref('entity_statuses') }} as statuses using (entity_status)
    left join {{ ref('int_industry_map') }} as map
        on map.ssic_code = lpad(counts.primary_ssic_code, 5, '0')
    where counts.entity_type = 'Local Company'
    group by all

),

late as (

    select
        filings.data_month,
        map.industry_id,
        map.sector_id,
        sum(filings.entities_that_file) as companies_that_file,
        sum(filings.late) as late,
        sum(filings.late_over_12_months) as late_over_12_months
    from {{ ref('int_late_filings') }} as filings
    left join {{ ref('int_industry_map') }} as map
        on map.ssic_code = lpad(filings.primary_ssic_code, 5, '0')
    where filings.entity_type = 'Local Company'
    group by all

),

registered_levels as (

    select
        data_month,
        unnest(['all', sector_id, industry_id]) as industry_id,
        status_group,
        companies
    from registered

),

late_levels as (

    select
        data_month,
        unnest(['all', sector_id, industry_id]) as industry_id,
        companies_that_file,
        late,
        late_over_12_months
    from late

),

registered_totals as (

    select
        data_month,
        industry_id,
        coalesce(sum(companies) filter (status_group = 'live'), 0) as live_companies,
        coalesce(sum(companies) filter (status_group = 'closing'), 0) as closing_companies
    from registered_levels
    group by data_month, industry_id

),

late_totals as (

    select
        data_month,
        industry_id,
        sum(companies_that_file) as companies_that_file,
        sum(late) as late,
        sum(late_over_12_months) as late_over_12_months
    from late_levels
    group by data_month, industry_id

)

select
    registered_totals.data_month,
    registered_totals.data_month = max(registered_totals.data_month) over () as is_latest,
    registered_totals.industry_id,
    industries.level,
    industries.industry,
    industries.sector_id,
    registered_totals.live_companies::bigint as live_companies,
    late_totals.late::bigint as late,
    late_totals.late_over_12_months::bigint as late_over_12_months,
    registered_totals.closing_companies::bigint as closing_companies,
    case when late_totals.companies_that_file >= {{ var('trend_min_count') }}
        then late_totals.late / late_totals.companies_that_file end as late_share,
    case when late_totals.companies_that_file >= {{ var('trend_min_count') }}
        then late_totals.late_over_12_months / late_totals.companies_that_file end as late_over_12_months_share,
    case when registered_totals.live_companies >= {{ var('trend_min_count') }}
        then registered_totals.closing_companies
            / (registered_totals.live_companies + registered_totals.closing_companies)
    end as closing_share,
    -- How common closing is, not how it changed. All business types, over the latest 12 months.
    case when monthly.active_estimate >= {{ var('trend_min_count') }} and not distorted.any_distorted
        then monthly.closures_12m / ((monthly.active_estimate + year_before.active_estimate) / 2) end as closure_rate,
    monthly.closures_compared,
    monthly.closures_before,
    monthly.closures_months,
    case when greatest(monthly.closures_compared, monthly.closures_before) >= {{ var('trend_min_count') }}
        then monthly.closures_change end as closures_change
from registered_totals
left join late_totals using (data_month, industry_id)
left join {{ ref('industries') }} as industries using (industry_id)
left join {{ ref('fct_industry_monthly') }} as monthly
    on monthly.industry_id = registered_totals.industry_id
    and monthly.month = registered_totals.data_month
left join {{ ref('fct_industry_monthly') }} as year_before
    on year_before.industry_id = registered_totals.industry_id
    and year_before.month = registered_totals.data_month - interval 12 month
left join (
    select month, bool_or(closures_distorted) over (order by month rows 11 preceding) as any_distorted
    from {{ ref('fct_industry_monthly') }}
    where level = 'economy'
) as distorted on distorted.month = registered_totals.data_month
