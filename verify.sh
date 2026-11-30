#!/usr/bin/env bash
# Count rows per table inside a pg_dump file, without restoring it into a database.
# Usage: ./verify.sh backup/public.dump
# Compare the output with the row counts from your live database (see RESTORE.md).
set -euo pipefail
DUMP="${1:?usage: ./verify.sh path/to/public.dump}"
pg_restore --data-only -f - "$DUMP" | awk '
  /^COPY / { t = $2; n = 0; next }
  /^\\\.$/ { if (t != "") printf "%-40s %d\n", t, n; t = ""; next }
  t != "" { n++ }
' | sort
