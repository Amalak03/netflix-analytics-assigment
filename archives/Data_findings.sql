

-- =====================================================================
-- 13. INSPECT, CLEAN, TRANSFORM, KPIs & INSIGHTS  (Snowflake)
-- Source table: NETFLIX_ANALYTICS_DB.RAW.NETFLIX_ANALYTICS_TABLE
-- =====================================================================
USE ROLE ACCOUNTADMIN;
USE DATABASE NETFLIX_ANALYTICS_DB;
USE SCHEMA RAW;


-- =====================================================================
-- A. INSPECT (data profiling)
-- =====================================================================

-- A1. Row count and distinct keys
SELECT COUNT(*) AS total_rows,
       COUNT(DISTINCT show_id) AS distinct_show_ids
FROM NETFLIX_ANALYTICS_TABLE;

-- A2. Missing values per column
SELECT
    COUNT(*)                                                    AS total_rows,
    COUNT_IF(show_id IS NULL OR TRIM(show_id) = '')             AS missing_show_id,
    COUNT_IF(type IS NULL OR TRIM(type) = '')                   AS missing_type,
    COUNT_IF(title IS NULL OR TRIM(title) = '')                 AS missing_title,
    COUNT_IF(director IS NULL OR TRIM(director) = '')           AS missing_director,
    COUNT_IF("CAST" IS NULL OR TRIM("CAST") = '')               AS missing_cast,
    COUNT_IF(country IS NULL OR TRIM(country) = '')             AS missing_country,
    COUNT_IF(date_added IS NULL)                                AS missing_date_added,
    COUNT_IF(release_year IS NULL)                              AS missing_release_year,
    COUNT_IF(rating IS NULL OR TRIM(rating) = '')               AS missing_rating,
    COUNT_IF(duration IS NULL OR TRIM(duration) = '')           AS missing_duration,
    COUNT_IF(listed_in IS NULL OR TRIM(listed_in) = '')         AS missing_listed_in,
    COUNT_IF(description IS NULL OR TRIM(description) = '')     AS missing_description
FROM NETFLIX_ANALYTICS_TABLE;

-- A3. Duplicates (same show_id, or same title + type + release year)
SELECT show_id, COUNT(*) AS cnt
FROM NETFLIX_ANALYTICS_TABLE
GROUP BY show_id HAVING COUNT(*) > 1;

SELECT LOWER(TRIM(title)) AS title, type, release_year, COUNT(*) AS cnt
FROM NETFLIX_ANALYTICS_TABLE
GROUP BY 1, 2, 3 HAVING COUNT(*) > 1;

-- A4. Categorical values: type and rating
SELECT type, COUNT(*) AS cnt FROM NETFLIX_ANALYTICS_TABLE GROUP BY type ORDER BY cnt DESC;
SELECT rating, COUNT(*) AS cnt FROM NETFLIX_ANALYTICS_TABLE GROUP BY rating ORDER BY cnt DESC;
-- Watch for ratings that look like "74 min": duration was shifted into the rating column.

-- A5. Ranges
SELECT MIN(date_added) AS first_added, MAX(date_added) AS last_added,
       MIN(release_year) AS oldest_release, MAX(release_year) AS newest_release
FROM NETFLIX_ANALYTICS_TABLE;

-- A6. Duration formats ("90 min" for movies, "2 Seasons" for TV shows)
SELECT type, duration, COUNT(*) AS cnt
FROM NETFLIX_ANALYTICS_TABLE
GROUP BY type, duration
ORDER BY type, cnt DESC
LIMIT 30;


-- =====================================================================
-- B. CLEAN & TRANSFORM  ->  NETFLIX_CLEAN
-- =====================================================================
-- Fixes applied:
--   * trim whitespace, standardise case
--   * blank / NULL director, cast, country -> 'Unknown'
--   * duration that landed in the rating column is moved back to duration
--   * duration split into numeric value + unit (Minutes / Seasons)
--   * new columns: year/month added, years_to_netflix, primary_country, rating_group
--   * duplicates removed on show_id


CREATE OR REPLACE TABLE NETFLIX_CLEAN AS
WITH base AS (
    SELECT
        TRIM(show_id)                                            AS show_id,
        INITCAP(TRIM(type))                                      AS content_type,
        TRIM(title)                                              AS title,
        COALESCE(NULLIF(TRIM(director), ''), 'Unknown')          AS director,
        COALESCE(NULLIF(TRIM("CAST"), ''), 'Unknown')            AS cast_list,
        COALESCE(NULLIF(TRIM(country), ''), 'Unknown')           AS country,
        date_added,
        release_year,
        CASE WHEN UPPER(TRIM(rating)) LIKE '%MIN' THEN NULL
             ELSE NULLIF(UPPER(TRIM(rating)), '') END            AS rating,
        COALESCE(NULLIF(TRIM(duration), ''),
                 CASE WHEN UPPER(TRIM(rating)) LIKE '%MIN' THEN TRIM(rating) END) AS duration_raw,
        NULLIF(TRIM(listed_in), '')                              AS listed_in,
        NULLIF(TRIM(description), '')                            AS description
    FROM NETFLIX_ANALYTICS_TABLE
)
SELECT
    show_id,
    content_type,
    title,
    director,
    cast_list,
    country,
    TRIM(SPLIT_PART(country, ',', 1))                            AS primary_country,
    date_added,
    YEAR(date_added)                                             AS year_added,
    MONTH(date_added)                                            AS month_added,
    MONTHNAME(date_added)                                        AS month_name,
    release_year,
    YEAR(date_added) - release_year                              AS years_to_netflix,
    COALESCE(rating, 'Unrated')                                  AS rating,
    CASE
        WHEN rating IN ('TV-Y', 'TV-Y7', 'TV-Y7-FV', 'TV-G', 'G')  THEN 'Kids'
        WHEN rating IN ('PG', 'TV-PG')                             THEN 'Older Kids'
        WHEN rating IN ('PG-13', 'TV-14')                          THEN 'Teens'
        WHEN rating IN ('R', 'TV-MA', 'NC-17')                     THEN 'Adults'
        ELSE 'Unrated'
    END                                                          AS rating_group,
    TRY_TO_NUMBER(REGEXP_SUBSTR(duration_raw, '\\d+'))           AS duration_value,
    CASE WHEN duration_raw ILIKE '%season%' THEN 'Seasons'
         WHEN duration_raw ILIKE '%min%'    THEN 'Minutes' END   AS duration_unit,
    listed_in,
    description
FROM base
QUALIFY ROW_NUMBER() OVER (PARTITION BY show_id ORDER BY date_added DESC NULLS LAST) = 1;

-- Quick check
SELECT COUNT(*) AS clean_rows FROM NETFLIX_CLEAN;
SELECT * FROM NETFLIX_CLEAN LIMIT 10;

-- Bridge tables for multi-valued columns (one row per title + genre / country / actor)
CREATE OR REPLACE TABLE NETFLIX_GENRE AS
SELECT c.show_id, c.content_type, TRIM(g.value::STRING) AS genre
FROM NETFLIX_CLEAN c, LATERAL FLATTEN(INPUT => SPLIT(c.listed_in, ',')) g
WHERE c.listed_in IS NOT NULL;

CREATE OR REPLACE TABLE NETFLIX_COUNTRY AS
SELECT c.show_id, c.content_type, TRIM(x.value::STRING) AS country
FROM NETFLIX_CLEAN c, LATERAL FLATTEN(INPUT => SPLIT(c.country, ',')) x
WHERE c.country <> 'Unknown' AND TRIM(x.value::STRING) <> '';

CREATE OR REPLACE TABLE NETFLIX_ACTOR AS
SELECT c.show_id, c.content_type, TRIM(a.value::STRING) AS actor
FROM NETFLIX_CLEAN c, LATERAL FLATTEN(INPUT => SPLIT(c.cast_list, ',')) a
WHERE c.cast_list <> 'Unknown' AND TRIM(a.value::STRING) <> '';

CREATE OR REPLACE TABLE NETFLIX_DIRECTOR AS
SELECT c.show_id, c.content_type, TRIM(d.value::STRING) AS director
FROM NETFLIX_CLEAN c, LATERAL FLATTEN(INPUT => SPLIT(c.director, ',')) d
WHERE c.director <> 'Unknown' AND TRIM(d.value::STRING) <> '';


-- =====================================================================
-- C. KPIs
-- =====================================================================

-- C1. Headline KPIs (one row)
SELECT
    COUNT(*)                                                         AS total_titles,
    COUNT_IF(content_type = 'Movie')                                 AS total_movies,
    COUNT_IF(content_type = 'Tv Show')                               AS total_tv_shows,
    ROUND(100 * COUNT_IF(content_type = 'Movie') / COUNT(*), 1)      AS pct_movies,
    ROUND(100 * COUNT_IF(content_type = 'Tv Show') / COUNT(*), 1)    AS pct_tv_shows,
    (SELECT COUNT(DISTINCT country)  FROM NETFLIX_COUNTRY)           AS countries_represented,
    (SELECT COUNT(DISTINCT genre)    FROM NETFLIX_GENRE)             AS genres,
    (SELECT COUNT(DISTINCT director) FROM NETFLIX_DIRECTOR)          AS directors,
    MIN(release_year)                                                AS oldest_release_year,
    MAX(year_added)                                                  AS latest_year_added,
    ROUND(AVG(years_to_netflix), 1)                                  AS avg_years_release_to_netflix,
    ROUND(AVG(IFF(duration_unit = 'Minutes', duration_value, NULL)), 0) AS avg_movie_minutes,
    ROUND(AVG(IFF(duration_unit = 'Seasons', duration_value, NULL)), 1) AS avg_tv_seasons,
    ROUND(100 * COUNT_IF(rating_group = 'Adults') / COUNT(*), 1)     AS pct_adult_content,
    ROUND(100 * COUNT_IF(country  = 'Unknown') / COUNT(*), 1)        AS pct_missing_country,
    ROUND(100 * COUNT_IF(director = 'Unknown') / COUNT(*), 1)        AS pct_missing_director
FROM NETFLIX_CLEAN;


-- =====================================================================
-- D. INSIGHTS
-- =====================================================================

-- D1. Movies vs TV shows
SELECT content_type, COUNT(*) AS titles,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct
FROM NETFLIX_CLEAN
GROUP BY content_type;

-- D2. Content growth: titles added per year, by type
SELECT year_added,
       COUNT(*)                              AS titles_added,
       COUNT_IF(content_type = 'Movie')      AS movies,
       COUNT_IF(content_type = 'Tv Show')    AS tv_shows
FROM NETFLIX_CLEAN
WHERE year_added IS NOT NULL
GROUP BY year_added
ORDER BY year_added;

-- D3. Seasonality: which months get the most additions
SELECT month_added, month_name, COUNT(*) AS titles_added
FROM NETFLIX_CLEAN
WHERE month_added IS NOT NULL
GROUP BY month_added, month_name
ORDER BY month_added;

-- D4. Top 10 countries (counts every country on co-productions)
SELECT country, COUNT(*) AS titles,
       ROUND(100 * RATIO_TO_REPORT(COUNT(*)) OVER (), 1) AS pct_of_country_credits
FROM NETFLIX_COUNTRY
GROUP BY country
ORDER BY titles DESC
LIMIT 10;

-- D5. Top 10 genres overall, then split by type
SELECT genre, COUNT(*) AS titles
FROM NETFLIX_GENRE
GROUP BY genre
ORDER BY titles DESC
LIMIT 10;

SELECT content_type, genre, COUNT(*) AS titles
FROM NETFLIX_GENRE
GROUP BY content_type, genre
QUALIFY ROW_NUMBER() OVER (PARTITION BY content_type ORDER BY COUNT(*) DESC) <= 5
ORDER BY content_type, titles DESC;

-- D6. Audience mix: rating and rating group
SELECT rating, COUNT(*) AS titles,
       ROUND(100 * RATIO_TO_REPORT(COUNT(*)) OVER (), 1) AS pct
FROM NETFLIX_CLEAN
GROUP BY rating
ORDER BY titles DESC;

SELECT rating_group, content_type, COUNT(*) AS titles
FROM NETFLIX_CLEAN
GROUP BY rating_group, content_type
ORDER BY rating_group, titles DESC;

-- D7. Top 10 directors and actors
SELECT director, COUNT(*) AS titles
FROM NETFLIX_DIRECTOR
GROUP BY director
ORDER BY titles DESC
LIMIT 10;

SELECT actor, COUNT(*) AS titles
FROM NETFLIX_ACTOR
GROUP BY actor
ORDER BY titles DESC
LIMIT 10;

-- D8. Movie length distribution
SELECT CASE
           WHEN duration_value < 60  THEN '1. Under 60 min'
           WHEN duration_value < 90  THEN '2. 60-89 min'
           WHEN duration_value < 120 THEN '3. 90-119 min'
           WHEN duration_value < 150 THEN '4. 120-149 min'
           ELSE                           '5. 150+ min'
       END AS movie_length,
       COUNT(*) AS movies
FROM NETFLIX_CLEAN
WHERE content_type = 'Movie' AND duration_unit = 'Minutes'
GROUP BY 1
ORDER BY 1;

-- D9. TV shows by number of seasons
SELECT duration_value AS seasons, COUNT(*) AS tv_shows,
       ROUND(100 * RATIO_TO_REPORT(COUNT(*)) OVER (), 1) AS pct
FROM NETFLIX_CLEAN
WHERE content_type = 'Tv Show' AND duration_unit = 'Seasons'
GROUP BY duration_value
ORDER BY duration_value;

-- D10. Catalogue freshness: new releases vs older library
SELECT CASE
           WHEN years_to_netflix <= 1  THEN 'Added within 1 year of release'
           WHEN years_to_netflix <= 5  THEN 'Added 2-5 years after release'
           WHEN years_to_netflix <= 10 THEN 'Added 6-10 years after release'
           ELSE                             'Added 10+ years after release'
       END AS freshness_bucket,
       COUNT(*) AS titles,
       ROUND(100 * RATIO_TO_REPORT(COUNT(*)) OVER (), 1) AS pct
FROM NETFLIX_CLEAN
WHERE years_to_netflix IS NOT NULL
GROUP BY 1
ORDER BY MIN(years_to_netflix);

-- D11. Release-year decade mix
SELECT FLOOR(release_year / 10) * 10 AS decade, COUNT(*) AS titles
FROM NETFLIX_CLEAN
GROUP BY decade
ORDER BY decade;

-- D12. Top 5 countries: movies vs TV shows
SELECT country,
       COUNT_IF(content_type = 'Movie')   AS movies,
       COUNT_IF(content_type = 'Tv Show') AS tv_shows,
       COUNT(*)                           AS total
FROM NETFLIX_COUNTRY
GROUP BY country
ORDER BY total DESC
LIMIT 5;

-- D13. Which countries lean toward mature content (min 5 titles)
SELECT primary_country,
       COUNT(*) AS titles,
       ROUND(100 * COUNT_IF(rating_group = 'Adults') / COUNT(*), 1) AS pct_adult
FROM NETFLIX_CLEAN
WHERE primary_country <> 'Unknown'
GROUP BY primary_country
HAVING COUNT(*) >= 5
ORDER BY pct_adult DESC
LIMIT 10;



