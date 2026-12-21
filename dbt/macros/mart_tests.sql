{# Tests for the marts. They live in macros/ because Dango doesn't send dbt/tests/ to the server. #}

{# Fails on values outside a range. Blanks are fine. #}
{% test within(model, column_name, lowest, highest) %}

select {{ column_name }}
from {{ model }}
where {{ column_name }} < {{ lowest }} or {{ column_name }} > {{ highest }}

{% endtest %}


{#
    Every number written in an insight must come from the figures behind it. The template can't
    break this, but text reworded by a language model could.
#}
{% test numbers_match_figures(model, changes, codes) %}

with written as (

    select
        insights.industry_id,
        insights.kind,
        insights.month,
        unnest(regexp_extract_all(
            replace(replace(lower(insights.headline || ' ' || insights.what_happened),
                lower(coalesce(insights.driver, '')), ''), ',', ''),
            '[0-9]+(\.[0-9]+)?'
        )) as number,
        [
            round(changes.value_now),
            round(changes.value_before),
            changes.months_compared,
            year(changes.month),
            year(changes.last_this_big),
            round(100 * abs(changes.change)),
            round(100 * abs(changes.economy_change)),
            year(date '{{ var('new_codes_from') }}'),
            driver.openings_12m,
            driver.openings_12m_before
        ] as figures
    from {{ model }} as insights
    left join {{ changes }} as changes
        on changes.industry_id = insights.industry_id
        and changes.kind = insights.kind
        and changes.month = insights.month
    left join {{ codes }} as driver
        on driver.industry_id = insights.industry_id and driver.title = insights.driver
        -- The driver must cover the same 12 months as the total beside it.
        and driver.month = insights.month

)

select *
from written
where not list_contains(figures, cast(number as double))

{% endtest %}


{# The same for the industry guide: its numbers must be this industry's own or the economy's. #}
{% test guide_matches_figures(model, conditions, monthly, stress, survival) %}

with figures as (

    select industry_id, round(100 * abs(change)) as figure from {{ conditions }}
    union
    select industry_id, round(100 * abs(active_change)) from {{ monthly }} where is_latest
    union
    select industry_id, round(active_estimate) from {{ monthly }} where is_latest
    union
    select industry_id, unnest([round(100 * late_share), round(100 * abs(closures_change))]) from {{ stress }} where is_latest
    union
    select industry_id, round(100 * share_open) from {{ survival }} where years_old = 5 and entity_type_group = 'all types'

),

written as (

    select
        industry_id,
        position,
        unnest(regexp_extract_all(replace(answer || ' ' || comparison, ',', ''), '[0-9]+(\.[0-9]+)?'))::double as number
    from {{ model }}

)

select written.*
from written
where not exists (
        select 1 from figures
        where figures.figure = written.number and figures.industry_id in (written.industry_id, 'all')
    )

{% endtest %}


{# Survival must count every business once: types and industries add up to the total. #}
{% test survival_adds_up(model) %}

select start_year
from {{ model }}
group by start_year
having sum(started) filter (level = 'economy' and entity_type_group = 'all types')
        <> sum(started) filter (level = 'industry' and entity_type_group <> 'all types')
    or sum(still_open) filter (level = 'economy' and entity_type_group = 'all types')
        <> sum(still_open) filter (level = 'industry' and entity_type_group <> 'all types')

{% endtest %}
