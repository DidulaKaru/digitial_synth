#!/usr/bin/env bash
# Run every tb/tb_*.v through `make sim` and report PASS/FAIL.
# A testbench fails if it does not print PASS, or prints FAIL or any warning.
set -u
cd "$(dirname "$0")/.."

status=0
for f in tb/tb_*.v; do
    tb=$(basename "$f" .v)
    out=$(make --no-print-directory sim TB="$tb" 2>&1)
    if grep -q '^PASS' <<<"$out" && ! grep -qiE 'FAIL|warning' <<<"$out"; then
        echo "PASS  $tb"
    else
        echo "FAIL  $tb"
        grep -iE 'FAIL|warning|error' <<<"$out" | head -5
        status=1
    fi
done
exit $status
