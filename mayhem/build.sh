#!/usr/bin/env bash
#
# mayhem/build.sh — build raw_pdb's fuzz harnesses (sanitized) and the test oracle (normal flags).
#
# raw_pdb is a dependency-free C++11 library: every src/*.cpp includes its PCH header explicitly, so
# the sources compile directly (upstream's CMake only adds precompiled headers). The harnesses link
# the library plus upstream's Example* walkers (src/Examples/*.cpp minus ExampleMain.cpp, which holds
# main(), and ExampleMemoryMappedFile.cpp, the file mapping the harness replaces with libFuzzer's
# buffer). All output goes to mayhem/build/ (gitignored) and the binaries to /mayhem/<target>.
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
: "${SRC:=/mayhem}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"
OUT="$SRC/mayhem/build"
rm -rf "$OUT"
mkdir -p "$OUT/fuzz" "$OUT/test"

LIB_SRCS=$(ls src/*.cpp)
EXAMPLE_SRCS=$(ls src/Examples/*.cpp | grep -v -e '/ExampleMain\.cpp$' -e '/ExampleMemoryMappedFile\.cpp$')
INCLUDES="-I$SRC/src -I$SRC/src/Examples"

# compile <outdir> <flags...> -- <sources...>
compile() {
  local outdir="$1"; shift
  local flags=()
  while [ "$1" != "--" ]; do flags+=("$1"); shift; done
  shift
  printf '%s\n' "$@" | xargs -P "$MAYHEM_JOBS" -I{} sh -c \
    'f="$1"; shift; o="$0/$(echo "$f" | tr / _).o"; exec "$@" -c "$f" -o "$o"' \
    "$outdir" {} $CXX "${flags[@]}"
}

# 1) Sanitized library + Example walkers (the fuzzed code), DWARF 3.
#    UBSan's `alignment` check alone is relaxed: raw_pdb reads every record by casting a pointer into the
#    file at its (odd) on-disk offset (e.g. InfoStream's BitVector at PDB_InfoStream.cpp:47), so it fires
#    on every valid PDB. ASan and every other UBSan check stay on and halting.
RELAX_FLAGS=""
case "$SANITIZER_FLAGS" in *undefined*|*alignment*) RELAX_FLAGS="-fno-sanitize=alignment" ;; esac
# fuzzer-no-link: SanCov edge instrumentation on the library objects (LIB_FUZZING_ENGINE is link-only).
# -D_DEBUG: turns on raw_pdb's own PDB_ASSERTs (src/Foundation/PDB_Assert.h compiles them to no-ops
# without it), e.g. the stream-index and read-bounds checks on file data that ASan cannot see when the
# read stays inside the input buffer. A failed assert hits __builtin_debugtrap (SIGTRAP), a crash.
# Nothing else in src/ tests _DEBUG.
FUZZ_FLAGS="-std=c++11 -O1 -D_DEBUG -fsanitize=fuzzer-no-link $SANITIZER_FLAGS $RELAX_FLAGS $DEBUG_FLAGS $INCLUDES"
# shellcheck disable=SC2086
compile "$OUT/fuzz" $FUZZ_FLAGS -- $LIB_SRCS $EXAMPLE_SRCS
$CXX $FUZZ_FLAGS -c mayhem/lsan_off.cc -o "$OUT/lsan_off.o"
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$OUT/standalone_main.o"

# 2) Each harness twice: libFuzzer binary and run-once standalone reproducer.
for t in fuzz_pdb fuzz_pdb_types; do
  # shellcheck disable=SC2086
  $CXX $FUZZ_FLAGS -c "mayhem/harnesses/$t.cpp" -o "$OUT/$t.o"
  # shellcheck disable=SC2086
  $CXX $FUZZ_FLAGS $LIB_FUZZING_ENGINE "$OUT/$t.o" "$OUT"/fuzz/*.o "$OUT/lsan_off.o" -o "$SRC/$t"
  # shellcheck disable=SC2086
  $CXX $FUZZ_FLAGS "$OUT/$t.o" "$OUT/standalone_main.o" "$OUT"/fuzz/*.o "$OUT/lsan_off.o" -o "$SRC/$t-standalone"
done

# 3) Test oracle: upstream's own Examples program (all of src/ + src/Examples/), NORMAL flags.
TEST_FLAGS="-std=c++11 -O2 $COVERAGE_FLAGS $INCLUDES"
# shellcheck disable=SC2086
compile "$OUT/test" $TEST_FLAGS -- $LIB_SRCS src/Examples/*.cpp
# shellcheck disable=SC2086
$CXX $TEST_FLAGS "$OUT"/test/*.o -o "$OUT/Examples"
echo "build.sh: built /mayhem/fuzz_pdb{,-standalone} /mayhem/fuzz_pdb_types{,-standalone} $OUT/Examples"
