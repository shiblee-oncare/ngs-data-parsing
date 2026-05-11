# NGS Data Parsing for Tempus

This project processes Next-Generation Sequencing (NGS) data from Tempus, normalizing JSON data stored in a PostgreSQL database into a structured table for analysis.

## Files Overview

### Python Script
- **`ngs_tempus_ddl_v2.py`**: Main Python script that reads raw JSON data from `cust14.ngs_tempus_json_raw`, processes and normalizes it, and inserts the cleaned data into `cust14.tempus_ngs_json_normalized_pre1`.

### SQL Scripts
- **`ngs_tempus_DDL_02.sql`**: Contains the DDL (Data Definition Language) to create the target table `cust14.tempus_ngs_json_normalized_pre1` and an initial batch insert query as an alternative to the Python processing.
- **`ngs_tempus_validation.sql`**: Validation queries to inspect the JSON structure, check data integrity, and verify the normalization process.

### Archive Folder
- Contains older versions and related scripts:
  - `Connection_Schema.py`: Database connection utilities.
  - `diagnose_json.py`: Script for diagnosing JSON data issues.
  - `ngs_tempus_ddl.py`: Previous version of the main script.
  - `test_connection.py`: Database connection testing script.

### Output Folder
- Contains sample output CSV files generated from the processed data.

## Prerequisites

- Python 3.x
- PostgreSQL database with the required tables and data
- Required Python packages:
  - `psycopg2` (for PostgreSQL connection)
  - `python-dotenv` (for environment variables)
  - `python-dateutil` (for date parsing)

Install dependencies:
```bash
pip install psycopg2-binary python-dotenv python-dateutil
```

## Setup

1. Create a `.env` file in the project root with your database credentials:
   ```
   DB_HOST=your_host
   DB_PORT=5432
   DB_NAME=your_database
   DB_USER=your_username
   DB_PASSWORD=your_password
   ```

2. Ensure the source table `cust14.ngs_tempus_json_raw` exists and contains the raw Tempus NGS JSON data.

3. Run the DDL script to create the target table:
   ```sql
   -- Execute ngs_tempus_DDL_02.sql in your PostgreSQL client
   ```

## Usage

### Running the Python Script

Execute the main script to process the data:
```bash
python ngs_tempus_ddl_v2.py
```

The script will:
- Connect to the database using the credentials from `.env`
- Truncate the target table
- Process JSON data in batches of 5000 records
- Clean and normalize the data (handling Unicode issues, date parsing, etc.)
- Insert the processed data into the target table
- Report the number of inserted rows and any problem rows

### Using the SQL Script

Alternatively, you can use the SQL insert in `ngs_tempus_DDL_02.sql` for batch processing directly in the database. Note that the SQL version uses basic Unicode stripping, while the Python script provides more sophisticated cleaning.

### Validation

Run the queries in `ngs_tempus_validation.sql` to:
- Inspect sample data
- Check JSON structure variations
- Validate the normalization results

## Data Processing Details

The script extracts and normalizes the following fields from the Tempus JSON:
- Patient and lab information
- Test details (name, code, genes tested)
- Diagnosis and tumor information
- Specimen details (type, site, collection dates)
- Report dates

Key features:
- Case-insensitive JSON key access
- Unicode character cleaning and normalization
- Safe date parsing
- Handling of nested JSON structures
- Batch processing for performance

## Troubleshooting

- If you encounter Unicode issues, check the `UNICODE_MAP` in the Python script
- For date parsing errors, verify the date formats in your JSON data
- Use the validation queries to inspect problematic records
- Check database connection and permissions

## Notes

- The script assumes the database schema `cust14` and specific table names
- Processing is done in batches to handle large datasets efficiently
- Problem rows (those that fail processing) are logged but not inserted</content>
<parameter name="filePath">c:\Users\snooman\Documents\Shiblee\Python\ngs-data-parsing\README.md