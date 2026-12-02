#!/bin/sh

set -eu

sample_type=${1:-}
sample_file=${SAMPLE_FILE:-}
queue=${QUEUE:-OCOM_Ubuntu_Driver}
method=${METHOD:-Direct}
page_size=${PAGE_SIZE:-OCOM102x36}
paper_type=${PAPER_TYPE:-Calibrated}
gap_mm=${GAP_MM:-3}
speed=${SPEED:-5}
darkness=${DARKNESS:-8}
post_action=${POST_ACTION:-None}
horizontal=${HORIZONTAL:-0mm}
vertical=${VERTICAL:-1mm}
check_printer=${OCOM_CHECK_PRINTER:-/usr/lib/ocom-t4201/check-printer}

fail()
{
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

case "$sample_type" in
  pdf|tspl|zpl|epl) ;;
  *) fail "usage: print-sample.sh pdf|tspl|zpl|epl" ;;
esac

case "$method" in
  Direct) ribbon=OFF ;;
  Transfer) ribbon=ON ;;
  *) fail "METHOD must be Direct or Transfer" ;;
esac

case "$paper_type" in
  Calibrated|LabelGaps|LabelMark|Continue) ;;
  *) fail "PAPER_TYPE must be Calibrated, LabelGaps, LabelMark, or Continue" ;;
esac

case "$post_action" in
  None)
    tear=OFF
    peel=OFF
    cutter=OFF
    ;;
  TearOff)
    tear=ON
    peel=OFF
    cutter=OFF
    ;;
  PeelOff)
    tear=OFF
    peel=ON
    cutter=OFF
    ;;
  Cut)
    tear=OFF
    peel=OFF
    cutter=1
    ;;
  *) fail "POST_ACTION must be None, TearOff, PeelOff, or Cut" ;;
esac

for command_name in lp lpstat; do
  command -v "$command_name" >/dev/null 2>&1 ||
    fail "required command not found: $command_name"
done

[ -n "$sample_file" ] && [ -r "$sample_file" ] ||
  fail "sample file is not readable: $sample_file"

case "$sample_type" in
  zpl|epl)
    [ -x "$check_printer" ] || fail "queue check is missing; install the OCOM driver"
    "$check_printer" "$queue" >/dev/null
    ;;
esac

lpstat -p "$queue" >/dev/null 2>&1 ||
  fail "CUPS queue '$queue' does not exist; run: sudo make setup"

queue_state=$(lpstat -p "$queue")
case "$queue_state" in
  *disabled*) fail "CUPS queue '$queue' is disabled: $queue_state" ;;
esac

printf 'Submitting one physical %s test label to %s.\n' \
  "$(printf '%s' "$sample_type" | tr '[:lower:]' '[:upper:]')" "$queue"

if [ "$sample_type" = "pdf" ]; then
  job_result=$(lp \
    -d "$queue" \
    -n 1 \
    -t "OCOM OCBP-T4201 PDF test" \
    -o "PageSize=$page_size" \
    -o "MediaMethod=$method" \
    -o "PaperType=$paper_type" \
    -o "GapsHeight=$gap_mm" \
    -o "PrintSpeed=$speed" \
    -o "Darkness=$darkness" \
    -o "PostAction=$post_action" \
    -o "Horizontal=$horizontal" \
    -o "Vertical=$vertical" \
    -o fit-to-page=false \
    -o scaling=100 \
    "$sample_file")
elif [ "$sample_type" = "tspl" ]; then
  if [ "$paper_type" != "Calibrated" ] &&
     [ "$page_size" != "OCOM102x36" ]; then
    fail "raw TSPL fixed tracking supports only PAGE_SIZE=OCOM102x36; use the PDF, ZPL, or EPL test for other sizes"
  fi

  temporary_directory=$(mktemp -d "${TMPDIR:-/tmp}/ocom-tspl-test.XXXXXX")
  trap 'rm -rf "$temporary_directory"' EXIT HUP INT TERM
  prepared_tspl=$temporary_directory/test.tspl

  awk \
    -v ribbon="$ribbon" \
    -v gap="$gap_mm" \
    -v speed="$speed" \
    -v darkness="$darkness" \
    -v paper_type="$paper_type" \
    -v tear="$tear" \
    -v peel="$peel" \
    -v cutter="$cutter" '
      /^SIZE / {
        if (paper_type != "Calibrated") {
          sub(/\r$/, ""); printf "%s\r\n", $0
        }
        next
      }
      /^(GAP|BLINE) / {
        if (paper_type == "LabelGaps") {
          printf "GAP %s.0 mm,0.0 mm\r\n", gap
        } else if (paper_type == "LabelMark") {
          printf "BLINE %s.0 mm,0.0 mm\r\n", gap
        } else if (paper_type == "Continue") {
          printf "GAP 0.0 mm,0.0 mm\r\n"
        }
        next
      }
      /^SPEED / { printf "SPEED %s\r\n", speed; next }
      /^DENSITY / { printf "DENSITY %s\r\n", darkness; next }
      /^SET RIBBON / { printf "SET RIBBON %s\r\n", ribbon; next }
      /^SET TEAR / { printf "SET TEAR %s\r\n", tear; next }
      /^SET PEEL / { printf "SET PEEL %s\r\n", peel; next }
      /^SET CUTTER / { printf "SET CUTTER %s\r\n", cutter; next }
      { sub(/\r$/, ""); printf "%s\r\n", $0 }
    ' "$sample_file" > "$prepared_tspl"

  job_result=$(lp \
    -d "$queue" \
    -n 1 \
    -t "OCOM OCBP-T4201 raw TSPL test" \
    -o raw \
    "$prepared_tspl")
else
  if [ "$sample_type" = "epl" ]; then
    command_format=application/vnd.ocom-epl
    command_title="OCOM OCBP-T4201 EPL-to-PDF test"
  else
    command_format=application/vnd.ocom-zpl
    command_title="OCOM OCBP-T4201 ZPL-to-PDF test"
  fi
  job_result=$(lp \
    -d "$queue" \
    -n 1 \
    -t "$command_title" \
    -o "document-format=$command_format" \
    -o "PageSize=$page_size" \
    -o "MediaMethod=$method" \
    -o "PaperType=$paper_type" \
    -o "GapsHeight=$gap_mm" \
    -o "PrintSpeed=$speed" \
    -o "Darkness=$darkness" \
    -o "PostAction=$post_action" \
    -o "Horizontal=$horizontal" \
    -o "Vertical=$vertical" \
    "$sample_file")
fi

printf '%s\n' "$job_result"

attempt=0
while [ "$attempt" -lt 30 ]; do
  pending=$(lpstat -W not-completed -o "$queue" 2>/dev/null || true)
  [ -z "$pending" ] && break
  attempt=$((attempt + 1))
  sleep 1
done

pending=$(lpstat -W not-completed -o "$queue" 2>/dev/null || true)
if [ -n "$pending" ]; then
  printf 'ERROR: the test job did not leave the queue within 30 seconds:\n%s\n' \
    "$pending" >&2
  printf 'Inspect CUPS with: sudo journalctl -u cups -n 100 --no-pager\n' >&2
  exit 1
fi

printf 'CUPS accepted and completed the %s test job.\n' "$sample_type"
