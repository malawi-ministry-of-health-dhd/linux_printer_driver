#!/bin/sh

set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
temporary_directory=$(mktemp -d "${TMPDIR:-/tmp}/ocom-auto-setup.XXXXXX")
trap 'rm -rf "$temporary_directory"' EXIT HUP INT TERM

mock_bin="$temporary_directory/bin"
mock_log="$temporary_directory/cups.log"
install -d "$mock_bin"
: > "$mock_log"

for command_name in \
  id lp lpadmin lpinfo lpoptions lpstat cupsenable cupsaccept \
  systemctl service check-printer; do
  ln -s "$project_root/tests/mocks/cups-command" "$mock_bin/$command_name"
done

export PATH="$mock_bin:/usr/bin:/bin"
export MOCK_CUPS_LOG="$mock_log"
export OCOM_CONFIG_FILE=/dev/null
export OCOM_SUPPORT_DIR="$project_root/scripts"
export OCOM_SAMPLE_DIR="$project_root/tests"
export OCOM_PPD_PATH="$project_root/OCOM_T4201_Linux.ppd"
export OCOM_CHECK_PRINTER="$mock_bin/check-printer"

"$project_root/scripts/ocom-t4201-setup" --automatic --test

grep -Fq \
  'lpadmin <-p> <OCOM_Ubuntu_Driver> <-E> <-v> <usb://LabelPrinter/OCBP-T4201?serial=TEST123>' \
  "$mock_log"
if grep -Fq 'OfficeJet' "$mock_log"; then
  printf 'ERROR: automatic setup selected the wrong USB printer\n' >&2
  exit 1
fi
grep -Fq '<document-format=application/vnd.ocom-zpl>' "$mock_log"
grep -Fq 'OCOM_T4201_test_label.zpl>' "$mock_log"
grep -Fq '<-o> <PageSize=OCOM102x36>' "$mock_log"
grep -Fq '<-o> <PaperType=Calibrated>' "$mock_log"
grep -Fq '<-o> <PostAction=None>' "$mock_log"
grep -Fq '<-o> <Horizontal=0mm>' "$mock_log"
grep -Fq '<-o> <Vertical=1mm>' "$mock_log"
grep -Fq '<-o> <copies=1>' "$mock_log"

: > "$mock_log"
"$project_root/scripts/ocom-t4201-setup" --automatic

if grep -q '^lp ' "$mock_log"; then
  printf 'ERROR: default setup submitted a physical print job\n' >&2
  exit 1
fi

: > "$mock_log"
"$project_root/scripts/ocom-t4201-setup" \
  --automatic --no-test --label-size 80x30mm \
  --media-tracking LabelGaps --vertical 2mm

grep -Fq '<-o> <PageSize=Custom.80x30mm>' "$mock_log"
grep -Fq '<-o> <PaperType=LabelGaps>' "$mock_log"
grep -Fq '<-o> <Vertical=2mm>' "$mock_log"
grep -Fq '<-o> <PostAction=None>' "$mock_log"

if "$project_root/scripts/ocom-t4201-setup" \
    --automatic --no-test --label-size invalid >/dev/null 2>&1; then
  printf 'ERROR: invalid custom label size was accepted\n' >&2
  exit 1
fi

: > "$mock_log"
MOCK_UID=1000 "$project_root/scripts/ocom-t4201-setup" --check --queue OCBP-T4201
test "$(cat "$mock_log")" = 'check-printer <OCBP-T4201>'

: > "$mock_log"
if MOCK_QUEUE_CHECK_STATUS=1 "$project_root/scripts/ocom-t4201-setup" \
    --automatic --test >/dev/null 2>&1; then
  printf 'ERROR: setup succeeded after failing the CUPS check\n' >&2
  exit 1
fi
if MOCK_QUEUE_CHECK_STATUS=1 SAMPLE_FILE="$project_root/tests/OCOM_T4201_test_label.epl" \
    "$project_root/scripts/print-sample.sh" epl >/dev/null 2>&1; then
  printf 'ERROR: EPL sample succeeded after failing the CUPS check\n' >&2
  exit 1
fi
if grep -q '^lp ' "$mock_log"; then
  printf 'ERROR: a physical test was submitted after failing the CUPS check\n' >&2
  exit 1
fi

: > "$mock_log"
if MOCK_LPINFO_DEVICES='direct usb://HP/OfficeJet?serial=T4201' \
    "$project_root/scripts/ocom-t4201-setup" --automatic >/dev/null 2>&1; then
  printf 'ERROR: automatic setup accepted a different printer\n' >&2
  exit 1
fi
if grep -q '^lpadmin ' "$mock_log"; then
  printf 'ERROR: automatic setup changed a queue for a different printer\n' >&2
  exit 1
fi

: > "$mock_log"
MOCK_LPSTAT_DEVICES='device for OCBP-T4201: usb://LabelPrinter/OCBP-T4201?serial=EXISTING' \
  "$project_root/scripts/ocom-t4201-setup" --queue OCBP-T4201 --no-test
grep -Fq 'lpadmin <-p> <OCBP-T4201> <-E> <-v> <usb://LabelPrinter/OCBP-T4201?serial=EXISTING>' \
  "$mock_log"

printf 'Automatic setup tests passed.\n'
