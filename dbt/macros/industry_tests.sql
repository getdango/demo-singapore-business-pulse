{# Tests for the industry map. They live in macros/ because Dango doesn't send dbt/tests/ to the server. #}

{# Fails if more than max_share of rows have no value. #}
{% test mostly_filled(model, column_name, max_share=0.02) %}

select count(*) filter (where {{ column_name }} is null) as missing, count(*) as total
from {{ model }}
having count(*) filter (where {{ column_name }} is null) > {{ max_share }} * count(*)

{% endtest %}


{# Industries must add up to sectors, and sectors to the economy, in every month. #}
{% test levels_add_up(model, columns) %}

{% for column in columns %}
select month, '{{ column }}' as measure
from {{ model }}
group by month
having sum({{ column }}) filter (where level = 'economy')
        is distinct from sum({{ column }}) filter (where level = 'sector')
    or sum({{ column }}) filter (where level = 'economy')
        is distinct from sum({{ column }}) filter (where level = 'industry')
{{ 'union all' if not loop.last }}
{% endfor %}

{% endtest %}


{# Every series named in the industries seed must have data, so a renamed series is noticed. #}
{% test mapped_series_have_data(model, industries, measures) %}

{% for series, measure in measures.items() %}
select map.industry_id, '{{ measure }}' as measure
from {{ industries }} as map
left join {{ model }} as months on months.industry_id = map.industry_id
where map.{{ series }} is not null
group by map.industry_id
having count(months.{{ measure }}) = 0
{{ 'union all' if not loop.last }}
{% endfor %}

{% endtest %}


{# Openings counted from ACRA's register should be close to SingStat's, for industries of some size. #}
{% test openings_match_singstat(model, entities, max_difference=0.1, min_openings=100, since=2022) %}

with ours as (

    select industry_id, count(*) as openings
    from {{ entities }}
    where year(registered_on) >= {{ since }}
    group by industry_id

),

theirs as (

    select industry_id, sum(openings) as openings
    from {{ model }}
    where level = 'industry' and year(month) >= {{ since }}
    group by industry_id

)

select theirs.industry_id, ours.openings as ours, theirs.openings as singstat
from theirs
left join ours using (industry_id)
where theirs.openings >= {{ min_openings }}
    and abs(coalesce(ours.openings, 0) - theirs.openings) > {{ max_difference }} * theirs.openings

{% endtest %}
