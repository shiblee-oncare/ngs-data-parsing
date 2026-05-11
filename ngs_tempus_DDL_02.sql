-- ── Table ──────────────────────────────────────────────────────────────────────
DROP TABLE IF EXISTS cust14.tempus_ngs_json_normalized_pre1;

CREATE TABLE cust14.tempus_ngs_json_normalized_pre1 (

    -- from profile_key column directly
    patient_id                          VARCHAR,

    -- from key column directly
    mapping_key                         VARCHAR,

    -- lab -> name
    lab_name                            VARCHAR,

    -- order -> test -> name | description
    test_name                           VARCHAR,

    -- order -> test -> code
    test_code                           VARCHAR,

    -- integer extracted from order -> test -> description
    genes_tested                        INTEGER,

    -- specimens->0->diagnosis->originPathLabDiagnosis, fallback sp1, fallback patient->diagnosis
    primary_tumor_site                  VARCHAR,

    -- specimens->0 or 1->sampleSite or primarySampleSite
    specimen_site                       VARCHAR,

    -- 'Yes' if normalSampleSite present on sp0 or sp1
    paired_normal                       VARCHAR,

    -- value of normalSampleSite when paired_normal = 'Yes'
    normal_sample_type                  VARCHAR,

    -- same fallback chain as primary_tumor_site
    diagnosis                           VARCHAR,

    -- specimens->0(or 1)->diagnosis->tempusIcd10Code
    diagnosis_code                      VARCHAR,

    -- 'ICD10' when diagnosis_code is present, else NULL
    diagnosis_code_system               VARCHAR,

    -- patient->diagnosisDate
    diagnosis_date                      DATE,

    -- always NULL for now
    histology_morphology                VARCHAR,

    -- specimens->0(or 1)->diagnosis->tempusIcdOCodeMorphology
    histology_morphology_code           VARCHAR,

    -- 'ICD-O-3' when histology_morphology_code is present, else NULL
    histology_morphology_code_system    VARCHAR,

    -- always NULL for now
    topography                          VARCHAR,

    -- specimens->0(or 1)->diagnosis->tempusIcdOCodeTopography
    topography_code                     VARCHAR,

    -- 'ICD-O' when topography_code is present, else NULL
    topography_codesystem               VARCHAR,

    -- always NULL for now
    tumor_stage                         VARCHAR,

    -- specimens->0->institutionData->tumorPercentage
    tumor_percentage                    NUMERIC,

    -- sampleType if present; else 'tissue'/primarySampleSite/sampleCategory per category
    specimen_type                       VARCHAR,

    -- specimens->0->collectionDate
    sample_collection_date              DATE,

    -- specimens->0->receiptDate
    sample_received_date                DATE,

    -- report->signoutDate, then report->workflow->signoutDate / signout_date
    report_date                         DATE
);


-- ── Insert (Batch 1) ───────────────────────────────────────────────────────────
-- Note: no CREATE FUNCTION needed. Case variations are handled inline with
-- COALESCE, trying the known capitalizations Tempus uses in its JSON output.
-- The generic unicode strip (\\u[0-9a-fA-F]{4}) is used here; the Python
-- script does a richer replacement that preserves meaning (alpha, beta, etc.).
INSERT INTO cust14.tempus_ngs_json_normalized_pre1
WITH cleaned AS (
    SELECT
        profile_key,
        key,
        regexp_replace(json_data::text, '\\u[0-9a-fA-F]{4}', '', 'g')::jsonb AS j
    FROM cust14.ngs_tempus_json_raw
    LIMIT 50000 OFFSET 0                                    -- batch 1
),
base AS (
    SELECT
        profile_key,
        key,
        j,
        j -> 'specimens' -> 0   AS sp0,
        j -> 'specimens' -> 1   AS sp1,
        -- patient block: try both common casings
        COALESCE(j -> 'patient', j -> 'Patient')            AS pt
    FROM cleaned
),
coded AS (
    -- Pre-compute the three coded fields so _system columns derive cleanly.
    -- Each field COALESCEs two known Tempus casings:
    --   tempusIcdOCode...  (capital O, confirmed in raw data)
    --   tempusIcd10Code    (for the ICD-10 field specifically)
    SELECT
        profile_key, key, j, sp0, sp1, pt,

        NULLIF(COALESCE(
            NULLIF(sp0 -> 'diagnosis' ->> 'tempusIcd10Code',  ''),
            NULLIF(sp0 -> 'diagnosis' ->> 'tempusicd10code',  ''),
            NULLIF(sp1 -> 'diagnosis' ->> 'tempusIcd10Code',  ''),
            NULLIF(sp1 -> 'diagnosis' ->> 'tempusicd10code',  '')
        ), '') AS diag_code,

        NULLIF(COALESCE(
            NULLIF(sp0 -> 'diagnosis' ->> 'tempusIcdOCodeMorphology',  ''),
            NULLIF(sp0 -> 'diagnosis' ->> 'tempusIcdoCodeMorphology',  ''),
            NULLIF(sp1 -> 'diagnosis' ->> 'tempusIcdOCodeMorphology',  ''),
            NULLIF(sp1 -> 'diagnosis' ->> 'tempusIcdoCodeMorphology',  '')
        ), '') AS morph_code,

        NULLIF(COALESCE(
            NULLIF(sp0 -> 'diagnosis' ->> 'tempusIcdOCodeTopography',  ''),
            NULLIF(sp0 -> 'diagnosis' ->> 'tempusIcdoCodeTopography',  ''),
            NULLIF(sp1 -> 'diagnosis' ->> 'tempusIcdOCodeTopography',  ''),
            NULLIF(sp1 -> 'diagnosis' ->> 'tempusIcdoCodeTopography',  '')
        ), '') AS topo_code

    FROM base
)
SELECT
    -- patient_id
    profile_key,

    -- mapping_key
    key,

    -- lab_name: try multiple known casings of the lab block key
    NULLIF(COALESCE(
        j -> 'lab' ->> 'name',
        j -> 'Lab' ->> 'name',
        j -> 'lab' ->> 'Name'
    ), ''),

    -- test_name: name | description
    NULLIF(CONCAT_WS(' | ',
        NULLIF(COALESCE(j -> 'order' -> 'test' ->> 'name',        j -> 'order' -> 'test' ->> 'Name'),        ''),
        NULLIF(COALESCE(j -> 'order' -> 'test' ->> 'description', j -> 'order' -> 'test' ->> 'Description'), '')
    ), ''),

    -- test_code
    NULLIF(COALESCE(
        j -> 'order' -> 'test' ->> 'code',
        j -> 'order' -> 'test' ->> 'Code'
    ), ''),

    -- genes_tested: "N gene(s)" preferred; standalone number fallback
    COALESCE(
        (regexp_match(
            j -> 'order' -> 'test' ->> 'description',
            '(\d+)\s+genes?', 'i'
        ))[1]::INTEGER,
        (regexp_match(
            j -> 'order' -> 'test' ->> 'description',
            '\m(\d+)\M'
        ))[1]::INTEGER
    ),

    -- primary_tumor_site
    NULLIF(COALESCE(
        NULLIF(sp0 -> 'diagnosis' ->> 'originPathLabDiagnosis', ''),
        NULLIF(sp0 -> 'diagnosis' ->> 'originpathLabDiagnosis', ''),
        NULLIF(sp1 -> 'diagnosis' ->> 'originPathLabDiagnosis', ''),
        NULLIF(sp1 -> 'diagnosis' ->> 'originpathLabDiagnosis', ''),
        NULLIF(pt  ->> 'diagnosis', ''),
        NULLIF(pt  ->> 'Diagnosis', '')
    ), ''),

    -- specimen_site
    NULLIF(COALESCE(
        NULLIF(sp0 ->> 'sampleSite',        ''),
        NULLIF(sp0 ->> 'samplesite',        ''),
        NULLIF(sp0 ->> 'primarySampleSite', ''),
        NULLIF(sp0 ->> 'primarysamplesite', ''),
        NULLIF(sp1 ->> 'sampleSite',        ''),
        NULLIF(sp1 ->> 'samplesite',        ''),
        NULLIF(sp1 ->> 'primarySampleSite', ''),
        NULLIF(sp1 ->> 'primarysamplesite', '')
    ), ''),

    -- paired_normal
    CASE
        WHEN NULLIF(COALESCE(sp0 ->> 'normalSampleSite', sp0 ->> 'normalsamplesite'), '') IS NOT NULL THEN 'Yes'
        WHEN NULLIF(COALESCE(sp1 ->> 'normalSampleSite', sp1 ->> 'normalsamplesite'), '') IS NOT NULL THEN 'Yes'
        ELSE 'No'
    END,

    -- normal_sample_type
    NULLIF(COALESCE(
        NULLIF(sp0 ->> 'normalSampleSite', ''),
        NULLIF(sp0 ->> 'normalsamplesite', ''),
        NULLIF(sp1 ->> 'normalSampleSite', ''),
        NULLIF(sp1 ->> 'normalsamplesite', '')
    ), ''),

    -- diagnosis (same chain as primary_tumor_site)
    NULLIF(COALESCE(
        NULLIF(sp0 -> 'diagnosis' ->> 'originPathLabDiagnosis', ''),
        NULLIF(sp0 -> 'diagnosis' ->> 'originpathLabDiagnosis', ''),
        NULLIF(sp1 -> 'diagnosis' ->> 'originPathLabDiagnosis', ''),
        NULLIF(sp1 -> 'diagnosis' ->> 'originpathLabDiagnosis', ''),
        NULLIF(pt  ->> 'diagnosis', ''),
        NULLIF(pt  ->> 'Diagnosis', '')
    ), ''),

    -- diagnosis_code
    diag_code,

    -- diagnosis_code_system
    CASE WHEN diag_code IS NOT NULL THEN 'ICD10' ELSE NULL END,

    -- diagnosis_date
    CASE
        WHEN NULLIF(COALESCE(pt ->> 'diagnosisDate', pt ->> 'diagnosisdate'), '') IS NULL
            THEN NULL
        WHEN COALESCE(pt ->> 'diagnosisDate', pt ->> 'diagnosisdate') ~ '^\d{4}-\d{2}-\d{2}$'
            THEN COALESCE(pt ->> 'diagnosisDate', pt ->> 'diagnosisdate')::DATE
        WHEN COALESCE(pt ->> 'diagnosisDate', pt ->> 'diagnosisdate') ~ '^\d{2}/\d{2}/\d{4}$'
            THEN TO_DATE(COALESCE(pt ->> 'diagnosisDate', pt ->> 'diagnosisdate'), 'MM/DD/YYYY')
        WHEN COALESCE(pt ->> 'diagnosisDate', pt ->> 'diagnosisdate') ~ '^\d{2}/\d{4}$'
            THEN TO_DATE('01/' || COALESCE(pt ->> 'diagnosisDate', pt ->> 'diagnosisdate'), 'DD/MM/YYYY')
        WHEN COALESCE(pt ->> 'diagnosisDate', pt ->> 'diagnosisdate') ~ '^\d{2}-\d{2}-\d{4}$'
            THEN TO_DATE(COALESCE(pt ->> 'diagnosisDate', pt ->> 'diagnosisdate'), 'MM-DD-YYYY')
        ELSE NULL
    END,

    -- histology_morphology (placeholder)
    NULL::VARCHAR,

    -- histology_morphology_code
    morph_code,

    -- histology_morphology_code_system
    CASE WHEN morph_code IS NOT NULL THEN 'ICD-O-3' ELSE NULL END,

    -- topography (placeholder)
    NULL::VARCHAR,

    -- topography_code
    topo_code,

    -- topography_codesystem
    CASE WHEN topo_code IS NOT NULL THEN 'ICD-O' ELSE NULL END,

    -- tumor_stage (placeholder)
    NULL::VARCHAR,

    -- tumor_percentage
    NULLIF(COALESCE(
        sp0 -> 'institutionData' ->> 'tumorPercentage',
        sp0 -> 'institutiondata' ->> 'tumorPercentage',
        sp0 -> 'institutionData' ->> 'tumorpercentage'
    ), '')::NUMERIC,

    -- specimen_type: sampleType > 'tissue' (tumor) > primarySampleSite (heme) > sampleCategory
    CASE
        WHEN NULLIF(COALESCE(sp0 ->> 'sampleType', sp0 ->> 'sampletype'), '') IS NOT NULL
            THEN COALESCE(sp0 ->> 'sampleType', sp0 ->> 'sampletype')
        WHEN LOWER(NULLIF(COALESCE(sp0 ->> 'sampleCategory', sp0 ->> 'samplecategory'), '')) = 'tumor'
            THEN 'tissue'
        WHEN LOWER(NULLIF(COALESCE(sp0 ->> 'sampleCategory', sp0 ->> 'samplecategory'), '')) = 'heme'
            THEN NULLIF(COALESCE(
                NULLIF(sp0 ->> 'primarySampleSite', ''),
                NULLIF(sp0 ->> 'primarysamplesite', ''),
                NULLIF(sp0 ->> 'sampleSite',        ''),
                NULLIF(sp0 ->> 'samplesite',        '')
            ), '')
        ELSE NULLIF(COALESCE(sp0 ->> 'sampleCategory', sp0 ->> 'samplecategory'), '')
    END,

    -- sample_collection_date
    CASE
        WHEN NULLIF(COALESCE(sp0 ->> 'collectionDate', sp0 ->> 'collectiondate'), '') IS NULL
            THEN NULL
        WHEN COALESCE(sp0 ->> 'collectionDate', sp0 ->> 'collectiondate') ~ '^\d{4}-\d{2}-\d{2}$'
            THEN COALESCE(sp0 ->> 'collectionDate', sp0 ->> 'collectiondate')::DATE
        WHEN COALESCE(sp0 ->> 'collectionDate', sp0 ->> 'collectiondate') ~ '^\d{2}/\d{2}/\d{4}$'
            THEN TO_DATE(COALESCE(sp0 ->> 'collectionDate', sp0 ->> 'collectiondate'), 'MM/DD/YYYY')
        WHEN COALESCE(sp0 ->> 'collectionDate', sp0 ->> 'collectiondate') ~ '^\d{2}/\d{4}$'
            THEN TO_DATE('01/' || COALESCE(sp0 ->> 'collectionDate', sp0 ->> 'collectiondate'), 'DD/MM/YYYY')
        WHEN COALESCE(sp0 ->> 'collectionDate', sp0 ->> 'collectiondate') ~ '^\d{2}-\d{2}-\d{4}$'
            THEN TO_DATE(COALESCE(sp0 ->> 'collectionDate', sp0 ->> 'collectiondate'), 'MM-DD-YYYY')
        ELSE NULL
    END,

    -- sample_received_date
    CASE
        WHEN NULLIF(COALESCE(sp0 ->> 'receiptDate', sp0 ->> 'receiptdate'), '') IS NULL
            THEN NULL
        WHEN COALESCE(sp0 ->> 'receiptDate', sp0 ->> 'receiptdate') ~ '^\d{4}-\d{2}-\d{2}$'
            THEN COALESCE(sp0 ->> 'receiptDate', sp0 ->> 'receiptdate')::DATE
        WHEN COALESCE(sp0 ->> 'receiptDate', sp0 ->> 'receiptdate') ~ '^\d{2}/\d{2}/\d{4}$'
            THEN TO_DATE(COALESCE(sp0 ->> 'receiptDate', sp0 ->> 'receiptdate'), 'MM/DD/YYYY')
        WHEN COALESCE(sp0 ->> 'receiptDate', sp0 ->> 'receiptdate') ~ '^\d{2}/\d{4}$'
            THEN TO_DATE('01/' || COALESCE(sp0 ->> 'receiptDate', sp0 ->> 'receiptdate'), 'DD/MM/YYYY')
        WHEN COALESCE(sp0 ->> 'receiptDate', sp0 ->> 'receiptdate') ~ '^\d{2}-\d{2}-\d{4}$'
            THEN TO_DATE(COALESCE(sp0 ->> 'receiptDate', sp0 ->> 'receiptdate'), 'MM-DD-YYYY')
        ELSE NULL
    END,

    -- report_date: report->signoutDate > report->workflow->signoutDate > report->workflow->signout_date
    CASE
        WHEN NULLIF(COALESCE(j -> 'report' ->> 'signoutDate', j -> 'report' ->> 'signoutdate'), '') IS NOT NULL
            THEN CASE
                WHEN COALESCE(j -> 'report' ->> 'signoutDate', j -> 'report' ->> 'signoutdate') ~ '^\d{4}-\d{2}-\d{2}$'
                    THEN COALESCE(j -> 'report' ->> 'signoutDate', j -> 'report' ->> 'signoutdate')::DATE
                WHEN COALESCE(j -> 'report' ->> 'signoutDate', j -> 'report' ->> 'signoutdate') ~ '^\d{2}/\d{2}/\d{4}$'
                    THEN TO_DATE(COALESCE(j -> 'report' ->> 'signoutDate', j -> 'report' ->> 'signoutdate'), 'MM/DD/YYYY')
                ELSE NULL
            END
        WHEN NULLIF(COALESCE(
                j -> 'report' -> 'workflow' ->> 'signoutDate',
                j -> 'report' -> 'workflow' ->> 'signoutdate'
             ), '') IS NOT NULL
            THEN CASE
                WHEN COALESCE(j -> 'report' -> 'workflow' ->> 'signoutDate', j -> 'report' -> 'workflow' ->> 'signoutdate') ~ '^\d{4}-\d{2}-\d{2}$'
                    THEN COALESCE(j -> 'report' -> 'workflow' ->> 'signoutDate', j -> 'report' -> 'workflow' ->> 'signoutdate')::DATE
                WHEN COALESCE(j -> 'report' -> 'workflow' ->> 'signoutDate', j -> 'report' -> 'workflow' ->> 'signoutdate') ~ '^\d{2}/\d{2}/\d{4}$'
                    THEN TO_DATE(COALESCE(j -> 'report' -> 'workflow' ->> 'signoutDate', j -> 'report' -> 'workflow' ->> 'signoutdate'), 'MM/DD/YYYY')
                ELSE NULL
            END
        WHEN NULLIF(j -> 'report' -> 'workflow' ->> 'signout_date', '') IS NOT NULL
            THEN CASE
                WHEN j -> 'report' -> 'workflow' ->> 'signout_date' ~ '^\d{4}-\d{2}-\d{2}$'
                    THEN (j -> 'report' -> 'workflow' ->> 'signout_date')::DATE
                WHEN j -> 'report' -> 'workflow' ->> 'signout_date' ~ '^\d{2}/\d{2}/\d{4}$'
                    THEN TO_DATE(j -> 'report' -> 'workflow' ->> 'signout_date', 'MM/DD/YYYY')
                ELSE NULL
            END
        ELSE NULL
    END

FROM coded;


-- ── Validation queries ─────────────────────────────────────────────────────────
SELECT current_database() AS database_name, current_schema() AS current_schema, current_user;

SELECT * FROM cust14.tempus_ngs_json_normalized_pre1 LIMIT 100;

-- Spot-check NULL counts across key columns
SELECT
    COUNT(*)                                                        AS total,
    COUNT(*) FILTER (WHERE lab_name                  IS NULL)      AS null_lab_name,
    COUNT(*) FILTER (WHERE test_name                 IS NULL)      AS null_test_name,
    COUNT(*) FILTER (WHERE test_code                 IS NULL)      AS null_test_code,
    COUNT(*) FILTER (WHERE diagnosis_code            IS NULL)      AS null_diag_code,
    COUNT(*) FILTER (WHERE histology_morphology_code IS NULL)      AS null_morph_code,
    COUNT(*) FILTER (WHERE topography_code           IS NULL)      AS null_topo_code,
    COUNT(*) FILTER (WHERE report_date               IS NULL)      AS null_report_date
FROM cust14.tempus_ngs_json_normalized_pre1;

-- Rows where report_date is still NULL (investigate source JSON)
SELECT *
FROM cust14.ngs_tempus_json_raw
WHERE profile_key::text IN (
    SELECT DISTINCT patient_id
    FROM cust14.tempus_ngs_json_normalized_pre1
    WHERE report_date IS NULL
)
LIMIT 100;
