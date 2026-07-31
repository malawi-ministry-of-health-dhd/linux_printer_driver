#!/bin/sh

set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
temporary_directory=$(mktemp -d "${TMPDIR:-/tmp}/ocom-raster-filter.XXXXXX")
trap 'rm -rf "$temporary_directory"' EXIT HUP INT TERM

raster_file=$temporary_directory/test.raster
none_output=$temporary_directory/none.tspl
tear_output=$temporary_directory/tear.tspl
calibrated_output=$temporary_directory/calibrated.tspl
default_output=$temporary_directory/default.tspl
mark_output=$temporary_directory/mark.tspl
continuous_output=$temporary_directory/continuous.tspl
horizontal_positive_output=$temporary_directory/horizontal-positive.tspl
horizontal_negative_output=$temporary_directory/horizontal-negative.tspl
vertical_positive_output=$temporary_directory/vertical-positive.tspl
vertical_negative_output=$temporary_directory/vertical-negative.tspl
ppd_default_output=$temporary_directory/ppd-default.tspl
ppd_override_output=$temporary_directory/ppd-override.tspl

"$project_root/tests/generate_test_raster" > "$raster_file"

"$project_root/raster_to_tspl" \
  1 tester "Default-media test" 1 \
  "PageSize=OCOM102x36 PostAction=None" \
  "$raster_file" > "$default_output"

if LC_ALL=C grep -aEq '^(SIZE|GAP|BLINE) ' "$default_output"; then
  printf 'ERROR: default mode overwrote printer media geometry\n' >&2
  exit 1
fi

"$project_root/raster_to_tspl" \
  1 tester "Calibrated-media test" 1 \
  "PageSize=OCOM102x36 PaperType=Calibrated PostAction=None Horizontal=0mm Vertical=0mm" \
  "$raster_file" > "$calibrated_output"

[ "$(LC_ALL=C grep -aoc '^BITMAP ' "$calibrated_output")" -eq 1 ]
[ "$(LC_ALL=C grep -aoc '^PRINT 1,1' "$calibrated_output")" -eq 1 ]
LC_ALL=C grep -aq '^BITMAP 0,0,102,288,0,' "$calibrated_output"
if LC_ALL=C grep -aEq '^(SIZE|GAP|BLINE) ' "$calibrated_output"; then
  printf 'ERROR: calibrated mode overwrote printer media geometry\n' >&2
  exit 1
fi

"$project_root/raster_to_tspl" \
  1 tester "No-backfeed test" 1 \
  "PageSize=OCOM102x36 PaperType=LabelGaps GapsHeight=3 PostAction=None" \
  "$raster_file" > "$none_output"

[ "$(LC_ALL=C grep -aoc '^SIZE ' "$none_output")" -eq 1 ]
[ "$(LC_ALL=C grep -aoc '^BITMAP ' "$none_output")" -eq 1 ]
[ "$(LC_ALL=C grep -aoc '^PRINT 1,1' "$none_output")" -eq 1 ]
LC_ALL=C grep -aq '^SIZE 102.0 mm,36.0 mm' "$none_output"
LC_ALL=C grep -aq '^GAP 3.0 mm,0.0 mm' "$none_output"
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

"$project_root/raster_to_tspl" \
  1 tester "Black-mark test" 1 \
  "PageSize=OCOM102x36 PaperType=LabelMark GapsHeight=2 PostAction=None" \
  "$raster_file" > "$mark_output"

LC_ALL=C grep -aq '^SIZE 102.0 mm,36.0 mm' "$mark_output"
LC_ALL=C grep -aq '^BLINE 2.0 mm,0.0 mm' "$mark_output"
if LC_ALL=C grep -aq '^GAP ' "$mark_output"; then
  printf 'ERROR: black-mark mode also enabled gap tracking\n' >&2
  exit 1
fi

"$project_root/raster_to_tspl" \
  1 tester "Continuous-media test" 1 \
  "PageSize=OCOM102x36 PaperType=Continue PostAction=None" \
  "$raster_file" > "$continuous_output"

LC_ALL=C grep -aq '^SIZE 102.0 mm,36.0 mm' "$continuous_output"
LC_ALL=C grep -aq '^GAP 0.0 mm,0.0 mm' "$continuous_output"
if LC_ALL=C grep -aq '^BLINE ' "$continuous_output"; then
  printf 'ERROR: continuous mode enabled black-mark tracking\n' >&2
  exit 1
fi

"$project_root/raster_to_tspl" \
  1 tester "Horizontal-positive test" 1 \
  "PageSize=OCOM102x36 PaperType=Calibrated Horizontal=1mm Vertical=0mm" \
  "$raster_file" > "$horizontal_positive_output"

"$project_root/raster_to_tspl" \
  1 tester "Horizontal-negative test" 1 \
  "PageSize=OCOM102x36 PaperType=Calibrated Horizontal=-1mm Vertical=0mm" \
  "$raster_file" > "$horizontal_negative_output"

"$project_root/raster_to_tspl" \
  1 tester "Vertical-positive test" 1 \
  "PageSize=OCOM102x36 PaperType=Calibrated Horizontal=0mm Vertical=1mm" \
  "$raster_file" > "$vertical_positive_output"

"$project_root/raster_to_tspl" \
  1 tester "Vertical-negative test" 1 \
  "PageSize=OCOM102x36 PaperType=Calibrated Horizontal=0mm Vertical=-1mm" \
  "$raster_file" > "$vertical_negative_output"

PPD="$project_root/OCOM_T4201_Linux.ppd" \
  "$project_root/raster_to_tspl" \
  1 tester "PPD-default test" 1 \
  "PageSize=OCOM102x36" \
  "$raster_file" > "$ppd_default_output"

PPD="$project_root/OCOM_T4201_Linux.ppd" \
  "$project_root/raster_to_tspl" \
  1 tester "PPD-override test" 1 \
  "PageSize=OCOM102x36 Vertical=0mm" \
  "$raster_file" > "$ppd_override_output"

LC_ALL=C grep -aq '^SET RIBBON OFF' "$ppd_default_output"
if LC_ALL=C grep -aEq '^(SIZE|GAP|BLINE) ' "$ppd_default_output"; then
  printf 'ERROR: PPD calibrated default emitted fixed media geometry\n' >&2
  exit 1
fi

for shifted_output in \
  "$horizontal_positive_output" \
  "$horizontal_negative_output" \
  "$vertical_positive_output" \
  "$vertical_negative_output" \
  "$ppd_default_output" \
  "$ppd_override_output"; do
  [ "$(LC_ALL=C grep -aoc '^REFERENCE 0,0' "$shifted_output")" -eq 1 ]
  if LC_ALL=C grep -aEq '^REFERENCE (-?[1-9]|0,-?[1-9])' "$shifted_output"; then
    printf 'ERROR: bitmap offset was also applied through REFERENCE\n' >&2
    exit 1
  fi
done

python3 "$project_root/tests/assert_raster_offsets.py" \
  "$calibrated_output" \
  "$horizontal_positive_output" \
  "$horizontal_negative_output" \
  "$vertical_positive_output" \
  "$vertical_negative_output" \
  "$ppd_default_output" \
  "$ppd_override_output"

printf 'Raster media and post-action tests passed.\n'
