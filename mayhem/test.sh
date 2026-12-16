#!/usr/bin/env bash
#
# mayhem/test.sh — functional oracle for raw_pdb (upstream ships no test suite).
#
# Runs upstream's own Examples program (built by mayhem/build.sh with normal flags) over real PDB files
# and diffs its full output against committed golden dumps: section contributions, public/global/module
# symbols, function symbols and variables, module lines, every TPI type record and IPI record decoded by
# raw_pdb. Only the timing figures ("done in N ms") are normalized. A third case checks that a
# non-PDB input is rejected with "Invalid Superblock" and exit code 2.
#
# The PDBs are mayhem/fuzz_pdb/testsuite/lld_c_O1 and lld_cpp_O2, produced once with clang-19
# (-gcodeview, x86_64-pc-windows-msvc) + lld-link /DEBUG in ghcr.io/savantenvs/base:20261023.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"
: "${SRC:=/mayhem}"
cd "$SRC"

emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

EXAMPLES="$SRC/mayhem/build/Examples"
if [ ! -x "$EXAMPLES" ]; then
  echo "test.sh: $EXAMPLES missing — run mayhem/build.sh first" >&2
  emit_ctrf "raw_pdb-examples-golden" 0 1
  exit 1
fi

passed=0 failed=0
tmp=$(mktemp -d "${TMPDIR:-/tmp}/raw_pdb_test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

for name in lld_c_O1 lld_cpp_O2; do
  "$EXAMPLES" "mayhem/fuzz_pdb/testsuite/$name" > "$tmp/$name.raw" 2>&1
  rc=$?
  sed -E 's/done in [0-9.]+ms/done in <t>ms/' "$tmp/$name.raw" > "$tmp/$name.txt"
  if [ "$rc" -eq 0 ] && diff -u "mayhem/test/expected/$name.txt" "$tmp/$name.txt" > "$tmp/$name.diff"; then
    echo "PASS golden dump $name"; passed=$((passed + 1))
  else
    echo "FAIL golden dump $name (exit $rc)"; head -40 "$tmp/$name.diff"; failed=$((failed + 1))
  fi
done

head -c 4096 /dev/zero | tr '\0' 'A' > "$tmp/not_a_pdb"
out=$("$EXAMPLES" "$tmp/not_a_pdb" 2>&1); rc=$?
if [ "$rc" -eq 2 ] && printf '%s\n' "$out" | grep -qx 'Invalid Superblock'; then
  echo "PASS rejects non-PDB input"; passed=$((passed + 1))
else
  echo "FAIL rejects non-PDB input (exit $rc): $out"; failed=$((failed + 1))
fi

emit_ctrf "raw_pdb-examples-golden" "$passed" "$failed"
