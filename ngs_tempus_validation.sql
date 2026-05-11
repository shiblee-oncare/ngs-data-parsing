-- ══════════════════════════════════════════════════════════════════════════════
-- Validation queries for all 11 improvements to tempus_ngs_json_normalized_pre1
-- Run each block independently or all at once.
-- ══════════════════════════════════════════════════════════════════════════════
select * from cust14.tempus_ngs_json_normalized_pre1 limit 100; 
TRUNCATE TABLE cust14.tempus_ngs_json_normalized_pre1;

select *  
FROM cust14.ngs_tempus_json_raw
where profile_key = '4658594'
and ( key = '108924' or key = '27407');

--report_date:
-- 1. All direct keys under report
WITH cleaned AS (
    SELECT profile_key,
           regexp_replace(json_data::text, '\\u[0-9a-fA-F]{4}', '', 'g')::json AS j
    FROM cust14.ngs_tempus_json_raw
    WHERE profile_key IS NOT NULL
    LIMIT 50000
)
SELECT DISTINCT r_key, COUNT(*) AS n
FROM cleaned, json_object_keys(j -> 'report') AS r_key
GROUP BY r_key
ORDER BY n DESC;

-- 2. Is workflow an object or array?
WITH cleaned AS (
    SELECT profile_key,
           regexp_replace(json_data::text, '\\u[0-9a-fA-F]{4}', '', 'g')::json AS j
    FROM cust14.ngs_tempus_json_raw
    WHERE profile_key IS NOT NULL
    LIMIT 50000
)
SELECT json_typeof(j -> 'report' -> 'workflow') AS workflow_type, COUNT(*) AS n
FROM cleaned
GROUP BY workflow_type;

-- 3. All keys under report.workflow
WITH cleaned AS (
    SELECT profile_key,
           regexp_replace(json_data::text, '\\u[0-9a-fA-F]{4}', '', 'g')::json AS j
    FROM cust14.ngs_tempus_json_raw
    WHERE profile_key IS NOT NULL
    LIMIT 50000
)
SELECT DISTINCT wf_key, COUNT(*) AS n
FROM cleaned, json_object_keys(j -> 'report' -> 'workflow') AS wf_key
WHERE json_typeof(j -> 'report' -> 'workflow') = 'object'
GROUP BY wf_key
ORDER BY n DESC;




-- Check 1: Are null bytes actually in the stored values?
SELECT
    lab_name,
    length(lab_name)                      AS stored_len,
    length(replace(lab_name, chr(0), '')) AS len_without_nulls
FROM cust14.tempus_ngs_json_normalized_pre1
WHERE lab_name IS NOT NULL
LIMIT 5;

-- Check 2: What does the raw source JSON look like for the same row?
SELECT
    profile_key,
    length(json_data::text)                                     AS raw_json_len,
    left(json_data::text, 100)                                  AS first_100_chars,
    octet_length(json_data::text)                               AS raw_byte_len
FROM cust14.ngs_tempus_json_raw
WHERE profile_key IS NOT NULL
LIMIT 3;

SELECT replace(lab_name, ' ', '[SPACE]')
FROM cust14.tempus_ngs_json_normalized_pre1
WHERE lab_name IS NOT NULL
LIMIT 5;

-- ── Overall row count ─────────────────────────────────────────────────────────
SELECT COUNT(*) AS total_rows
FROM cust14.tempus_ngs_json_normalized_pre1;


-- ══════════════════════════════════════════════════════════════════════════════
-- #1  Case-insensitive key lookup
--     Proxy check: fields that depended on correct casing should now be
--     populated. Low NULL rates on lab_name, diagnosis, and morphology confirm
--     that mixed-case JSON keys (Lab, sampleCategory, tempusIcdOCode...) are
--     being found.
-- ══════════════════════════════════════════════════════════════════════════════
SELECT
    COUNT(*)                                                    AS total,
    COUNT(*) FILTER (WHERE lab_name                  IS NULL)  AS null_lab_name,
    COUNT(*) FILTER (WHERE diagnosis                 IS NULL)  AS null_diagnosis,
    COUNT(*) FILTER (WHERE diagnosis_code            IS NULL)  AS null_diagnosis_code,
    COUNT(*) FILTER (WHERE histology_morphology_code IS NULL)  AS null_morph_code,
    COUNT(*) FILTER (WHERE specimen_type             IS NULL)  AS null_specimen_type,
    ROUND(100.0 * COUNT(*) FILTER (WHERE lab_name IS NULL) / COUNT(*), 1)
                                                               AS pct_null_lab_name
FROM cust14.tempus_ngs_json_normalized_pre1;


-- ══════════════════════════════════════════════════════════════════════════════
-- #2  test_code — new column, separate from test_name
-- ══════════════════════════════════════════════════════════════════════════════
-- Counts and sample values
SELECT
    COUNT(*)                                                   AS total,
    COUNT(*) FILTER (WHERE test_code  IS NOT NULL)             AS has_test_code,
    COUNT(*) FILTER (WHERE test_code  IS NULL)                 AS null_test_code,
    COUNT(*) FILTER (WHERE test_name  IS NULL)                 AS null_test_name,
    COUNT(*) FILTER (WHERE test_name  IS NULL AND test_code IS NOT NULL)
                                                               AS test_name_null_but_code_present
FROM cust14.tempus_ngs_json_normalized_pre1;

-- Distinct test codes
SELECT test_code, COUNT(*) AS n
FROM cust14.tempus_ngs_json_normalized_pre1
WHERE test_code IS NOT NULL
GROUP BY test_code
ORDER BY n DESC
LIMIT 20;


-- ══════════════════════════════════════════════════════════════════════════════
-- #3  genes_tested — standalone number, not from alphanumeric strings like SP142
-- ══════════════════════════════════════════════════════════════════════════════
-- Distribution of extracted values
SELECT genes_tested, COUNT(*) AS n
FROM cust14.tempus_ngs_json_normalized_pre1
WHERE genes_tested IS NOT NULL
GROUP BY genes_tested
ORDER BY n DESC
LIMIT 30;

-- Spot-check: verify test descriptions that should produce specific counts
SELECT test_name, genes_tested
FROM cust14.tempus_ngs_json_normalized_pre1
WHERE test_name ILIKE '%gene%'
   OR test_name ILIKE '%SP1%'   -- should NOT extract from clone names like SP142
LIMIT 20;

-- Any suspiciously small or large values
SELECT genes_tested, test_name
FROM cust14.tempus_ngs_json_normalized_pre1
WHERE genes_tested IS NOT NULL
  AND (genes_tested < 5 OR genes_tested > 1000)
LIMIT 20;


-- ══════════════════════════════════════════════════════════════════════════════
-- #4  lab_name — previously NULL for 2365 rows (casing issue)
-- ══════════════════════════════════════════════════════════════════════════════
SELECT lab_name, COUNT(*) AS n
FROM cust14.tempus_ngs_json_normalized_pre1
GROUP BY lab_name
ORDER BY n DESC;

-- Should be ≤ a handful of NULLs (ideally 0)
SELECT COUNT(*) AS null_lab_name_rows
FROM cust14.tempus_ngs_json_normalized_pre1
WHERE lab_name IS NULL;


-- ══════════════════════════════════════════════════════════════════════════════
-- #5  report_date — fallback chain: report->signoutDate,
--     report->workflow->signoutDate, report->workflow->signout_date
-- ══════════════════════════════════════════════════════════════════════════════
SELECT
    COUNT(*)                                                   AS total,
    COUNT(*) FILTER (WHERE report_date IS NULL)                AS null_report_date,
    MIN(report_date)                                           AS earliest,
    MAX(report_date)                                           AS latest
FROM cust14.tempus_ngs_json_normalized_pre1;

-- Show any remaining NULL report_dates for investigation
SELECT patient_id, mapping_key, test_name
FROM cust14.tempus_ngs_json_normalized_pre1
WHERE report_date IS NULL
LIMIT 20;


-- ══════════════════════════════════════════════════════════════════════════════
-- #6  histology_morphology_code — was not being captured (casing: IcdO vs Icdo)
-- ══════════════════════════════════════════════════════════════════════════════
SELECT
    COUNT(*)                                                          AS total,
    COUNT(*) FILTER (WHERE histology_morphology_code IS NOT NULL)     AS has_morph_code,
    COUNT(*) FILTER (WHERE histology_morphology_code IS NULL)         AS null_morph_code,
    ROUND(100.0 * COUNT(*) FILTER (WHERE histology_morphology_code IS NOT NULL)
          / COUNT(*), 1)                                              AS pct_populated
FROM cust14.tempus_ngs_json_normalized_pre1;

-- Sample values
SELECT histology_morphology_code, histology_morphology_code_system, COUNT(*) AS n
FROM cust14.tempus_ngs_json_normalized_pre1
WHERE histology_morphology_code IS NOT NULL
GROUP BY histology_morphology_code, histology_morphology_code_system
ORDER BY n DESC
LIMIT 20;


-- ══════════════════════════════════════════════════════════════════════════════
-- #7  New columns: topography (always NULL), topography_code, topography_codesystem
-- ══════════════════════════════════════════════════════════════════════════════
SELECT
    COUNT(*)                                                       AS total,
    COUNT(*) FILTER (WHERE topography          IS NOT NULL)        AS topography_populated,   -- should be 0
    COUNT(*) FILTER (WHERE topography_code     IS NOT NULL)        AS has_topo_code,
    COUNT(*) FILTER (WHERE topography_codesystem IS NOT NULL)      AS has_topo_system
FROM cust14.tempus_ngs_json_normalized_pre1;

-- topography_codesystem should only be 'ICD-O' (never 'ICD-O' without a code)
SELECT topography_codesystem, COUNT(*) AS n
FROM cust14.tempus_ngs_json_normalized_pre1
GROUP BY topography_codesystem
ORDER BY n DESC;

-- Sample topography codes
SELECT topography_code, topography_codesystem, COUNT(*) AS n
FROM cust14.tempus_ngs_json_normalized_pre1
WHERE topography_code IS NOT NULL
GROUP BY topography_code, topography_codesystem
ORDER BY n DESC
LIMIT 20;


-- ══════════════════════════════════════════════════════════════════════════════
-- #8  diagnosis_code_system — 'ICD10' only when diagnosis_code is present
-- ══════════════════════════════════════════════════════════════════════════════
SELECT diagnosis_code_system, COUNT(*) AS n
FROM cust14.tempus_ngs_json_normalized_pre1
GROUP BY diagnosis_code_system
ORDER BY n DESC;

-- Integrity: no row should have a system without a code, or a code without a system
SELECT
    COUNT(*) FILTER (WHERE diagnosis_code IS NOT NULL AND diagnosis_code_system IS NULL)
                                             AS code_without_system,   -- should be 0
    COUNT(*) FILTER (WHERE diagnosis_code IS NULL AND diagnosis_code_system IS NOT NULL)
                                             AS system_without_code    -- should be 0
FROM cust14.tempus_ngs_json_normalized_pre1;


-- ══════════════════════════════════════════════════════════════════════════════
-- #9  Code system populated only when its code is present (all three pairs)
-- ══════════════════════════════════════════════════════════════════════════════
SELECT
    -- diagnosis pair
    COUNT(*) FILTER (WHERE diagnosis_code IS NOT NULL AND diagnosis_code_system IS NULL)
                                                         AS diag_code_no_system,     -- 0
    COUNT(*) FILTER (WHERE diagnosis_code IS NULL AND diagnosis_code_system IS NOT NULL)
                                                         AS diag_system_no_code,     -- 0
    -- morphology pair
    COUNT(*) FILTER (WHERE histology_morphology_code IS NOT NULL AND histology_morphology_code_system IS NULL)
                                                         AS morph_code_no_system,    -- 0
    COUNT(*) FILTER (WHERE histology_morphology_code IS NULL AND histology_morphology_code_system IS NOT NULL)
                                                         AS morph_system_no_code,    -- 0
    -- topography pair
    COUNT(*) FILTER (WHERE topography_code IS NOT NULL AND topography_codesystem IS NULL)
                                                         AS topo_code_no_system,     -- 0
    COUNT(*) FILTER (WHERE topography_code IS NULL AND topography_codesystem IS NOT NULL)
                                                         AS topo_system_no_code      -- 0
FROM cust14.tempus_ngs_json_normalized_pre1;


-- ══════════════════════════════════════════════════════════════════════════════
-- #10  Diagnosis, diagnosis_code, morphology_code — casing fix + sp1 fallback
-- ══════════════════════════════════════════════════════════════════════════════
SELECT
    COUNT(*)                                                         AS total,
    COUNT(*) FILTER (WHERE diagnosis           IS NOT NULL)          AS has_diagnosis,
    COUNT(*) FILTER (WHERE diagnosis_code      IS NOT NULL)          AS has_diag_code,
    COUNT(*) FILTER (WHERE histology_morphology_code IS NOT NULL)    AS has_morph_code,
    -- rows where diagnosis came from patient-level fallback
    COUNT(*) FILTER (WHERE primary_tumor_site IS NOT NULL)           AS has_primary_tumor_site
FROM cust14.tempus_ngs_json_normalized_pre1;

-- Sample rows to visually confirm diagnosis fields are populating
SELECT patient_id, diagnosis, diagnosis_code, diagnosis_code_system,
       histology_morphology_code, histology_morphology_code_system
FROM cust14.tempus_ngs_json_normalized_pre1
WHERE diagnosis_code IS NOT NULL
LIMIT 20;


-- ══════════════════════════════════════════════════════════════════════════════
-- #11  specimen_type — sampleType first, then tissue/site/category
-- ══════════════════════════════════════════════════════════════════════════════
-- Distribution of all specimen_type values
SELECT specimen_type, COUNT(*) AS n
FROM cust14.tempus_ngs_json_normalized_pre1
GROUP BY specimen_type
ORDER BY n DESC;

-- Confirm 'tissue' is the dominant value for tumor samples
SELECT
    COUNT(*) FILTER (WHERE specimen_type = 'tissue')              AS tissue_count,
    COUNT(*) FILTER (WHERE specimen_type IS NULL)                 AS null_specimen_type,
    COUNT(*) FILTER (WHERE specimen_type NOT IN ('tissue') AND specimen_type IS NOT NULL)
                                                                  AS other_types
FROM cust14.tempus_ngs_json_normalized_pre1;


-- ══════════════════════════════════════════════════════════════════════════════
-- Full NULL summary — one row per column
-- ══════════════════════════════════════════════════════════════════════════════
SELECT
    COUNT(*)                                                                    AS total_rows,
    COUNT(*) FILTER (WHERE lab_name                      IS NULL)               AS null_lab_name,
    COUNT(*) FILTER (WHERE test_name                     IS NULL)               AS null_test_name,
    COUNT(*) FILTER (WHERE test_code                     IS NULL)               AS null_test_code,
    COUNT(*) FILTER (WHERE genes_tested                  IS NULL)               AS null_genes_tested,
    COUNT(*) FILTER (WHERE primary_tumor_site            IS NULL)               AS null_primary_tumor_site,
    COUNT(*) FILTER (WHERE specimen_site                 IS NULL)               AS null_specimen_site,
    COUNT(*) FILTER (WHERE diagnosis                     IS NULL)               AS null_diagnosis,
    COUNT(*) FILTER (WHERE diagnosis_code                IS NULL)               AS null_diagnosis_code,
    COUNT(*) FILTER (WHERE diagnosis_code_system         IS NULL)               AS null_diagnosis_code_system,
    COUNT(*) FILTER (WHERE diagnosis_date                IS NULL)               AS null_diagnosis_date,
    COUNT(*) FILTER (WHERE histology_morphology_code     IS NULL)               AS null_morph_code,
    COUNT(*) FILTER (WHERE histology_morphology_code_system IS NULL)            AS null_morph_system,
    COUNT(*) FILTER (WHERE topography_code               IS NULL)               AS null_topo_code,
    COUNT(*) FILTER (WHERE topography_codesystem         IS NULL)               AS null_topo_system,
    COUNT(*) FILTER (WHERE tumor_percentage              IS NULL)               AS null_tumor_pct,
    COUNT(*) FILTER (WHERE specimen_type                 IS NULL)               AS null_specimen_type,
    COUNT(*) FILTER (WHERE sample_collection_date        IS NULL)               AS null_collection_date,
    COUNT(*) FILTER (WHERE sample_received_date          IS NULL)               AS null_received_date,
    COUNT(*) FILTER (WHERE report_date                   IS NULL)               AS null_report_date
FROM cust14.tempus_ngs_json_normalized_pre1;
