-- The latest month in a few plain sentences, for the top of the first dashboard.
-- Template text: every number comes from another mart.

with sectors as (

    select * from {{ ref('fct_industry_position') }} where level = 'sector' and sector_id <> 'other'

),

-- Net score: measures getting easier less those getting harder.
extremes as (

    select
        min(easier - harder) as worst,
        max(easier - harder) as best
    from sectors

),

hardest as (

    select
        string_agg(industry, ' and ' order by industry) as names,
        any_value(lower(harder_on)) as measures,
        count(*) as sectors,
        any_value(harder) as harder,
        any_value(easier) as easier
    from sectors
    where easier - harder = (select worst from extremes) and (select worst from extremes) < 0

),

easiest as (

    select string_agg(industry, ' and ' order by industry) as names, count(*) as sectors
    from sectors
    where easier - harder = (select best from extremes) and (select best from extremes) > 0

),

economy as (

    select * from {{ ref('fct_industry_monthly') }} where is_latest and level = 'economy'

),

output as (

    select change, latest_month from {{ ref('fct_industry_conditions') }} where industry_id = 'all' and measure = 'output'

),

flags as (

    select
        count(*) filter (state = 'new') as new_flags,
        count(*) filter (state = 'new' and codes_check = 'may be new codes') as doubtful,
        string_agg(industry, ', ' order by position) filter (state = 'new' and codes_check <> 'may be new codes') as names
    from {{ ref('fct_insights') }}

)

select
    1 as position,
    'The economy' as topic,
    format('{:,} businesses opened in the 12 months to {} ({} on the year before). The number of businesses {}',
        economy.openings_12m::int, strftime(economy.month, '%B %Y'), {{ signed_percent('economy.openings_change') }},
        {{ change_in_words('economy.active_change') }})
    || coalesce(' and output after inflation ' || {{ change_in_words('output.change') }} || '.', '.') as summary
from economy
left join output on true

union all

select
    2,
    'Getting harder',
    case
        when names is null then 'No sector has more measures getting harder than easier.'
        when sectors = 1 then format('{}: {} of its measures got harder ({}) and {} got easier.', names, harder, measures,
            case easier when 0 then 'none' else easier::varchar end)
        else names || ' have the most measures getting harder.'
    end
from hardest

union all

select
    3,
    'Getting easier',
    case
        when names is null then 'No sector has more measures getting easier than harder.'
        else names || case sectors when 1 then ' has' else ' have' end || ' the most measures getting easier.'
    end
from easiest

union all

select
    4,
    'New this month',
    case
        when new_flags = 0 then 'No industry moved far enough from the rest of the economy to be flagged.'
        else format('{} unusual {}', new_flags, case new_flags when 1 then 'change' else 'changes' end)
            || case when doubtful > 0 then format(', of which {} may only be a change of label', doubtful) else '' end
            || coalesce('. Look at: ' || names || '.', '.')
    end
from flags
