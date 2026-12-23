#!/usr/bin/env bash
# Runs migrations and their tests against the linked database in ONE transaction that always ends in
# ROLLBACK, so nothing is kept.
#   scripts/run-sql-test.sh db/migrations/A.sql db/migrations/A.test.sql [more files...]
set -euo pipefail
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
{
  echo "begin;"
  echo "set local lock_timeout = '5s'; set local statement_timeout = '60s';"
  # Transaction control inside a file would end the outer transaction early.
  for f in "$@"; do grep -viE '^\s*(begin|commit|rollback)\s*;\s*$' "$f"; done
  echo "rollback;"
} > "$tmp/run.sql"
if grep -qiE '^\s*(commit|begin transaction|start transaction)\b' "$tmp/run.sql"; then echo "A file ends the transaction early."; exit 1; fi
npx -y supabase db query --linked --project-ref nimxvgzscbanhtvgnjll --yes --file "$tmp/run.sql" 2>&1 | tail -25
