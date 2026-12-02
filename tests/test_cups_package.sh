#!/bin/sh

# Run as root in the isolated Ubuntu package-test container with CUPS installed.
set -eu
export LC_ALL=C DEBIAN_FRONTEND=noninteractive

package=$1
queue=OCOM_CI_T4201
device_uri='usb://LabelPrinter/OCBP-T4201?serial=CI'
mime_types=/usr/share/cups/mime/ocom-zpl.types
temporary_directory=$(mktemp -d)
check_log="$temporary_directory/check.log"

restore_mime_types()
{
  if [ -f "$temporary_directory/ocom-zpl.types" ]; then
    mv "$temporary_directory/ocom-zpl.types" "$mime_types"
    service cups restart
  fi
}

cleanup()
{
  restore_mime_types
  rm -rf "$temporary_directory"
}

trap cleanup EXIT

service cups start
lpadmin -p "$queue" -E -v "$device_uri" -m drv:///sample.drv/generic.ppd

dpkg-deb -x "$package" "$temporary_directory"
if "$temporary_directory/usr/lib/ocom-t4201/check-printer" "$queue" >"$check_log" 2>&1; then
  printf 'ERROR: a queue with the wrong driver passed the check\n' >&2
  exit 1
fi
grep -F "Expected 'LabelPrinter OCBP-T4201, TSPL2, 203 dpi'" "$check_log"

apt-get install -y --no-install-recommends "$package"
ocom-t4201-setup --check --queue "$queue"
lpstat -v "$queue" | grep -F -- "$device_uri"

cp -p "$mime_types" "$temporary_directory/ocom-zpl.types"
sed -i '/^application\/vnd[.]ocom-epl[[:space:]]/d' "$mime_types"
service cups restart
if ocom-t4201-setup --check --queue "$queue" >"$check_log" 2>&1; then
  printf 'ERROR: a queue missing the EPL MIME type passed the check\n' >&2
  exit 1
fi
grep -F 'does not accept application/vnd.ocom-epl' "$check_log"
restore_mime_types
ocom-t4201-setup --check --queue "$queue"

lpadmin -p "$queue" -o PageSize=w288h108 -o PaperType=LabelGaps
dpkg -i "$package"
lpoptions -p "$queue" -l | grep -E '^PageSize/.*\*w288h108'
lpoptions -p "$queue" -l | grep -E '^PaperType/.*\*LabelGaps'

for language in epl zpl; do
  submission=$(lp -H hold -d "$queue" -o "document-format=application/vnd.ocom-$language" \
    "/usr/share/ocom-t4201/OCOM_T4201_test_label.$language")
  printf '%s\n' "$submission"
  job_id=$(printf '%s\n' "$submission" | awk '/^request id is / { print $4 }')
  case "$job_id" in
    "$queue"-[0-9]*) cancel "$job_id" ;;
    *) exit 1 ;;
  esac
done

printf 'Live CUPS package and queue checks passed.\n'
