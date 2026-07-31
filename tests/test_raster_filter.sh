#!/bin/sh

set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
temporary_directory=$(mktemp -d "${TMPDIR:-/tmp}/ocom-raster-filter.XXXXXX")
trap 'rm -rf "$temporary_directory"' EXIT HUP INT TERM

raster_file=$temporary_directory/test.raster
none_output=$temporary_directory/none.tspl
tear_output=$temporary_directory/tear.tspl

"$project_root/tests/generate_test_raster" > "$raster_file"

"$project_root/raster_to_tspl" \
  1 tester "No-backfeed test" 1 \
  "PageSize=OCOM102x36 PaperType=LabelGaps GapsHeight=3 PostAction=None" \
  "$raster_file" > "$none_output"

[ "$(LC_ALL=C grep -aoc '^SIZE ' "$none_output")" -eq 1 ]
[ "$(LC_ALL=C grep -aoc '^BITMAP ' "$none_output")" -eq 1 ]
[ "$(LC_ALL=C grep -aoc '^PRINT 1,1' "$none_output")" -eq 1 ]
LC_ALL=C grep -aq '^SIZE 102.0 mm,36.0 mm' "$none_output"
LC_ALL=C grep -aq '^BITMAP 0,0,102,288,0,' "$none_output"
LC_ALL=C grep -aq '^SET TEAR OFF' "$none_output"
if LC_ALL=C grep -aq '^SET TEAR ON' "$none_output"; then
  printf 'ERROR: PostAction=None enabled tear-mode feeding\n' >&2
  exit 1
fi

"$project_root/raster_to_tspl" \
  1 tester "Tear-off test" 1 \
  "PageSize=OCOM102x36 PaperType=LabelGaps GapsHeight=3 PostAction=TearOff" \
  "$raster_file" > "$tear_output"

[ "$(LC_ALL=C grep -aoc '^SIZE ' "$tear_output")" -eq 1 ]
[ "$(LC_ALL=C grep -aoc '^BITMAP ' "$tear_output")" -eq 1 ]
[ "$(LC_ALL=C grep -aoc '^PRINT 1,1' "$tear_output")" -eq 1 ]
LC_ALL=C grep -aq '^SIZE 102.0 mm,36.0 mm' "$tear_output"
LC_ALL=C grep -aq '^BITMAP 0,0,102,288,0,' "$tear_output"
LC_ALL=C grep -aq '^SET TEAR ON' "$tear_output"
if LC_ALL=C grep -aq '^SET TEAR OFF' "$tear_output"; then
  printf 'ERROR: TearOff toggled tear mode off before enabling it\n' >&2
  exit 1
fi

printf 'Raster post-action tests passed.\n'
