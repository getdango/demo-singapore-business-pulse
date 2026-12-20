-- Late annual filings at each month end, by industry and legal form.
--
-- Late means: still live, and the due month is this month or earlier. ACRA moves the due
-- date on once an entity files, so a past date means a filing is still outstanding.
--
-- Only entities with a due date are counted. Sole proprietorships and most other
-- partnerships don't file, so they have none.

{{ config(materialized='view') }}

with live as (

    select
        *,
        date_diff('month', due_month, data_month) as months_late
    from {{ ref('int_filing_due_months') }}
    where entity_status like 'Live%'
        and due_month is not null

)

select
    data_month,
    entity_type,
    primary_ssic_code,
    sum(entity_count)::bigint as entities_that_file,
    coalesce(sum(entity_count) filter (months_late >= 0), 0)::bigint as late,
    coalesce(sum(entity_count) filter (months_late = 0), 0)::bigint as late_due_this_month,
    coalesce(sum(entity_count) filter (months_late between 0 and 2), 0)::bigint as late_under_3_months,
    coalesce(sum(entity_count) filter (months_late between 3 and 11), 0)::bigint as late_3_to_12_months,
    coalesce(sum(entity_count) filter (months_late >= 12), 0)::bigint as late_over_12_months
from live
group by data_month, entity_type, primary_ssic_code
