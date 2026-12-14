#!/usr/bin/env bash
# Retail360: rebuild everything from scratch, in dependency order. Stops at the first error.
#   ./run_pipeline.sh                  generate data, load, clean, model, test, export
#   SKIP_GENERATE=1 ./run_pipeline.sh  reuse the existing CSVs in data/raw
#   DB_NAME=other ./run_pipeline.sh    use a different database
set -euo pipefail
cd "$(dirname "$0")"

DB="${DB_NAME:-retail_customer360}"
export PGOPTIONS='--client-min-messages=warning'      # hide "table does not exist, skipping" notices

run() {
    echo "-> $1"
    psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$1"
}

if [ "${SKIP_GENERATE:-0}" != "1" ]; then
    echo "-> generating synthetic data (python/generate_data.py)"
    python python/generate_data.py > /dev/null
fi

mkdir -p exports

run sql/00_setup.sql
run sql/raw/01_load_raw.sql
for f in sql/staging/*.sql;   do run "$f"; done
for f in sql/analytics/*.sql; do run "$f"; done
for f in sql/tests/*.sql;     do run "$f"; done
run sql/export/01_export_powerbi.sql

echo "-> profiling and SQL / Python consistency (python/profile_and_reconcile.py)"
python python/profile_and_reconcile.py

echo
echo "Pipeline complete: all tests passed (SQL and Python). Power BI files and the profile report are in exports/."
