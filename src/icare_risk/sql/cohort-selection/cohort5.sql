/*
================================================================================
Query Purpose:
For each hospital spell, identify monomicrobial blood culture isolates for target
Gram-negative organisms collected within the first 48 hours of admission, and
return patient, spell, and culture result details.
================================================================================
*/

WITH ADMISSION_SPELLS AS (
    SELECT 
        SUBJECT,
        SPELL_IDENTIFIER,
        ENCNTR_ID,
        EPISODE_IDENTIFIER,
        ORDER_NO_OF_EPISODE,
        ADMISSION_METHOD,
        ADMISSION_METHOD_DESC,
        ADMISSION_SOURCE,
        ADMISSION_SOURCE_DESC,
        ADMISSION_DATE,
        ADMISSION_TIME,
        DISCHARGE_DATE,
        AGE_AT_ADMISSION,
        CAST(CONCAT(ADMISSION_DATE, ' ', COALESCE(ADMISSION_TIME, '00:00:00')) 
             AS TIMESTAMP
        ) AS ADMISSION_TIMESTAMP
    FROM ICHT_PROD.ICARE_ICHT.ICARE_EPISODES_ANON
),
MICRO_TESTS_48H AS (
    SELECT 
        s.*,
        m.LAB_TEST_ID,
        m.ORDER_CODE,
        m.ORDER_NAME,
        m.SITE,
        m.ORGANISM_BUG,
        m.SENSITIVITY,
        m.LATEST_COLLECT_DT,
        LOWER(TRIM(m.ORDER_CODE::VARCHAR)) AS code_low,
        LOWER(TRIM(m.SITE::VARCHAR)) AS site_low,
        LOWER(TRIM(m.ORGANISM_BUG::VARCHAR)) AS org_low
    FROM ADMISSION_SPELLS s
    INNER JOIN ICHT_PROD.ICARE_ICHT.ICARE_MICROBIOLOGY_ANON m
        ON s.SUBJECT = m.SUBJECT
    WHERE m.LATEST_COLLECT_DT BETWEEN s.ADMISSION_TIMESTAMP AND DATEADD(HOUR, 48, s.ADMISSION_TIMESTAMP)
      AND LOWER(TRIM(m.ORDER_CODE::VARCHAR)) IN (
          'zz00','zz01','zz02','zz03','zz04','zz05','zz06',
          'zz07','zz08','zz09','zz10','zz11','zz12',
          'bldcul','blpcul','fbcul','9fbcul'
      )
      AND LOWER(TRIM(m.SITE::VARCHAR)) = 'blood'
),
TEST_BUG_COUNTS AS (
    SELECT
        LAB_TEST_ID,
        COUNT(DISTINCT NULLIF(org_low, '')) AS distinct_bugs_in_test
    FROM MICRO_TESTS_48H
    GROUP BY LAB_TEST_ID
)
SELECT
    -- Spell columns (avoiding helper columns from MICRO_TESTS_48H)
    t48.SUBJECT,
    t48.SPELL_IDENTIFIER,
    t48.ENCNTR_ID,
    t48.EPISODE_IDENTIFIER,
    t48.ORDER_NO_OF_EPISODE,
    t48.ADMISSION_METHOD,
    t48.ADMISSION_METHOD_DESC,
    t48.ADMISSION_SOURCE,
    t48.ADMISSION_SOURCE_DESC,
    t48.ADMISSION_DATE,
    t48.ADMISSION_TIME,
    t48.DISCHARGE_DATE,
    t48.AGE_AT_ADMISSION,
    t48.ADMISSION_TIMESTAMP,
    -- Microbiology columns
    t48.LAB_TEST_ID,
    t48.ORDER_CODE,
    t48.ORDER_NAME,
    t48.SITE,
    t48.ORGANISM_BUG,
    t48.SENSITIVITY,
    t48.LATEST_COLLECT_DT
FROM MICRO_TESTS_48H t48
INNER JOIN TEST_BUG_COUNTS tbc
    ON t48.LAB_TEST_ID = tbc.LAB_TEST_ID
WHERE tbc.distinct_bugs_in_test = 1
  AND NULLIF(t48.org_low, '') IS NOT NULL
  AND (
      CONTAINS(t48.org_low, 'escherichia')
      OR REGEXP_LIKE(t48.org_low, '(^|[^a-z])coli([^a-z]|$)')
      OR CONTAINS(t48.org_low, 'klebs')
      OR CONTAINS(t48.org_low, 'proteus')
  );