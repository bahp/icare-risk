/*
================================================================================
Query Purpose:
For each individual hospital spell (admission) of a patient, identify
monomicrobial cultures (after resolving zz* order codes, renaming variants,
and excluding non-organism / unwanted entries) within the admission window
for target order codes, sites, and organisms—retaining ALL rows (including zz*
sensitivity/antibiotic rows) for each qualifying LAB_TEST_ID.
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
MICRO_CLEAN_BASE AS (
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
        ) AS IS_ZZ,
        LOWER(TRIM(CAST(SITE AS VARCHAR))) AS NORM_SITE,
        CASE
            WHEN ORGANISM_BUG IS NULL THEN NULL
            ELSE CASE LOWER(TRIM(CAST(ORGANISM_BUG AS VARCHAR)))
                WHEN 'e.coli' THEN 'escherichia coli'
                WHEN 's.aureus' THEN 'staphylococcus aureus'
                WHEN 's.epidermidis' THEN 'staphylococcus epidermidis'
                WHEN 'staph capitis' THEN 'staphylococcus capitis'
                WHEN 'staphyloccocus capitis' THEN 'staphylococcus capitis'
                WHEN 'staph caprae' THEN 'staphylococcus caprae'
                WHEN 'saccharomyces cervisiae' THEN 'saccharomyces cerevisiae'
                WHEN 'spingobacterium multivorum' THEN 'sphingobacterium multivorum'
                WHEN 'elizabethkingia  miricola' THEN 'elizabethkingia miricola'
                WHEN 'streptococcus sanguis' THEN 'streptococcus sanguinis'
                WHEN 'burkholderia sp' THEN 'burkholderia sp.'
                WHEN 'burkholderia species' THEN 'burkholderia sp.'
                WHEN 'candida (torulopsis) glabrata' THEN 'candida glabrata'
                WHEN 'pichia kudriavzevii (previously known as candida krusei)' THEN 'pichia kudriavzevii'
                WHEN 'pichia kudriavzevii, previously known as candida krusei' THEN 'pichia kudriavzevii'
                WHEN 'meyerozyma guilliermondii (previously known as candida guilliermondii)' THEN 'meyerozyma guilliermondii'
                WHEN 'clavispora lusitaniae (previously known as candida lusitaniae)' THEN 'clavispora lusitaniae'
                WHEN 'kluyveromyces marxianus (previously known as candida kefyr)' THEN 'kluyveromyces marxianus'
                ELSE LOWER(TRIM(CAST(ORGANISM_BUG AS VARCHAR)))
            END
        END AS NORM_ORGANISM_BUG
    FROM ICHT_PROD.ICARE_ICHT.ICARE_MICROBIOLOGY_ANON
),
MICRO_WITH_FLAGS AS (
    SELECT
        m.*,
        CASE
            WHEN NORM_ORGANISM_BUG IS NULL THEN TRUE
            WHEN NORM_ORGANISM_BUG IN (
                '', 'none', 'not performed', 'not done', 'microscopy', 'including', 'and',
                'isolated', 'predominantly', 'a predominant growth of', 'scanty', 'formed',
                'unformed', 'semi-formed', '+', '++', '+++', '1100', '>15', '>15 cfu',
                '<15 cfu', '>10000', '> 100,000 cfu/ml', '10,000 to 100,000 cfu/ml',
                '10*4 - 10*5 cfu/ml', '10*5 cfu/ml', 'appearance:', 'reference lab report:',
                'mycology report:', 'identified as:', 'further identified as:',
                'this isolate has been identified as:', 'was identified as',
                'not in enumerations list', 'repeat phoenix', 'consistent with previous sample',
                'fluid in blood culture bottles', 'order error', 'ordered in error',
                'no sample received', 'sample unsuitable for analysis', 'unsuitable sample',
                'cim negative', 'bhsb', 'enterobacteriaceae', 'yeast', 'yeasts', 'fungus',
                'cell count not performed.', 'dry swab received', 'edta only received',
                'edta sample received', 'edta sample received.', 'empty specimen container received',
                'empty specimen container received, please repeat', 'swab received', 'swab received.',
                'swab sample received', 'viral swab received', 'further identification:',
                'further identified as', 'mycobacterium identified as', 'microscopy not performed',
                'microscopy not performed.', 'no anaerobes', 'no microscopy due to covid19',
                'no microscopy performed', 'neonatal screen', 'no site specified.', 'site not specified.',
                'referred to mycology department.', 'specimen cultured in enrichment broth only.',
                'specimen received without request form',
                'this organism was isolated from enrichment culture only.',
                'very little sample received.', 'yeast (probably candida albicans)',
                'yeast: germ tube negative',
                'culture for salmonella, shigella and campylobacter is no longer routinely carried out on in-patients. if required, please contact microbiologist.',
                'germ tube positive: probable candida albicans',
                'anaerobes', 'anaerobic coccus', 'gram positive cocci', 'gram negative bacilli',
                'gram positive bacilli', 'gram negative cocci', 'gram negative coccobacilli',
                'gram negative coccobacillus', 'gram variable bacilli', 'gram variable rods',
                'gpc in clusters', 'alpha haemolytic streptococcus', 'viridans streptococcus',
                'viridans type streptococcus', 'beta-haemolytic streptococcus',
                'beta-haemolytic strep. group a', 'beta-haemolytic strep. group b',
                'beta-haemolytic strep. group c', 'beta-haemolytic strep. group g',
                'beta-haemolytic strep. group c/g', 'coagulase negative staphylococcus',
                'coagulase negative staphylococcus (second type)',
                'coagulase negative staphylococcus (third type)',
                'mixed coagulase negative staphylococci', 'mixta calida'
            ) THEN TRUE
            WHEN REGEXP_LIKE(
                NORM_ORGANISM_BUG,
                '(no growth|not isolated|not detected|no .* isolated|no .* growth|'
                || 'mixed |flora|contaminat|unsuitable|unlabelled|leaked|insufficient|'
                || 'duplicate|cancelled|accession number|report no\\.|sample dated|amended report|'
                || 'additional report|further report|extended report|culture report|error|'
                || 'discarded|inappropriate container|minimum required identifiers|bottle|'
                || 'carbapenemase|esbl|mrsa|vancomycin resistant|eradication guidelines|'
                || 'will not respond|synergy with|coliform|mould|fungi|filamentous|dematiaceous|'
                || 'cfu/ml|per m[el]l?|sent to |sample not received|more than one specimen|'
                || 'mismatch of names|apologies|not routinely carried out|summary of the ref lab)',
                'i'
            ) THEN TRUE
            ELSE FALSE
        END AS IS_BAD_ORG
    FROM MICRO_CLEAN_BASE
),
TEST_SUMMARY AS (
    SELECT
        LAB_TEST_ID,
        MIN(CASE WHEN NOT IS_ZZ THEN NORM_ORDER_CODE END) AS FIRST_BASE_CODE,
        COUNT(DISTINCT CASE WHEN NOT IS_BAD_ORG THEN NORM_ORGANISM_BUG END) AS N_ORGANISMS,
        -- True if at least one valid organism row in this LAB_TEST_ID matches
        -- the target order codes, sites, and organisms
        MAX(
            CASE
                WHEN NOT IS_BAD_ORG
                 AND NORM_SITE IN ('blood')
                 AND NORM_ORGANISM_BUG IN (
                     'escherichia coli',
                     'klebsiella pneumoniae',
                     'klebsiella oxytoca',
                     'proteus mirabilis'
                 )
                THEN 1 ELSE 0
            END
        ) AS HAS_TARGET_ORG
    FROM MICRO_WITH_FLAGS
    GROUP BY LAB_TEST_ID
),
QUALIFYING_TESTS AS (
    SELECT
        m.SUBJECT,
        m.LAB_TEST_ID,
        m.ORDER_CODE,
        CASE
            WHEN m.IS_ZZ AND t.FIRST_BASE_CODE IS NOT NULL THEN t.FIRST_BASE_CODE
            ELSE m.NORM_ORDER_CODE
        END AS ORDER_CODE_RESOLVED,
        m.ORDER_NAME,
        m.SITE,
        m.NORM_SITE,
        m.ORGANISM_BUG,
        m.NORM_ORGANISM_BUG,
        m.IS_BAD_ORG,
        t.N_ORGANISMS,
        m.SENSITIVITY,
        m.LATEST_COLLECT_DT
    FROM MICRO_WITH_FLAGS m
    INNER JOIN TEST_SUMMARY t
        ON m.LAB_TEST_ID = t.LAB_TEST_ID
    WHERE t.N_ORGANISMS = 1
      AND t.HAS_TARGET_ORG = 1
      AND COALESCE(
          CASE
              WHEN m.IS_ZZ AND t.FIRST_BASE_CODE IS NOT NULL THEN t.FIRST_BASE_CODE
              ELSE m.NORM_ORDER_CODE
          END,
          ''
      ) IN ('bldcul', 'blpcul', 'fbcul', '9fbcul')
)
SELECT
    s.*,
    q.LAB_TEST_ID,
    q.ORDER_CODE,
    q.ORDER_CODE_RESOLVED,
    q.N_ORGANISMS,
    q.ORDER_NAME,
    q.SITE,
    q.NORM_SITE,
    q.ORGANISM_BUG,
    q.NORM_ORGANISM_BUG,
    q.IS_BAD_ORG,
    q.SENSITIVITY,
    q.LATEST_COLLECT_DT
FROM ADMISSION_SPELLS s
INNER JOIN QUALIFYING_TESTS q
    ON s.SUBJECT = q.SUBJECT
WHERE q.LATEST_COLLECT_DT BETWEEN s.ADMISSION_TIMESTAMP
    AND DATEADD(HOUR, 48, s.ADMISSION_TIMESTAMP);