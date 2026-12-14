# US Mass Shootings:  SQL Analytics Project

An end-to-end data analytics project in **SQL Server (T-SQL)**. It takes a raw public dataset of US mass shootings, finds and fixes its data quality problems, and answers a defined business question with exploratory analysis and statistics. The findings are written up as an executive report.

**Tools:** SQL Server · SSMS · T-SQL (window functions, CTEs, statistical tests in pure SQL)

---

## Question

> **Where, when and in what circumstances do US mass shootings happen, and where would prevention and response resources reduce the most harm?**

| # | Sub-question |
|---|---|
| Q1 | Is the problem growing, and how fast? |
| Q2 | Where is it concentrated: states, cities, per resident? |
| Q3 | When does it happen: season, day of week, specific dates? |
| Q4 | How severe are incidents, and do a few events account for most victims? |
| Q5 | Which circumstances are the most lethal? |

---

## Key findings

| Question | Answer |
|---|---|
| **Growth** | Incidents more than doubled from **322 (2018) to 696 (2021)**, about **29% a year**. Jan–Jul 2022 was **7% above** the same months of 2021. |
| **Where** | Per resident, **DC (7.5x), Louisiana (3.4x) and Illinois (2.8x)** the national rate. **15 cities hold 30%** of all incidents; Chicago alone has 7.8%. |
| **When** | Weekend days see **2.5x** the weekday rate. June and July run **1.5–1.6x** the average day. **July 4–5 run 4.7x** an average day. |
| **Severity** | **78%** of incidents have 4–5 victims. The largest 5% of incidents cause only **13%** of victims. Harm comes from many small incidents, not a few massacres. |
| **Circumstances** | Domestic/family shootings are **4% of incidents but 12% of deaths**, and **66% of their victims die**. Party/gathering shootings are 18% of incidents, and 73% of them fall on weekends. |

**Recommendations:** concentrate prevention in the ~15 high-burden cities; staff to the calendar (summer weekends, July 4); target gatherings; run a separate domestic-violence track; fix the data at its source.

---

## Dataset

- **File:** `History_of_Mass_Shootings_in_the_USA.csv`, 2,712 rows, 1924 to July 2022
- **Columns:** `Date`, `City`, `State`, `Dead`, `Injured`, `Total`, `Description`
- **Table name used throughout:** `mass_shootings`

**Analysis scope:** January 2018 to July 2022 (2,517 incidents). Before 2018 the source lists only 0–21 notable events a year; from 2018 it lists every incident (300–700 a year). Mixing the two eras would fake a 15-fold "rise", so trends and rates use 2018 onward. The earlier rows are kept as historical context.

---

## Data quality issues found and fixed

| Issue | Rows | Fix |
|---|---|---|
| Day and month swapped in dates from 2021 and earlier when both were 12 or less (e.g. El Paso, 3 Aug 2019, stored as `08-03-2019`) | 802 | Swapped back by rule; validated against well-known events and the dataset's end date |
| Letters "and" stripped from state names (`Maryl`, `Rhode Isl`, `Virgin Isls`) | 88 | Restored full names |
| City or county shifted into the State column (`Samson`, `Lancaster County`) | 7 | Mapped to the correct state from the description |
| Washington DC under two names | 34 | Merged into `District of Columbia` |
| `Total` not equal to `Dead + Injured` | 5 | Recomputed |
| Same date, city and counts appearing twice | 11 pairs | Kept: the descriptions show separate incidents |

The date problem was the most important finding. Every value *looks* like valid DD-MM-YYYY, so it passes a normal type check. It only showed up when known events were checked against their real dates.

---

## Methods and SQL techniques

| Script section | What it does | Techniques |
|---|---|---|
| 0 Setup and load | Loads the CSV; converts `[Date]` back to raw text if the import typed it as DATE | `BULK INSERT`, `sys.columns`, dynamic SQL, `sp_rename` |
| 1 Profiling | Detects date, state, total and coverage problems | `GROUP BY` checks, evidence queries |
| 2 Cleaning | Fixes data in place; adds era and circumstance columns | `UPDATE` + `CASE`, `DATEFROMPARTS`, `LIKE` text rules |
| 3 Overview | Era comparison and descriptive statistics | `PERCENTILE_CONT`, `STDEV`, skewness, Pearson r |
| 4 Trend (Q1) | Growth over time | `LAG` (YoY), CAGR, rolling 12-month average, least-squares slope |
| 5 Geography (Q2) | Concentration by state and city | 2020 Census join, per-capita rates, Pareto cumulative share |
| 6 Timing (Q3) | Seasonality and weekly pattern | Recursive calendar CTE, seasonality index, chi-square tests |
| 7 Severity (Q4) | How harm is distributed | Size bands, top 1/5/10% share, z-score outliers |
| 8 Circumstances (Q5) | Lethality by incident type | Keyword classification of descriptions, cross-tabs |
| 9 Summary | Headline numbers in one grid | `UNION ALL` scorecard |

All statistics (correlation, regression slope, skewness, chi-square) are calculated in plain T-SQL, with no external tools.

---

## How to run

**Requirements:** SQL Server 2017 or later and SQL Server Management Studio (SSMS).

1. **Load the data.** Either way works:
   - **Option A (default):** in SSMS, right-click your database > **Tasks > Import Flat File**, choose the CSV and name the table `mass_shootings`.
2. **Open** `mass_shootings_analysis.sql` in SSMS and pick your database in the toolbar dropdown.
3. **Run** with nothing highlighted: press **F5** or click **Execute**. Each section returns its own result grids.

**Check after cleaning (section 2.7):** 2,712 rows, 0 unparsed dates, 802 dates corrected, 52 states and territories.

### Troubleshooting

| Error | Cause | Fix |
|---|---|---|
| `Argument data type date is invalid for argument 1 of substring function` | The import typed `[Date]` as DATE and section 0.2 hasn't run | Run section 0.2, or re-import with the Date column set to `nvarchar(10)` |
| `Invalid column name 'incident_date'` | Section 0.3 (analysis columns) hasn't run | Run section 0.3 first |
| `Incorrect syntax near '='` | Only part of a statement was highlighted when you ran it | Highlight whole sections (from the first comment line down to `GO`), or highlight nothing |

---


## Limitations

- Only 2018 onward is comparable, and 2022 covers January to July only.
- The data comes from a single public compilation; some months look under-recorded (September 2018 has 9 incidents against 35 in August).
- Dates were corrected by a rule, validated against known events rather than row by row.
- Per-capita rates use a single population snapshot (April 2020 Census).
- Circumstance categories come from keyword rules over short descriptions, and about half can't be classified.
- The findings describe patterns, not causes.

---

## Author

**Praise Odosa Eghaghe**, Data Analyst
[LinkedIn](https://www.linkedin.com/in/praise-odosa-eghaghe/)
