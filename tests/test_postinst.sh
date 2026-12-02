#!/bin/sh

set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
temporary_directory=$(mktemp -d "${TMPDIR:-/tmp}/ocom-postinst.XXXXXX")
trap 'rm -rf "$temporary_directory"' EXIT HUP INT TERM

mock_bin=$temporary_directory/bin
mock_log=$temporary_directory/postinst.log
install -d "$mock_bin"
: > "$mock_log"

for command_name in lpstat service ocom-t4201-setup; do
  ln -s "$project_root/tests/mocks/cups-command" "$mock_bin/$command_name"
done

PATH="$mock_bin:/usr/bin:/bin" \
MOCK_CUPS_LOG="$mock_log" \
MOCK_LPSTAT_DEVICES='device for OCBP-T4201: usb://LabelPrinter/OCBP-T4201?serial=TEST123' \
OCOM_SETUP_COMMAND="$mock_bin/ocom-t4201-setup" \
"$project_root/packaging/debian/postinst" configure 1.1.3

grep -Fq \
  'ocom-t4201-setup <--automatic> <--queue> <OCBP-T4201> <--uri> <usb://LabelPrinter/OCBP-T4201?serial=TEST123> <--media-tracking> <Calibrated> <--no-test>' \
  "$mock_log"

: > "$mock_log"
PATH="$mock_bin:/usr/bin:/bin" \
MOCK_CUPS_LOG="$mock_log" \
MOCK_LPSTAT_DEVICES='device for OCBP-T4201: usb://LabelPrinter/OCBP-T4201?serial=TEST123' \
MOCK_SETUP_CHECK_STATUS=0 \
OCOM_SETUP_COMMAND="$mock_bin/ocom-t4201-setup" \
"$project_root/packaging/debian/postinst" configure 1.1.5

grep -Fq 'ocom-t4201-setup <--check> <--queue> <OCBP-T4201>' "$mock_log"
if grep -q '^ocom-t4201-setup <--automatic>' "$mock_log"; then
  printf 'ERROR: package upgrade reconfigured an already compatible queue\n' >&2
  exit 1
fi

: > "$mock_log"
PATH="$mock_bin:/usr/bin:/bin" \
MOCK_CUPS_LOG="$mock_log" \
OCOM_SETUP_COMMAND="$mock_bin/ocom-t4201-setup" \
"$project_root/packaging/debian/postinst" configure

grep -Fq \
  'ocom-t4201-setup <--automatic> <--media-tracking> <Calibrated> <--no-test>' \
  "$mock_log"

printf 'Post-install queue migration tests passed.\n'
