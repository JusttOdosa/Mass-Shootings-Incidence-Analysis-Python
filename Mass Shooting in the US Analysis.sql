/* =====================================================================================
   END-TO-END ANALYTICS PROJECT: MASS SHOOTINGS IN THE USA
   Platform : Microsoft SQL Server (SSMS), SQL Server 2017 or later
   Table    : mass_shootings
   Author   : Praise Odosa Eghaghe
   -------------------------------------------------------------------------------------
   QUESTION
     Where, when and in what circumstances do US mass shootings happen, and where would
     prevention and response resources reduce the most harm?

   SUB-QUESTIONS
     Q1  Is the problem growing, and how fast?
     Q2  Where is it concentrated (states, cities, per resident)?
     Q3  When does it happen (season, day of week, specific dates)?
     Q4  How severe are incidents, and do a few events account for most victims?
     Q5  Which circumstances are the most lethal?

   PROJECT FLOW
                                   5. Q2 Geography (incl. per-capita)
     1. Data profiling             6. Q3 Timing
     2. Data cleaning              7. Q4 Severity and concentration
     3. Exploratory overview       8. Q5 Circumstances (text classification)
     4. Q1 Trend and growth        9. Answer summary
   ===================================================================================== */

/* =====================================================================================
   1. DATA PROFILING  (understand the data before changing it)
   ===================================================================================== */
-- 1. Confirm the table and the current type of [Date]
SELECT SCHEMA_NAME(t.schema_id) AS schema_name, t.name AS table_name,
       c.name AS column_name, TYPE_NAME(c.user_type_id) AS data_type
FROM sys.tables t
JOIN sys.columns c ON c.object_id = t.object_id
WHERE t.name = 'mass_shootings' AND c.name = 'Date';
GO

-- 2. Turn [Date] back into its original DD-MM-YYYY text
IF EXISTS (SELECT 1 FROM sys.columns
           WHERE object_id = OBJECT_ID('dbo.mass_shootings') AND name = 'Date'
             AND TYPE_NAME(user_type_id) IN ('date','datetime','datetime2','smalldatetime'))
BEGIN
    ALTER TABLE dbo.mass_shootings ADD date_text_tmp NVARCHAR(10) NULL;
    EXEC('UPDATE dbo.mass_shootings SET date_text_tmp = CONVERT(NVARCHAR(10), [Date], 105);');
    EXEC('ALTER TABLE dbo.mass_shootings DROP COLUMN [Date];');
    EXEC sp_rename 'dbo.mass_shootings.date_text_tmp', 'Date', 'COLUMN';
    PRINT 'Converted [Date] to text.';
END
ELSE
    PRINT 'Nothing converted: [Date] is already text, or the table is not dbo.mass_shootings.';
GO

-- 3. Check the result
SELECT City, [Date] FROM dbo.mass_shootings
WHERE (City = 'Highland Park' AND Dead = 7) OR (City = 'El Paso' AND Dead = 23);

-- 1.1 Size, nulls and value ranges
SELECT  COUNT(*)                                          AS row_count,
        SUM(CASE WHEN [Date] IS NULL OR [Date] = '' THEN 1 ELSE 0 END) AS blank_dates,
        SUM(CASE WHEN Description IS NULL THEN 1 ELSE 0 END)           AS null_descriptions,
        MIN(Dead) AS min_dead,  MAX(Dead) AS max_dead,
        MIN(Injured) AS min_injured, MAX(Injured) AS max_injured,
        MIN(Total) AS min_total, MAX(Total) AS max_total,
        MIN(RIGHT([Date],4)) AS first_year, MAX(RIGHT([Date],4)) AS last_year
FROM mass_shootings;

-- 1.2 Does Total always equal Dead + Injured?
SELECT [Date], City, State, Dead, Injured, Total, Dead + Injured AS recomputed_total,
       LEFT(Description, 120) AS description_start
FROM mass_shootings
WHERE Total <> Dead + Injured;          -- expect 5 rows

-- 1.3 State values that are not real states/territories
SELECT State, COUNT(*) AS rows_
FROM mass_shootings
GROUP BY State
ORDER BY rows_ ASC, State;

-- 1.4 Date format problem
SELECT  CAST(RIGHT([Date],4) AS INT)                          AS yr,
        COUNT(*)                                              AS rows_,
        SUM(CASE WHEN CAST(LEFT([Date],2) AS INT) > 12 THEN 1 ELSE 0 END) AS day_gt_12_unambiguous,
        SUM(CASE WHEN CAST(LEFT([Date],2) AS INT) <= 12
                  AND CAST(SUBSTRING([Date],4,2) AS INT) <= 12 THEN 1 ELSE 0 END) AS ambiguous
FROM mass_shootings
GROUP BY CAST(RIGHT([Date],4) AS INT)
ORDER BY yr;

-- Evidence: known events as stored
SELECT [Date] AS stored_value, City, State, Dead, Injured, LEFT(Description, 60) AS event
FROM mass_shootings
WHERE (City = 'El Paso'       AND Dead = 23)
   OR (City = 'Paradise'      AND Dead = 61)
   OR (City = 'Dayton'        AND Dead = 10)
   OR (City = 'Thousand Oaks' AND Dead = 13)
   OR (City = 'Highland Park' AND Dead = 7)
   OR (City = 'Sacramento'    AND Dead = 6);

-- 1.5 Coverage: how many incidents per year? (reveals a change in recording method)
SELECT CAST(RIGHT([Date],4) AS INT) AS yr, COUNT(*) AS incidents
FROM mass_shootings
GROUP BY CAST(RIGHT([Date],4) AS INT)
ORDER BY yr;
-- Before 2018 the list holds 0-21 incidents a year (only notable, high-fatality events);
-- from 2018 it holds 300-700 a year (every incident with 4+ people shot).
-- The years are therefore NOT comparable across 2017/2018.

-- 1.6 Possible duplicates (same date, place and counts)
SELECT [Date], City, State, Dead, Injured, COUNT(*) AS copies
FROM mass_shootings
GROUP BY [Date], City, State, Dead, Injured
HAVING COUNT(*) > 1;
-- 11 pairs; reading their descriptions shows they are separate incidents
-- (different neighbourhoods/times), so all are kept.

/* =====================================================================================
   2. DATA CLEANING
   ===================================================================================== */

-- 2.1 Dates: swap day/month for 2021-and-earlier rows where both parts are <= 12
UPDATE mass_shootings
SET incident_date = DATEFROMPARTS(
        CAST(RIGHT([Date],4) AS INT),
        CASE WHEN CAST(RIGHT([Date],4) AS INT) <= 2021
              AND CAST(LEFT([Date],2) AS INT) <= 12
              AND CAST(SUBSTRING([Date],4,2) AS INT) <= 12
             THEN CAST(LEFT([Date],2) AS INT)            -- month was stored first
             ELSE CAST(SUBSTRING([Date],4,2) AS INT) END,
        CASE WHEN CAST(RIGHT([Date],4) AS INT) <= 2021
              AND CAST(LEFT([Date],2) AS INT) <= 12
              AND CAST(SUBSTRING([Date],4,2) AS INT) <= 12
             THEN CAST(SUBSTRING([Date],4,2) AS INT)
             ELSE CAST(LEFT([Date],2) AS INT) END),
    date_corrected = CASE WHEN CAST(RIGHT([Date],4) AS INT) <= 2021
                           AND CAST(LEFT([Date],2) AS INT) <= 12
                           AND CAST(SUBSTRING([Date],4,2) AS INT) <= 12
                           AND LEFT([Date],2) <> SUBSTRING([Date],4,2)
                          THEN 1 ELSE 0 END;

-- 2.2 States: restore stripped "and", fix shifted columns, unify DC
UPDATE mass_shootings
SET state_clean = CASE LTRIM(RTRIM(State))
        WHEN 'Maryl'                          THEN 'Maryland'
        WHEN 'Rhode Isl'                      THEN 'Rhode Island'
        WHEN 'United States Virgin Isls'      THEN 'U.S. Virgin Islands'
        WHEN 'Northern Mariana Isls'          THEN 'Northern Mariana Islands'
        WHEN 'Washington D.C.'                THEN 'District of Columbia'
        WHEN 'Santa Ana'                      THEN 'California'    -- Riverside / Santa Ana robberies
        WHEN 'Peoria'                         THEN 'Arizona'       -- Glendale / Peoria
        WHEN 'Samson'                         THEN 'Alabama'       -- Geneva County shootings
        WHEN 'Colorado Springs'               THEN 'Colorado'      -- Arvada / Colorado Springs
        WHEN 'Lancaster County'               THEN 'Pennsylvania'  -- West Nickel Mines
        WHEN 'Robinson Township'              THEN 'Pennsylvania'  -- Baumhammers spree
        WHEN 'Pennsylvania  Jenkins Township' THEN 'Pennsylvania'  -- Wilkes-Barre
        ELSE LTRIM(RTRIM(State)) END;

-- 2.3 Cities: collapse double spaces ("Chicago  and Evanston") and stray symbols
UPDATE mass_shootings
SET city_clean = REPLACE(REPLACE(LTRIM(RTRIM(City)), '  ', ' '), '*', '');

-- 2.4 Totals: Dead + Injured is the reliable figure (5 rows disagreed)
UPDATE mass_shootings
SET total_victims   = Dead + Injured,
    total_corrected = CASE WHEN Total <> Dead + Injured THEN 1 ELSE 0 END;

-- 2.5 Era flag: only 2018+ is a complete, comparable record
UPDATE mass_shootings
SET era = CASE WHEN incident_date >= '2018-01-01' THEN 'Comprehensive (2018+)'
               ELSE 'Historical (pre-2018)' END;

-- 2.6 Incident circumstance from the free-text description (first match wins;
--     the most specific/serious context is tested first)
UPDATE mass_shootings
SET incident_type = CASE
    WHEN LOWER(Description) LIKE '%domestic%'      OR LOWER(Description) LIKE '%wife%'
      OR LOWER(Description) LIKE '%husband%'       OR LOWER(Description) LIKE '%girlfriend%'
      OR LOWER(Description) LIKE '%boyfriend%'     OR LOWER(Description) LIKE '%estranged%'
      OR LOWER(Description) LIKE '%family member%' OR LOWER(Description) LIKE '%his family%'
      OR LOWER(Description) LIKE '%her family%'    OR LOWER(Description) LIKE '%relatives%'
      OR LOWER(Description) LIKE '%his mother%'    OR LOWER(Description) LIKE '%her mother%'
      OR LOWER(Description) LIKE '%his father%'    OR LOWER(Description) LIKE '%her father%'
      OR LOWER(Description) LIKE '%his children%'  OR LOWER(Description) LIKE '%her children%'
      OR LOWER(Description) LIKE '%murder-suicide%'
         THEN 'Domestic / family'
    WHEN LOWER(Description) LIKE '%school%'   OR LOWER(Description) LIKE '%college%'
      OR LOWER(Description) LIKE '%university%' OR LOWER(Description) LIKE '%campus%'
         THEN 'School / campus'
    WHEN LOWER(Description) LIKE '%workplace%' OR LOWER(Description) LIKE '%coworker%'
      OR LOWER(Description) LIKE '%co-worker%' OR LOWER(Description) LIKE '%employee%'
      OR LOWER(Description) LIKE '%warehouse%' OR LOWER(Description) LIKE '%factory%'
         THEN 'Workplace'
    WHEN LOWER(Description) LIKE '%drive-by%'  OR LOWER(Description) LIKE '%drive by%'
      OR LOWER(Description) LIKE '%pulled up%' OR LOWER(Description) LIKE '%from a car%'
      OR LOWER(Description) LIKE '%from a vehicle%'
         THEN 'Drive-by'
    WHEN LOWER(Description) LIKE '%argument%'  OR LOWER(Description) LIKE '%fight%'
      OR LOWER(Description) LIKE '%dispute%'   OR LOWER(Description) LIKE '%altercation%'
      OR LOWER(Description) LIKE '%brawl%'     OR LOWER(Description) LIKE '%confrontation%'
         THEN 'Argument / fight'
    WHEN LOWER(Description) LIKE '%party%'     OR LOWER(Description) LIKE '%gathering%'
      OR LOWER(Description) LIKE '%celebrat%'  OR LOWER(Description) LIKE '%cookout%'
      OR LOWER(Description) LIKE '%barbecue%'  OR LOWER(Description) LIKE '%festival%'
      OR LOWER(Description) LIKE '%parade%'    OR LOWER(Description) LIKE '%vigil%'
      OR LOWER(Description) LIKE '%graduation%' OR LOWER(Description) LIKE '%club%'
      OR LOWER(Description) LIKE '%concert%'   OR LOWER(Description) LIKE '% bar %'
      OR LOWER(Description) LIKE '%lounge%'
         THEN 'Party / gathering'
    ELSE 'Other / unspecified' END;

-- 2.7 Post-cleaning quality report
SELECT  COUNT(*)                                       AS rows_,
        SUM(CAST(date_corrected  AS INT))              AS dates_corrected,
        SUM(CASE WHEN state_clean <> State THEN 1 ELSE 0 END) AS states_corrected,
        SUM(CAST(total_corrected AS INT))              AS totals_corrected,
        COUNT(DISTINCT state_clean)                    AS distinct_states_territories,
        SUM(CASE WHEN incident_date IS NULL THEN 1 ELSE 0 END) AS unparsed_dates,
        MIN(incident_date) AS first_date, MAX(incident_date) AS last_date
FROM mass_shootings;

-- Evidence check: the same known events after cleaning
SELECT city_clean, state_clean, incident_date, DATENAME(weekday, incident_date) AS weekday_
FROM mass_shootings
WHERE (City = 'El Paso' AND Dead = 23) OR (City = 'Paradise' AND Dead = 61)
   OR (City = 'Dayton'  AND Dead = 10) OR (City = 'Highland Park' AND Dead = 7);

/* Calendar of every day in the comparable window, used for per-day rates */
DROP TABLE IF EXISTS #calendar;
WITH d AS (
    SELECT CAST('2018-01-01' AS DATE) AS cal_date
    UNION ALL
    SELECT DATEADD(day, 1, cal_date) FROM d WHERE cal_date < '2022-07-31'
)
SELECT cal_date,
       (DATEDIFF(day, '19000101', cal_date) % 7) AS dow_mon0,   -- 0=Mon ... 6=Sun, independent of DATEFIRST
       MONTH(cal_date) AS month_no
INTO #calendar
FROM d
OPTION (MAXRECURSION 0);
GO

/* =====================================================================================
   3. EXPLORATORY OVERVIEW
   ===================================================================================== */

-- 3.1 The two eras side by side
SELECT  era,
        COUNT(*)                         AS incidents,
        SUM(Dead)                        AS killed,
        SUM(Injured)                     AS injured,
        SUM(total_victims)               AS victims,
        CAST(AVG(1.0*total_victims) AS DECIMAL(6,2)) AS avg_victims_per_incident,
        CAST(100.0*SUM(Dead)/SUM(total_victims) AS DECIMAL(5,1)) AS pct_victims_killed
FROM mass_shootings
GROUP BY era;

-- 3.2 Descriptive statistics, comparable era (victims per incident)
WITH s AS (
    SELECT total_victims AS x,
           AVG(1.0*total_victims) OVER () AS mean_,
           STDEVP(total_victims)  OVER () AS sd_
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
)
SELECT TOP 1
       COUNT(*)  OVER ()                                         AS n,
       CAST(mean_ AS DECIMAL(6,2))                               AS mean_victims,
       PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY x) OVER ()   AS median_victims,
       PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY x) OVER ()   AS p75,
       PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY x) OVER ()   AS p90,
       PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY x) OVER ()   AS p99,
       MAX(x)    OVER ()                                         AS max_victims,
       CAST(sd_ AS DECIMAL(6,2))                                 AS std_dev,
       CAST(SUM(POWER(x - mean_, 3)) OVER () / COUNT(*) OVER () / POWER(sd_, 3)
            AS DECIMAL(6,2))                                     AS skewness
FROM s;

-- 3.3 Same statistics for killed and injured
SELECT  'Killed' AS measure, AVG(1.0*Dead) AS mean_, STDEV(Dead) AS std_dev, MAX(Dead) AS max_,
        100.0*SUM(CASE WHEN Dead > 0 THEN 1 ELSE 0 END)/COUNT(*) AS pct_incidents_nonzero
FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
UNION ALL
SELECT  'Injured', AVG(1.0*Injured), STDEV(Injured), MAX(Injured),
        100.0*SUM(CASE WHEN Injured > 0 THEN 1 ELSE 0 END)/COUNT(*)
FROM mass_shootings WHERE era = 'Comprehensive (2018+)';

-- 3.4 Pearson correlation between deaths and injuries per incident
WITH s AS (SELECT 1.0*Dead AS x, 1.0*Injured AS y FROM mass_shootings
           WHERE era = 'Comprehensive (2018+)')
SELECT CAST((COUNT(*)*SUM(x*y) - SUM(x)*SUM(y)) /
            SQRT((COUNT(*)*SUM(x*x) - SQUARE(SUM(x))) * (COUNT(*)*SUM(y*y) - SQUARE(SUM(y))))
       AS DECIMAL(6,3)) AS pearson_r_dead_vs_injured
FROM s;
-- Slightly negative: incidents tend to be either deadly OR wounding-heavy, rarely both.

-- 3.5 Ten largest incidents in the full history
SELECT TOP 10 incident_date, city_clean, state_clean, Dead, Injured, total_victims, era
FROM mass_shootings
ORDER BY total_victims DESC;

/* =====================================================================================
   4. Q1  TREND AND GROWTH  (comparable era only)
   ===================================================================================== */

-- 4.1 Annual totals with year-on-year change (2022 is January-July only)
WITH y AS (
    SELECT YEAR(incident_date) AS yr, COUNT(*) AS incidents, SUM(Dead) AS killed,
           SUM(Injured) AS injured, SUM(total_victims) AS victims
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
    GROUP BY YEAR(incident_date)
)
SELECT yr, incidents, killed, injured, victims,
       CAST(100.0*(incidents - LAG(incidents) OVER (ORDER BY yr))
            / LAG(incidents) OVER (ORDER BY yr) AS DECIMAL(6,1)) AS incidents_yoy_pct,
       CASE WHEN yr = 2022 THEN 'Partial year (Jan-Jul)' ELSE 'Full year' END AS coverage
FROM y ORDER BY yr;

-- 4.2 Like-for-like: January-July of every year
SELECT YEAR(incident_date) AS yr, COUNT(*) AS incidents_jan_jul, SUM(Dead) AS killed_jan_jul,
       SUM(total_victims) AS victims_jan_jul
FROM mass_shootings
WHERE era = 'Comprehensive (2018+)' AND MONTH(incident_date) <= 7
GROUP BY YEAR(incident_date)
ORDER BY yr;

-- 4.3 Compound annual growth rate of incidents, 2018 -> 2021 (full years)
SELECT CAST(100*(POWER(1.0*MAX(CASE WHEN yr=2021 THEN n END)
                        / MAX(CASE WHEN yr=2018 THEN n END), 1.0/3) - 1) AS DECIMAL(5,1))
       AS cagr_incidents_pct_2018_2021
FROM (SELECT YEAR(incident_date) AS yr, COUNT(*) AS n FROM mass_shootings
      WHERE era = 'Comprehensive (2018+)' GROUP BY YEAR(incident_date)) t;

-- 4.4 Monthly series with 12-month rolling average
WITH m AS (
    SELECT DATEFROMPARTS(YEAR(incident_date), MONTH(incident_date), 1) AS month_start,
           COUNT(*) AS incidents, SUM(total_victims) AS victims
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
    GROUP BY DATEFROMPARTS(YEAR(incident_date), MONTH(incident_date), 1)
)
SELECT month_start, incidents, victims,
       CAST(AVG(1.0*incidents) OVER (ORDER BY month_start ROWS BETWEEN 11 PRECEDING AND CURRENT ROW)
            AS DECIMAL(6,1)) AS rolling_12m_avg
FROM m ORDER BY month_start;

-- 4.5 Linear trend (least squares) of monthly incidents: slope and correlation
WITH m AS (
    SELECT DATEFROMPARTS(YEAR(incident_date), MONTH(incident_date), 1) AS month_start,
           1.0*COUNT(*) AS y
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
    GROUP BY DATEFROMPARTS(YEAR(incident_date), MONTH(incident_date), 1)
), t AS (
    SELECT y, 1.0*(ROW_NUMBER() OVER (ORDER BY month_start) - 1) AS x FROM m
)
SELECT COUNT(*) AS months,
       CAST((COUNT(*)*SUM(x*y) - SUM(x)*SUM(y)) / (COUNT(*)*SUM(x*x) - SQUARE(SUM(x)))
            AS DECIMAL(6,3)) AS slope_extra_incidents_per_month,
       CAST((COUNT(*)*SUM(x*y) - SUM(x)*SUM(y)) /
            SQRT((COUNT(*)*SUM(x*x) - SQUARE(SUM(x))) * (COUNT(*)*SUM(y*y) - SQUARE(SUM(y))))
            AS DECIMAL(6,3)) AS pearson_r_time_vs_incidents
FROM t;

/* =====================================================================================
   5. Q2  GEOGRAPHY
   ===================================================================================== */

-- 5.0 Reference: April 2020 Census resident population (US Census Bureau)
DROP TABLE IF EXISTS #state_population;
CREATE TABLE #state_population (state_name NVARCHAR(60) PRIMARY KEY, population_2020 INT);
INSERT INTO #state_population VALUES
('Alabama',5024279),('Alaska',733391),('Arizona',7151502),('Arkansas',3011524),
('California',39538223),('Colorado',5773714),('Connecticut',3605944),('Delaware',989948),
('District of Columbia',689545),('Florida',21538187),('Georgia',10711908),('Hawaii',1455271),
('Idaho',1839106),('Illinois',12812508),('Indiana',6785528),('Iowa',3190369),
('Kansas',2937880),('Kentucky',4505836),('Louisiana',4657757),('Maine',1362359),
('Maryland',6177224),('Massachusetts',7029917),('Michigan',10077331),('Minnesota',5706494),
('Mississippi',2961279),('Missouri',6154913),('Montana',1084225),('Nebraska',1961504),
('Nevada',3104614),('New Hampshire',1377529),('New Jersey',9288994),('New Mexico',2117522),
('New York',20201249),('North Carolina',10439388),('North Dakota',779094),('Ohio',11799448),
('Oklahoma',3959353),('Oregon',4237256),('Pennsylvania',13002700),('Rhode Island',1097379),
('South Carolina',5118425),('South Dakota',886667),('Tennessee',6910840),('Texas',29145505),
('Utah',3271616),('Vermont',643077),('Virginia',8631393),('Washington',7705281),
('West Virginia',1793716),('Wisconsin',5893718),('Wyoming',576851),
('Puerto Rico',3285874),('U.S. Virgin Islands',87146),('Northern Mariana Islands',47329);

-- Check: every cleaned state matches the reference (expect 0 rows)
SELECT DISTINCT m.state_clean
FROM mass_shootings m LEFT JOIN #state_population p ON p.state_name = m.state_clean
WHERE p.state_name IS NULL;

-- 5.1 States by raw volume with cumulative share (Pareto)
WITH s AS (
    SELECT state_clean, COUNT(*) AS incidents, SUM(Dead) AS killed, SUM(total_victims) AS victims
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
    GROUP BY state_clean
)
SELECT RANK() OVER (ORDER BY incidents DESC) AS rank_,
       state_clean, incidents, killed, victims,
       CAST(100.0*incidents / SUM(incidents) OVER () AS DECIMAL(5,1)) AS pct_of_incidents,
       CAST(100.0*SUM(incidents) OVER (ORDER BY incidents DESC, state_clean ROWS UNBOUNDED PRECEDING)
            / SUM(incidents) OVER () AS DECIMAL(5,1)) AS cumulative_pct
FROM s ORDER BY incidents DESC;

-- 5.2 States per resident (states with 10+ incidents, so rates are not driven by 1-2 events)
SELECT s.state_clean, s.incidents, s.victims, p.population_2020,
       CAST(1e6 * s.incidents / p.population_2020 AS DECIMAL(6,2)) AS incidents_per_million,
       CAST(1e5 * s.victims   / p.population_2020 AS DECIMAL(6,2)) AS victims_per_100k,
       CAST(1e6 * s.incidents / p.population_2020
            / (1e6 * (SELECT COUNT(*) FROM mass_shootings m2 JOIN #state_population p2
                        ON p2.state_name = m2.state_clean
                      WHERE m2.era = 'Comprehensive (2018+)'
                        AND p2.state_name NOT IN ('Puerto Rico','U.S. Virgin Islands','Northern Mariana Islands'))
               / (SELECT SUM(1.0*population_2020) FROM #state_population
                  WHERE state_name NOT IN ('Puerto Rico','U.S. Virgin Islands','Northern Mariana Islands')))
            AS DECIMAL(5,2)) AS rate_vs_national_avg
FROM (SELECT state_clean, COUNT(*) AS incidents, SUM(total_victims) AS victims
      FROM mass_shootings WHERE era = 'Comprehensive (2018+)' GROUP BY state_clean) s
JOIN #state_population p ON p.state_name = s.state_clean
WHERE s.incidents >= 10
ORDER BY incidents_per_million DESC;

-- 5.3 National rate (50 states + DC) for reference
SELECT CAST(1e6 * COUNT(*) / (SELECT SUM(1.0*population_2020) FROM #state_population
                              WHERE state_name NOT IN ('Puerto Rico','U.S. Virgin Islands','Northern Mariana Islands'))
            AS DECIMAL(6,2)) AS national_incidents_per_million_2018_jul2022
FROM mass_shootings
WHERE era = 'Comprehensive (2018+)'
  AND state_clean NOT IN ('Puerto Rico','U.S. Virgin Islands','Northern Mariana Islands');

-- 5.4 States with no recorded incident in the comparable era
SELECT p.state_name
FROM #state_population p
WHERE NOT EXISTS (SELECT 1 FROM mass_shootings m
                  WHERE m.state_clean = p.state_name AND m.era = 'Comprehensive (2018+)');

-- 5.5 City concentration
WITH c AS (
    SELECT city_clean, state_clean, COUNT(*) AS incidents, SUM(Dead) AS killed,
           SUM(total_victims) AS victims
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
    GROUP BY city_clean, state_clean
)
SELECT TOP 15 city_clean, state_clean, incidents, killed, victims,
       CAST(100.0*incidents / SUM(incidents) OVER () AS DECIMAL(5,1)) AS pct_of_us_incidents,
       CAST(100.0*SUM(incidents) OVER (ORDER BY incidents DESC, city_clean ROWS UNBOUNDED PRECEDING)
            / SUM(incidents) OVER () AS DECIMAL(5,1)) AS cumulative_pct,
       COUNT(*) OVER () AS cities_with_any_incident
FROM c ORDER BY incidents DESC;

-- 5.6 Chicago inside Illinois
SELECT CAST(100.0*SUM(CASE WHEN city_clean = 'Chicago' THEN 1 ELSE 0 END)/COUNT(*) AS DECIMAL(5,1))
       AS chicago_pct_of_illinois_incidents
FROM mass_shootings WHERE era = 'Comprehensive (2018+)' AND state_clean = 'Illinois';

/* =====================================================================================
   6. Q3  TIMING
   ===================================================================================== */

-- 6.1 Seasonality index by month (full years 2018-2021, adjusted for days in month)
--     index 1.00 = average daily rate; 1.50 = 50% above average
WITH inc AS (
    SELECT MONTH(incident_date) AS month_no, COUNT(*) AS incidents
    FROM mass_shootings
    WHERE incident_date BETWEEN '2018-01-01' AND '2021-12-31'
    GROUP BY MONTH(incident_date)
), days_ AS (
    SELECT month_no, COUNT(*) AS days_in_period
    FROM #calendar WHERE cal_date <= '2021-12-31'
    GROUP BY month_no
)
SELECT i.month_no, DATENAME(month, DATEFROMPARTS(2020, i.month_no, 1)) AS month_name,
       i.incidents,
       CAST(1.0*i.incidents / d.days_in_period AS DECIMAL(5,3)) AS incidents_per_day,
       CAST((1.0*i.incidents / d.days_in_period)
            / (SUM(1.0*i.incidents) OVER () / SUM(1.0*d.days_in_period) OVER ()) AS DECIMAL(4,2))
            AS seasonality_index
FROM inc i JOIN days_ d ON d.month_no = i.month_no
ORDER BY i.month_no;

-- 6.2 Chi-square test: are incidents spread evenly across months? (2018-2021)
--     df = 11; critical value at p = 0.001 is 31.26
WITH inc AS (
    SELECT MONTH(incident_date) AS month_no, 1.0*COUNT(*) AS observed
    FROM mass_shootings WHERE incident_date BETWEEN '2018-01-01' AND '2021-12-31'
    GROUP BY MONTH(incident_date)
), days_ AS (
    SELECT month_no, 1.0*COUNT(*) AS d FROM #calendar WHERE cal_date <= '2021-12-31' GROUP BY month_no
), e AS (
    SELECT i.month_no, i.observed, SUM(i.observed) OVER () * dd.d / SUM(dd.d) OVER () AS expected
    FROM inc i JOIN days_ dd ON dd.month_no = i.month_no
)
SELECT CAST(SUM(SQUARE(observed - expected) / expected) AS DECIMAL(8,1)) AS chi_square_month,
       11 AS df, 31.26 AS critical_p001,
       CASE WHEN SUM(SQUARE(observed - expected) / expected) > 31.26
            THEN 'Not uniform: strong seasonality' ELSE 'No evidence of seasonality' END AS verdict
FROM e;

-- 6.3 Summer share (June-August), full years
SELECT CAST(100.0*SUM(CASE WHEN MONTH(incident_date) IN (6,7,8) THEN 1 ELSE 0 END)/COUNT(*)
            AS DECIMAL(5,1)) AS pct_incidents_jun_aug,
       25.2 AS pct_of_calendar_days_jun_aug
FROM mass_shootings WHERE incident_date BETWEEN '2018-01-01' AND '2021-12-31';

-- 6.4 Day of week: incidents per calendar day and lethality
WITH inc AS (
    SELECT DATEDIFF(day, '19000101', incident_date) % 7 AS dow_mon0,
           COUNT(*) AS incidents, SUM(Dead) AS killed, SUM(total_victims) AS victims
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
    GROUP BY DATEDIFF(day, '19000101', incident_date) % 7
), days_ AS (
    SELECT dow_mon0, COUNT(*) AS n_days FROM #calendar GROUP BY dow_mon0
)
SELECT i.dow_mon0, DATENAME(weekday, DATEADD(day, i.dow_mon0, '19000101')) AS weekday_,
       i.incidents,
       CAST(100.0*i.incidents / SUM(i.incidents) OVER () AS DECIMAL(5,1)) AS pct_of_incidents,
       CAST(1.0*i.incidents / d.n_days AS DECIMAL(5,3)) AS incidents_per_day,
       CAST(100.0*i.killed / i.victims AS DECIMAL(5,1)) AS pct_victims_killed
FROM inc i JOIN days_ d ON d.dow_mon0 = i.dow_mon0
ORDER BY i.dow_mon0;

-- 6.5 Weekend vs weekday
WITH x AS (
    SELECT CASE WHEN DATEDIFF(day, '19000101', incident_date) % 7 IN (5,6) THEN 'Weekend' ELSE 'Weekday' END AS part,
           Dead, total_victims
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
), d AS (
    SELECT CASE WHEN dow_mon0 IN (5,6) THEN 'Weekend' ELSE 'Weekday' END AS part, COUNT(*) AS n_days
    FROM #calendar GROUP BY CASE WHEN dow_mon0 IN (5,6) THEN 'Weekend' ELSE 'Weekday' END
)
SELECT x.part, COUNT(*) AS incidents,
       CAST(100.0*COUNT(*) / SUM(COUNT(*)) OVER () AS DECIMAL(5,1)) AS pct_of_incidents,
       CAST(1.0*COUNT(*) / MAX(d.n_days) AS DECIMAL(5,3)) AS incidents_per_day,
       CAST(100.0*SUM(x.Dead) / SUM(x.total_victims) AS DECIMAL(5,1)) AS pct_victims_killed
FROM x JOIN d ON d.part = x.part
GROUP BY x.part;

-- 6.6 Chi-square test across days of week (df = 6; critical value at p = 0.001 is 22.46)
WITH o AS (
    SELECT DATEDIFF(day, '19000101', incident_date) % 7 AS dow_mon0, 1.0*COUNT(*) AS observed
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
    GROUP BY DATEDIFF(day, '19000101', incident_date) % 7
), d AS (SELECT dow_mon0, 1.0*COUNT(*) AS n_days FROM #calendar GROUP BY dow_mon0),
e AS (
    SELECT o.observed, SUM(o.observed) OVER () * d.n_days / SUM(d.n_days) OVER () AS expected
    FROM o JOIN d ON d.dow_mon0 = o.dow_mon0
)
SELECT CAST(SUM(SQUARE(observed - expected) / expected) AS DECIMAL(8,1)) AS chi_square_weekday,
       6 AS df, 22.46 AS critical_p001
FROM e;

-- 6.7 The highest-risk calendar dates (all comparable years combined)
SELECT TOP 10 FORMAT(incident_date, 'MMM dd') AS calendar_day,
       COUNT(*) AS incidents, SUM(Dead) AS killed, SUM(total_victims) AS victims
FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
GROUP BY FORMAT(incident_date, 'MMM dd'), MONTH(incident_date), DAY(incident_date)
ORDER BY incidents DESC;

-- 6.8 Independence Day window (4-5 July) vs an average day
SELECT SUM(CASE WHEN MONTH(incident_date) = 7 AND DAY(incident_date) IN (4,5) THEN 1 ELSE 0 END) AS jul4_5_incidents,
       CAST(SUM(CASE WHEN MONTH(incident_date) = 7 AND DAY(incident_date) IN (4,5) THEN 1.0 ELSE 0 END) / 10
            AS DECIMAL(5,1)) AS per_day_jul4_5,               -- 2 days x 5 years
       CAST(1.0*COUNT(*) / (SELECT COUNT(*) FROM #calendar) AS DECIMAL(5,2)) AS per_day_average,
       CAST((SUM(CASE WHEN MONTH(incident_date) = 7 AND DAY(incident_date) IN (4,5) THEN 1.0 ELSE 0 END) / 10)
            / (1.0*COUNT(*) / (SELECT COUNT(*) FROM #calendar)) AS DECIMAL(4,1)) AS times_average
FROM mass_shootings WHERE era = 'Comprehensive (2018+)';

/* =====================================================================================
   7. Q4  SEVERITY AND CONCENTRATION
   ===================================================================================== */

-- 7.1 Size bands: most incidents are small; how many victims sit in each band?
SELECT band, COUNT(*) AS incidents,
       CAST(100.0*COUNT(*) / SUM(COUNT(*)) OVER () AS DECIMAL(5,1)) AS pct_incidents,
       SUM(Dead) AS killed, SUM(total_victims) AS victims,
       CAST(100.0*SUM(total_victims) / SUM(SUM(total_victims)) OVER () AS DECIMAL(5,1)) AS pct_victims,
       CAST(100.0*SUM(Dead) / SUM(total_victims) AS DECIMAL(5,1)) AS pct_victims_killed
FROM (
    SELECT Dead, total_victims,
           CASE WHEN total_victims <= 4  THEN '1) 4 or fewer'
                WHEN total_victims = 5   THEN '2) 5'
                WHEN total_victims <= 9  THEN '3) 6-9'
                WHEN total_victims <= 19 THEN '4) 10-19'
                ELSE                          '5) 20+' END AS band
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
) b
GROUP BY band ORDER BY band;

-- 7.2 Concentration: share of all victims caused by the largest 1%, 5%, 10% of incidents
WITH r AS (
    SELECT total_victims,
           ROW_NUMBER() OVER (ORDER BY total_victims DESC) AS rn,
           COUNT(*) OVER () AS n,
           SUM(total_victims) OVER () AS all_victims
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
)
SELECT CAST(100.0*SUM(CASE WHEN rn <= 0.01*n THEN total_victims END)/MAX(all_victims) AS DECIMAL(5,1)) AS pct_victims_top1pct,
       CAST(100.0*SUM(CASE WHEN rn <= 0.05*n THEN total_victims END)/MAX(all_victims) AS DECIMAL(5,1)) AS pct_victims_top5pct,
       CAST(100.0*SUM(CASE WHEN rn <= 0.10*n THEN total_victims END)/MAX(all_victims) AS DECIMAL(5,1)) AS pct_victims_top10pct
FROM r;

-- 7.3 Statistical outliers (z-score > 3) in the comparable era
WITH z AS (
    SELECT incident_date, city_clean, state_clean, Dead, Injured, total_victims,
           (total_victims - AVG(1.0*total_victims) OVER ()) / STDEV(total_victims) OVER () AS z_score
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
)
SELECT COUNT(*) AS outlier_incidents, SUM(Dead) AS outlier_killed,
       MIN(total_victims) AS smallest_outlier_size
FROM z WHERE z_score > 3;

WITH z AS (
    SELECT incident_date, city_clean, state_clean, Dead, Injured, total_victims,
           (total_victims - AVG(1.0*total_victims) OVER ()) / STDEV(total_victims) OVER () AS z_score
    FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
)
SELECT TOP 15 incident_date, city_clean, state_clean, Dead, Injured, total_victims,
       CAST(z_score AS DECIMAL(6,1)) AS z_score
FROM z WHERE z_score > 3 ORDER BY total_victims DESC;

-- 7.4 Lethality trend: share of victims killed, by year
SELECT YEAR(incident_date) AS yr,
       CAST(100.0*SUM(Dead)/SUM(total_victims) AS DECIMAL(5,1)) AS pct_victims_killed,
       CAST(100.0*SUM(CASE WHEN Dead > 0 THEN 1 ELSE 0 END)/COUNT(*) AS DECIMAL(5,1)) AS pct_incidents_with_death
FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
GROUP BY YEAR(incident_date) ORDER BY yr;

/* =====================================================================================
   8. Q5  CIRCUMSTANCES  (keyword classification of Description, section 2.6)
   ===================================================================================== */

-- 8.1 Volume and lethality by circumstance
SELECT incident_type, COUNT(*) AS incidents,
       CAST(100.0*COUNT(*) / SUM(COUNT(*)) OVER () AS DECIMAL(5,1)) AS pct_incidents,
       SUM(Dead) AS killed, SUM(total_victims) AS victims,
       CAST(AVG(1.0*total_victims) AS DECIMAL(5,2)) AS avg_victims,
       CAST(100.0*SUM(Dead) / SUM(total_victims) AS DECIMAL(5,1)) AS pct_victims_killed,
       CAST(100.0*SUM(Dead) / SUM(SUM(Dead)) OVER () AS DECIMAL(5,1)) AS pct_of_all_deaths
FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
GROUP BY incident_type
ORDER BY incidents DESC;

-- 8.2 Circumstance by weekend/weekday (where do weekend incidents come from?)
SELECT incident_type,
       SUM(CASE WHEN DATEDIFF(day,'19000101',incident_date) % 7 IN (5,6) THEN 1 ELSE 0 END) AS weekend,
       SUM(CASE WHEN DATEDIFF(day,'19000101',incident_date) % 7 IN (5,6) THEN 0 ELSE 1 END) AS weekday,
       CAST(100.0*SUM(CASE WHEN DATEDIFF(day,'19000101',incident_date) % 7 IN (5,6) THEN 1 ELSE 0 END)
            / COUNT(*) AS DECIMAL(5,1)) AS pct_weekend
FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
GROUP BY incident_type ORDER BY pct_weekend DESC;

-- 8.3 Circumstance by season (summer vs rest of year)
SELECT incident_type,
       CAST(100.0*SUM(CASE WHEN MONTH(incident_date) IN (6,7,8) THEN 1 ELSE 0 END)/COUNT(*)
            AS DECIMAL(5,1)) AS pct_in_jun_aug
FROM mass_shootings WHERE era = 'Comprehensive (2018+)'
GROUP BY incident_type ORDER BY pct_in_jun_aug DESC;

-- 8.4 Sample rows per category, to audit the keyword rules by eye
SELECT incident_type, incident_date, city_clean, Dead, Injured, LEFT(Description, 140) AS description_start
FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY incident_type ORDER BY incident_id) AS rn
      FROM mass_shootings WHERE era = 'Comprehensive (2018+)') t
WHERE rn <= 3
ORDER BY incident_type, rn;

/* =====================================================================================
   9. ANSWER SUMMARY  (one grid with the headline numbers for the executive report)
   ===================================================================================== */
WITH base AS (SELECT * FROM mass_shootings WHERE era = 'Comprehensive (2018+)')
SELECT 'Incidents, Jan 2018 - Jul 2022'                AS metric, CAST(COUNT(*) AS VARCHAR(20)) AS value FROM base
UNION ALL SELECT 'People killed',                        CAST(SUM(Dead) AS VARCHAR(20)) FROM base
UNION ALL SELECT 'People injured',                       CAST(SUM(Injured) AS VARCHAR(20)) FROM base
UNION ALL SELECT 'Incidents 2018 -> 2021',
       CAST(SUM(CASE WHEN YEAR(incident_date)=2018 THEN 1 ELSE 0 END) AS VARCHAR(10)) + ' -> ' +
       CAST(SUM(CASE WHEN YEAR(incident_date)=2021 THEN 1 ELSE 0 END) AS VARCHAR(10)) FROM base
UNION ALL SELECT 'Jan-Jul 2022 vs Jan-Jul 2021 (%)',
       CAST(CAST(100.0*(SUM(CASE WHEN YEAR(incident_date)=2022 THEN 1 ELSE 0 END)
                       - SUM(CASE WHEN YEAR(incident_date)=2021 AND MONTH(incident_date)<=7 THEN 1 ELSE 0 END))
            / SUM(CASE WHEN YEAR(incident_date)=2021 AND MONTH(incident_date)<=7 THEN 1 ELSE 0 END) AS DECIMAL(5,1)) AS VARCHAR(20)) FROM base
UNION ALL SELECT 'Share of incidents in top 5 states (%)',
       CAST(CAST(100.0*SUM(n)/(SELECT COUNT(*) FROM base) AS DECIMAL(5,1)) AS VARCHAR(20))
       FROM (SELECT TOP 5 COUNT(*) AS n FROM base GROUP BY state_clean ORDER BY COUNT(*) DESC) t
UNION ALL SELECT 'Share of incidents on Sat/Sun (%)',
       CAST(CAST(100.0*SUM(CASE WHEN DATEDIFF(day,'19000101',incident_date)%7 IN (5,6) THEN 1 ELSE 0 END)/COUNT(*) AS DECIMAL(5,1)) AS VARCHAR(20)) FROM base
UNION ALL SELECT 'Victims killed, all incidents (%)',
       CAST(CAST(100.0*SUM(Dead)/SUM(total_victims) AS DECIMAL(5,1)) AS VARCHAR(20)) FROM base
UNION ALL SELECT 'Victims killed, domestic/family incidents (%)',
       CAST(CAST(100.0*SUM(Dead)/SUM(total_victims) AS DECIMAL(5,1)) AS VARCHAR(20))
       FROM base WHERE incident_type = 'Domestic / family';
/* ================================== END OF SCRIPT ================================== */