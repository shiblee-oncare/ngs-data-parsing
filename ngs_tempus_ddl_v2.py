import os
import json
import re
import psycopg2
from psycopg2.extras import execute_values
from dotenv import load_dotenv
from dateutil import parser as dateparser

load_dotenv()

# ── Config ────────────────────────────────────────────────────
DB_CONFIG = {
    "host":     os.getenv("DB_HOST"),
    "port":     int(os.getenv("DB_PORT", 5432)),
    "dbname":   os.getenv("DB_NAME"),
    "user":     os.getenv("DB_USER"),
    "password": os.getenv("DB_PASSWORD"),
    "options":  "-c search_path=cust14,public",
}

SOURCE_TABLE = "cust14.ngs_tempus_json_raw"
TARGET_TABLE = "cust14.tempus_ngs_json_normalized_pre1"
BATCH_SIZE   = 5000

# ── Unicode cleaning map ──────────────────────────────────────
UNICODE_MAP = {
    '‑': '-',    'α': 'alpha', '’': "'",   '≥': '>=',
    '®': '(R)',  ' ': ' ',     '−': '-',   'ü': 'ue',
    '™': '(TM)', '²': '2',     '–': '-',   'µ': 'micro',
    'é': 'e',    '◦': '-',     '℠': '(SM)','­': '',
    'ï': 'i',    'ã': 'a',     'ö': 'oe',  'β': 'beta',
    '′': "'",    'μ': 'mu',    '': ' ',   'κ': 'kappa',
    'ñ': 'n',    '±': '+/-',
}

# ── Helper functions ──────────────────────────────────────────

def lower_keys(obj):
    """Recursively lowercase all dict keys so all JSON access is case-insensitive."""
    if isinstance(obj, dict):
        return {k.lower(): lower_keys(v) for k, v in obj.items()}
    elif isinstance(obj, list):
        return [lower_keys(item) for item in obj]
    return obj

def clean_unicode(text):
    """
    Multi-pass cleaning (applied to extracted string VALUES, not raw JSON):
    Pass 1 & 2: normalize known unicode chars (including \\xa0 non-breaking space
                → regular space) so the UTF-32 detector below works reliably.
    Pass 3: strip raw null bytes (\\x00).
    Pass 4: decode UTF-32-BE null-as-space artifact — LATIN1 stores the 3 null
            bytes before each char as \\xa0 (non-breaking space), giving
            "\\xa0\\xa0\\xa0T\\xa0\\xa0\\xa0e" which after Pass 1 becomes
            "   T   e". Fix: take every 4th character starting at position 3.
    Pass 5: strip anything still outside Latin-1 range.
    """
    if not text:
        return text
    # Pass 1 & 2: normalize unicode chars first — this converts \xa0 (non-breaking
    # space) and other space-variants to regular spaces so the UTF-32 check below
    # works regardless of which space character was used as the null-byte placeholder.
    for unicode_char, replacement in UNICODE_MAP.items():
        text = text.replace(unicode_char, replacement)
        escaped = unicode_char.encode('unicode_escape').decode('ascii')
        text = text.replace(escaped, replacement)
    text = text.replace('\x00', '')
    # Pass 3: decode UTF-32-BE null-as-space artifact — after normalization above,
    # any space-variant is now chr(32), so the pattern "   X   X   X" is detectable.
    if len(text) >= 4 and text[:3] == '   ' and text[3] != ' ':
        text = text[3::4].rstrip()
    # Pass 4: strip anything still outside Latin-1 range.
    text = text.encode('latin-1', errors='ignore').decode('latin-1')
    return text

def clean_value(value):
    if value is None:
        return None
    return clean_unicode(str(value))

def safe_date(value):
    if not value:
        return None
    s = clean_unicode(str(value)).strip()
    if not s:
        return None
    try:
        return dateparser.parse(s, default=None).date()
    except Exception:
        return None

def extract_genes_tested(description):
    """Extract gene count only when explicitly stated as 'N gene(s)' (e.g. '105 genes')."""
    if not description:
        return None
    match = re.search(r'\b(\d+)\s+genes?\b', description, re.IGNORECASE)
    return int(match.group(1)) if match else None

def safe_get(obj, *keys):
    """Safely traverse nested dict/list; returns None if any key is missing."""
    for key in keys:
        if obj is None:
            return None
        if isinstance(key, int):
            obj = obj[key] if isinstance(obj, list) and len(obj) > key else None
        else:
            obj = obj.get(key) if isinstance(obj, dict) else None
    return obj

def coalesce(*values):
    """Return first non-null, non-empty value."""
    for v in values:
        if v is not None and str(v).strip() != '':
            return v
    return None

def parse_specimen_type(sp0):
    """
    Priority:
      1. sampleType if present.
      2. 'tissue'          if sampleCategory = 'tumor'.
      3. primarySampleSite if sampleCategory = 'heme'.
      4. sampleCategory    otherwise.
    """
    if not sp0:
        return None
    sample_type = sp0.get('sampletype')
    if sample_type and str(sample_type).strip():
        return str(sample_type).strip()
    category = (sp0.get('samplecategory') or '').lower().strip()
    if category == 'tumor':
        return 'tissue'
    elif category == 'heme':
        return coalesce(sp0.get('primarysamplesite'), sp0.get('samplesite'))
    else:
        return sp0.get('samplecategory') or None

# ── Row builder ───────────────────────────────────────────────

def build_row(profile_key, key, j):
    """
    All key lookups use lowercase (keys are normalized by lower_keys() before
    this function is called), so casing in the source JSON is irrelevant.

    Column order must match the INSERT statement in main().
    """
    sp0           = safe_get(j, 'specimens', 0)
    sp1           = safe_get(j, 'specimens', 1)
    pt            = j.get('patient') or {}
    description   = clean_value(safe_get(j, 'order', 'test', 'description'))
    test_name_val = ' | '.join(filter(None, [
        clean_value(safe_get(j, 'order', 'test', 'name')),
        description,
    ])) or None

    # Pre-compute coded fields so code_system can derive from them cleanly
    diag_code  = clean_value(coalesce(
        safe_get(sp0, 'diagnosis', 'tempusicd10code'),
        safe_get(sp1, 'diagnosis', 'tempusicd10code'),
    ))
    morph_code = clean_value(coalesce(
        safe_get(sp0, 'diagnosis', 'tempusicdocodemorphology'),
        safe_get(sp1, 'diagnosis', 'tempusicdocodemorphology'),
    ))
    topo_code  = clean_value(coalesce(
        safe_get(sp0, 'diagnosis', 'tempusicdocodetopography'),
        safe_get(sp1, 'diagnosis', 'tempusicdocodetopography'),
    ))

    return (
        clean_value(profile_key),                                           # patient_id
        clean_value(key),                                                   # mapping_key
        clean_value(safe_get(j, 'lab', 'name')),                            # lab_name
        test_name_val,                                                       # test_name
        clean_value(safe_get(j, 'order', 'test', 'code')),                  # test_code
        extract_genes_tested(description),                                  # genes_tested
        clean_value(coalesce(                                               # primary_tumor_site
            safe_get(sp0, 'diagnosis', 'originpathlabdiagnosis'),
            safe_get(sp1, 'diagnosis', 'originpathlabdiagnosis'),
            pt.get('diagnosis'),
        )),
        clean_value(coalesce(                                               # specimen_site
            safe_get(sp0, 'samplesite'),
            safe_get(sp0, 'primarysamplesite'),
            safe_get(sp1, 'samplesite'),
            safe_get(sp1, 'primarysamplesite'),
        )),
        'Yes' if coalesce(                                                  # paired_normal
            safe_get(sp0, 'normalsamplesite'),
            safe_get(sp1, 'normalsamplesite'),
        ) else 'No',
        clean_value(coalesce(                                               # normal_sample_type
            safe_get(sp0, 'normalsamplesite'),
            safe_get(sp1, 'normalsamplesite'),
        )),
        clean_value(coalesce(                                               # diagnosis
            safe_get(sp0, 'diagnosis', 'originpathlabdiagnosis'),
            safe_get(sp1, 'diagnosis', 'originpathlabdiagnosis'),
            pt.get('diagnosis'),
        )),
        diag_code,                                                          # diagnosis_code
        'ICD10' if diag_code else None,                                     # diagnosis_code_system
        safe_date(pt.get('diagnosisdate')),                                 # diagnosis_date
        None,                                                               # histology_morphology (placeholder)
        morph_code,                                                         # histology_morphology_code
        'ICD-O-3' if morph_code else None,                                  # histology_morphology_code_system
        None,                                                               # topography (placeholder)
        topo_code,                                                          # topography_code
        'ICD-O' if topo_code else None,                                     # topography_codesystem
        None,                                                               # tumor_stage (placeholder)
        safe_get(sp0, 'institutiondata', 'tumorpercentage'),                # tumor_percentage
        clean_value(parse_specimen_type(sp0)),                              # specimen_type
        safe_date(safe_get(sp0, 'collectiondate')),                         # sample_collection_date
        safe_date(safe_get(sp0, 'receiptdate')),                            # sample_received_date
        safe_date(coalesce(                                                 # report_date
            safe_get(j, 'report', 'signoutdate'),
            safe_get(j, 'report', 'signout_date'),
        )),
    )

# ── Main ──────────────────────────────────────────────────────

def main():
    conn = psycopg2.connect(**DB_CONFIG)
    conn.set_client_encoding('LATIN1')
    cur = conn.cursor()

    cur.execute(f"TRUNCATE TABLE {TARGET_TABLE};")
    conn.commit()
    print("Target table truncated.")

    offset         = 0
    total_inserted = 0
    problem_rows   = []

    while True:
        cur.execute(f"""
            SELECT profile_key, key, json_data::text
            FROM {SOURCE_TABLE}
            WHERE profile_key IS NOT NULL
            ORDER BY profile_key
            LIMIT %s OFFSET %s
        """, (BATCH_SIZE, offset))

        rows = cur.fetchall()
        if not rows:
            print("No more rows to process.")
            break

        batch = []
        for profile_key, key, json_text in rows:
            try:
                j = lower_keys(json.loads(json_text))
                batch.append(build_row(profile_key, key, j))
            except Exception as e:
                problem_rows.append({"profile_key": profile_key, "error": str(e)})

        if batch:
            execute_values(cur, f"""
                INSERT INTO {TARGET_TABLE} (
                    patient_id, mapping_key, lab_name, test_name,
                    test_code, genes_tested, primary_tumor_site, specimen_site,
                    paired_normal, normal_sample_type, diagnosis,
                    diagnosis_code, diagnosis_code_system, diagnosis_date,
                    histology_morphology, histology_morphology_code,
                    histology_morphology_code_system,
                    topography, topography_code, topography_codesystem,
                    tumor_stage, tumor_percentage, specimen_type,
                    sample_collection_date, sample_received_date, report_date
                ) VALUES %s
            """, batch)
            conn.commit()
            total_inserted += len(batch)
            print(f"Inserted {total_inserted} rows so far...")

        offset += BATCH_SIZE

    print(f"\nDone. Total inserted : {total_inserted}")
    print(f"Problem rows skipped : {len(problem_rows)}")
    if problem_rows:
        print("\nProblem rows:")
        for r in problem_rows:
            print(f"  profile_key={r['profile_key']} → {r['error']}")

    cur.close()
    conn.close()


if __name__ == "__main__":
    main()
