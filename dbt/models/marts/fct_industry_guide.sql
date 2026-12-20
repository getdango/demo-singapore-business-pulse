-- For each industry: how its figures compare with the whole economy, and what to check before
-- acting on them. Template text: every number comes from another mart.
--
-- "Better" and "worse" mean for a business in the industry, against all industries together.

with conditions as (

    select
        industry_id,
        measure,
        value_now,
        change,
        change_text,
        direction,
        case
            when measure = 'sales' then 'sales after inflation'
            when measure = 'output' then 'output after inflation'
            else lower(left(condition, 1)) || substr(condition, 2)
        end as plain_name,
        -- ' across food and beverage' when the figure is for a wider group, blank otherwise.
        case when applies_to = 'this industry' then '' else ' across ' || lower(left(covers, 1)) || substr(covers, 2) end as across
    from {{ ref('fct_industry_conditions') }}

),

-- Sales where an industry has them, output elsewhere.
demand as (

    select * from conditions
    where measure in ('sales', 'output') and direction <> 'too few to say'
    qualify row_number() over (partition by industry_id order by measure desc) = 1

),

survival as (

    select industry_id, share_open
    from {{ ref('fct_survival_by_age') }}
    where years_old = 5 and entity_type_group = 'all types'

),

stress as (

    select * from {{ ref('fct_stress') }} where is_latest

),

figures as (

    select
        industries.month,
        industries.industry_id,
        industries.level,
        industries.industry,
        industries.sector_id,
        industries.sector,
        industries.active_estimate as businesses,
        industries.active_change as businesses_change,
        businesses.direction = 'harder' as crowding,
        demand.plain_name as demand_name,
        demand.across as demand_across,
        demand.change as demand_change,
        labour.change as labour_change,
        labour.across as labour_across,
        profit.change as profit_change,
        profit.across as profit_across,
        survival.share_open as survival,
        stress.late_share,
        stress.closures_months,
        case when stress.closures_compared >= 100 or stress.closures_before >= 100 then stress.closures_change end as closures_change
    from {{ ref('fct_industry_monthly') }} as industries
    left join demand using (industry_id)
    left join conditions as businesses on businesses.industry_id = industries.industry_id and businesses.measure = 'businesses'
    left join conditions as labour on labour.industry_id = industries.industry_id and labour.measure = 'unit_labour_cost'
    left join conditions as profit on profit.industry_id = industries.industry_id and profit.measure = 'operating_surplus'
    left join survival on survival.industry_id = industries.industry_id
    left join stress on stress.industry_id = industries.industry_id
    where industries.is_latest

),

compared as (

    select
        figures.*,
        economy.demand_change as economy_demand,
        economy.businesses_change as economy_businesses,
        economy.labour_change as economy_labour,
        economy.survival as economy_survival,
        economy.late_share as economy_late,
        economy.closures_change as economy_closures,
        -- What stands out. Blank figures never stand out.
        coalesce(figures.survival <= economy.survival - 0.05, false) as short_lived,
        coalesce(figures.late_share >= 1.25 * economy.late_share, false) as files_late,
        coalesce(figures.closures_change >= 0.1 and figures.closures_change >= economy.closures_change + 0.1, false) as more_closing,
        coalesce(figures.labour_change >= 0.02, false) as dearer_labour,
        coalesce(figures.profit_change <= -0.02, false) as lower_profit
    from figures
    cross join (select * from figures where level = 'economy') as economy

),

sentences as (

    select
        *,
        'Only ' || {{ percent('survival') }} || ' of businesses that opened five to six years ago are still open, against '
            || {{ percent('economy_survival') }} || ' across all industries.' as survival_text,
        'The number of businesses ' || {{ change_in_words('businesses_change') }} || ' in a year, while ' || demand_name
            || demand_across || ' ' || {{ change_in_words('demand_change') }} || '.' as demand_text,
        {{ percent('late_share') }} || ' of companies have an overdue annual filing, against ' || {{ percent('economy_late') }}
            || ' across all industries.' as late_text,
        'Closures ' || {{ change_in_words('closures_change') }} || ' on a year earlier, while they '
            || {{ change_in_words('economy_closures') }} || ' across all industries.' as closures_text,
        'Labour cost per unit of output' || labour_across || ' ' || {{ change_in_words('labour_change') }} || '.' as labour_text,
        'Operating profit' || profit_across || ' ' || {{ change_in_words('profit_change') }} || '.' as profit_text
    from compared

),

rows as (

    select
        month, industry_id, level, industry, sector_id, sector,
        'figures' as part,
        unnest([
            {
                'position': 1,
                'topic': 'Is demand growing?',
                'answer': coalesce({{ signed_percent('demand_change') }} || ' ' || demand_name || demand_across, 'No public figures'),
                'comparison': {{ signed_percent('economy_demand') }} || ' output after inflation',
                'verdict': {{ better_or_worse('demand_change - economy_demand', 0.02) }}
            },
            {
                'position': 2,
                'topic': 'Is it getting crowded?',
                'answer': format('{:,} businesses', businesses::int) || coalesce(' (' || {{ signed_percent('businesses_change') }} || ')', '')
                    || coalesce(', demand ' || {{ signed_percent('demand_change') }}, ''),
                'comparison': {{ signed_percent('economy_businesses') }} || ' businesses, demand ' || {{ signed_percent('economy_demand') }},
                -- Against demand, not the economy: growing with your market isn't crowding.
                'verdict': case
                    when demand_change is null or businesses_change is null then 'no figure'
                    when crowding then 'worse'
                    when demand_change - businesses_change >= 0.02 then 'better'
                    else 'similar'
                end
            },
            {
                'position': 3,
                'topic': 'Are labour costs rising?',
                'answer': coalesce({{ signed_percent('labour_change') }} || ' per unit of output' || labour_across, 'No public figures'),
                'comparison': {{ signed_percent('economy_labour') }} || ' per unit of output',
                'verdict': {{ better_or_worse('economy_labour - labour_change', 0.02) }}
            },
            {
                'position': 4,
                'topic': 'Do new businesses last?',
                'answer': coalesce({{ percent('survival') }} || ' still open after five years', 'Too few to say'),
                'comparison': {{ percent('economy_survival') }},
                'verdict': {{ better_or_worse('survival - economy_survival', 0.05) }}
            },
            {
                'position': 5,
                'topic': 'Are more closing?',
                'answer': coalesce({{ signed_percent('closures_change') }} || ' closures on a year earlier', 'Too few to say'),
                'comparison': {{ signed_percent('economy_closures') }},
                'verdict': {{ better_or_worse('economy_closures - closures_change', 0.1) }}
            },
            {
                'position': 6,
                'topic': 'Are companies filing late?',
                'answer': coalesce({{ percent('late_share') }} || ' have an overdue annual filing', 'Too few to say'),
                'comparison': {{ percent('economy_late') }},
                'verdict': {{ better_or_worse('economy_late - late_share', 0.025) }}
            }
        ], recursive := true)
    from sentences

    union all

    select
        month, industry_id, level, industry, sector_id, sector,
        'checks' as part,
        unnest([
            {
                'position': 7,
                'topic': 'Opening or expanding',
                'answer': case
                    when short_lived then 'Can you cover costs long enough to get established?'
                    when crowding and demand_change is not null then 'Why would customers choose you over the others?'
                    when demand_change is null then 'Is there enough demand? Public data can''t tell you here.'
                    when demand_change < 0 then 'Is your part of the market holding up?'
                    when demand_change - businesses_change >= 0.02 then 'Does the growth reach the part of the market you want?'
                    else 'Is demand growing where you plan to open?'
                end,
                'comparison': concat_ws(' ', case when short_lived then survival_text end,
                    coalesce(demand_text, 'The number of businesses ' || {{ change_in_words('businesses_change') }} || ' in a year.')),
                'verdict': null
            },
            {
                'position': 8,
                'topic': 'Supplying or lending',
                'answer': case
                    when files_late and more_closing then 'Ask for recent accounts, and keep credit short.'
                    when files_late then 'Ask for recent accounts before giving credit.'
                    when more_closing then 'Review credit limits and payment terms.'
                    when late_share is null then 'Check each customer. There are too few companies here to judge.'
                    else 'Make your usual checks. Nothing stands out here.'
                end,
                'comparison': coalesce(nullif(concat_ws(' ', case when files_late then late_text end,
                    case when more_closing then closures_text end), ''), late_text, 'There are too few companies for a fair figure.'),
                'verdict': null
            },
            {
                'position': 9,
                'topic': 'Already running one',
                'answer': case
                    when lower_profit and dearer_labour then 'Are your margins shrinking too? Check prices against staff costs.'
                    when dearer_labour then 'Do your prices cover higher staff costs?'
                    when lower_profit then 'Is your profit falling with the industry''s?'
                    when demand_change < 0 then 'Are you holding your share of a smaller market?'
                    when demand_change >= 0.02 then 'Are you growing as fast as the market?'
                    else 'How do you compare with similar businesses?'
                end,
                'comparison': coalesce(nullif(concat_ws(' ', case when lower_profit then profit_text end,
                    case when dearer_labour then labour_text end), ''),
                    upper(left(demand_name, 1)) || substr(demand_name, 2) || demand_across || ' ' || {{ change_in_words('demand_change') }}
                        || ' in a year.',
                    'There are no public figures on sales, profit or labour cost here.'),
                'verdict': null
            }
        ], recursive := true)
    from sentences

)

select
    month,
    industry_id,
    level,
    industry,
    sector_id,
    sector,
    part,
    position,
    topic,
    answer,
    comparison,
    -- The economy can't be better or worse than itself.
    case when level <> 'economy' then verdict end as verdict
from rows
