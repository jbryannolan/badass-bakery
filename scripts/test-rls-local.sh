#!/usr/bin/env bash
# Apply the lockdown migration to a throwaway local database and run checks.
# This never connects to the production Supabase project.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DB_NAME="${RLS_TEST_DB:-bakery_rls_test}"

if ! command -v psql >/dev/null 2>&1; then
  echo "psql is required for the local RLS test" >&2
  exit 1
fi

if command -v pg_isready >/dev/null 2>&1; then
  pg_isready >/dev/null
fi

sudo -u postgres psql -v ON_ERROR_STOP=1 -c "drop database if exists ${DB_NAME};"
sudo -u postgres psql -v ON_ERROR_STOP=1 -c "create database ${DB_NAME};"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/tests/local_rls_fixture.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/migrations/20270101010000_lock_down_public_access.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/migrations/20270101010000_lock_down_public_access.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/migrations/20270101020000_lock_down_order_notifications.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/migrations/20270101020000_lock_down_order_notifications.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/verify_rls.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/tests/local_rls_behavior.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -c "drop database if exists ${DB_NAME};"

echo "Local RLS migration checks passed."
