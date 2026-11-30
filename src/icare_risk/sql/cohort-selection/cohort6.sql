/*
================================================================================
Query Purpose:
For each individual hospital spell (admission) of a patient, identify if there
is a microbiology/blood culture sample collected within the admission window
and return patient, spell and culture results details (including resolved zz*
sensitivity rows).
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
        CAST(
            CONCAT(ADMISSION_DATE, ' ', COALESCE(ADMISSION_TIME, '00:00:00'))
            AS TIMESTAMP
        ) AS ADMISSION_TIMESTAMP
    FROM ICHT_PROD.ICARE_ICHT.ICARE_EPISODES_ANON
),
MICRO_NORMALIZED AS (
    SELECT
        SUBJECT,
        LAB_TEST_ID,
        ORDER_CODE,
        ORDER_NAME,
        SITE,
        ORGANISM_BUG,
        SENSITIVITY,
        LATEST_COLLECT_DT,
        NULLIF(LOWER(TRIM(CAST(ORDER_CODE AS VARCHAR))), '') AS NORM_ORDER_CODE,
        REGEXP_LIKE(
            COALESCE(LOWER(TRIM(CAST(ORDER_CODE AS VARCHAR))), ''),
            '^zz\\d+$',
            'i'
        ) AS IS_ZZ
    FROM ICHT_PROD.ICARE_ICHT.ICARE_MICROBIOLOGY_ANON
),
BASE_ORDER_PER_TEST AS (
    SELECT
        LAB_TEST_ID,
        -- Picks the first non-zz order code per LAB_TEST_ID; add ORDER BY in
        -- a QUALIFY/ROW_NUMBER CTE if you need deterministic ordering across rows
        MIN(CASE WHEN NOT IS_ZZ THEN NORM_ORDER_CODE END) AS FIRST_BASE_CODE,
        COUNT(DISTINCT CASE WHEN NOT IS_ZZ THEN NORM_ORDER_CODE END) AS N_DISTINCT_BASE_CODES
    FROM MICRO_NORMALIZED
    GROUP BY LAB_TEST_ID
),
MICRO_TESTS AS (
    SELECT
        m.SUBJECT,
        m.LAB_TEST_ID,
        m.ORDER_CODE,
        CASE
            WHEN m.IS_ZZ AND b.FIRST_BASE_CODE IS NOT NULL THEN b.FIRST_BASE_CODE
            ELSE m.NORM_ORDER_CODE
        END AS ORDER_CODE_RESOLVED,
        b.N_DISTINCT_BASE_CODES,
        m.ORDER_NAME,
        m.SITE,
        m.ORGANISM_BUG,
        m.SENSITIVITY,
        m.LATEST_COLLECT_DT
    FROM MICRO_NORMALIZED m
    LEFT JOIN BASE_ORDER_PER_TEST b
        ON m.LAB_TEST_ID = b.LAB_TEST_ID
    WHERE COALESCE(
        CASE
            WHEN m.IS_ZZ AND b.FIRST_BASE_CODE IS NOT NULL THEN b.FIRST_BASE_CODE
            ELSE m.NORM_ORDER_CODE
        END,
        ''
    ) IN ('bldcul', 'blpcul', 'fbcul', '9fbcul')
)
SELECT
    s.*,
    m.LAB_TEST_ID,
    m.ORDER_CODE,
    m.ORDER_CODE_RESOLVED,
    m.N_DISTINCT_BASE_CODES,
    m.ORDER_NAME,
    m.SITE,
    m.ORGANISM_BUG,
    m.SENSITIVITY,
    m.LATEST_COLLECT_DT
FROM ADMISSION_SPELLS s
INNER JOIN MICRO_TESTS m
    ON s.SUBJECT = m.SUBJECT
WHERE m.LATEST_COLLECT_DT BETWEEN s.ADMISSION_TIMESTAMP
    AND DATEADD(HOUR, 48, s.ADMISSION_TIMESTAMP);