# OCOM OCBP-T4201 Linux CUPS driver

This is a CUPS ZPL/EPL-to-PDF-to-raster-to-TSPL2 driver and Linux PPD for the
LabelPrinter/OCOM OCBP-T4201. Applications submit their original ZPL or EPL
bytes to CUPS; the driver renders one exact-size PDF label, standard CUPS
filters rasterize it, and the native filter sends TSPL2 to the printer. Its
hardware parameters were taken from the working macOS manufacturer driver and
its target media is configured for:

- 203 × 203 dpi
- TSPL2
- Default PDF/bitmap canvas: 102 × 36 mm, full bleed
- Default media tracking: preserve the printer's calibration
- Explicit gap/mark height default: 3 mm
- Default speed: 5 inches/second
- Default darkness: 8
- Default post-print action: none (no tear-mode backfeed)
- Default raster alignment: 0 mm horizontal, 1 mm down from the top edge

The 25 mm roll core is a physical media property and needs no CUPS or TSPL
setting. The PPD also includes the manufacturer's 2 × 4, 2 × 5, 3 × 4, 3 × 6,
4 × 4, and 4 × 6 inch media sizes, plus configurable custom label dimensions.

## Automatic GitHub builds and releases

Every push to GitHub runs `.github/workflows/build-deb.yml`. The workflow:

1. Builds and tests the driver on an Ubuntu 22.04 amd64 runner so the compiled
   filter retains an older Linux runtime baseline.
2. Creates the installable Debian package.
3. Verifies its package metadata and Linux ELF binaries.
4. Installs it in a clean Ubuntu 24.04 container and verifies the complete ZPL
   and EPL → PDF → raster → TSPL filter chains. A live CUPS test also checks
   wrong-driver repair, missing EPL rules, queue settings across reinstall,
   and held ZPL/EPL job submission.
5. Uploads the `.deb` and `SHA256SUMS` as a GitHub Actions artifact retained
   for 30 days.
6. For pushes to `main`, creates a uniquely tagged GitHub prerelease containing
   the `.deb` and checksum.

Open the repository's **Releases** page to download packages produced from
`main`. Each push creates a prerelease tag such as `build-42` and a unique
package version such as `1.1.6+git42.a1b2c3d`.

Pushing a version tag beginning with `v`, such as `v1.2.0`, creates a normal
GitHub Release named `OCOM OCBP-T4201 driver 1.2.0` containing package version
`1.2.0`:

```sh
git tag v1.2.0
git push origin v1.2.0
```

Builds from other branches remain downloadable from the corresponding
**Actions** run but do not create repository releases.

The workflow can also be started manually from **Actions → Build and release
Debian package → Run workflow**. Manual runs build an Actions artifact but do
not publish a release.

## Install the Debian package

The `.deb` performs the full setup automatically. During its first
installation it:

1. Installs the CUPS raster filter, driver-owned ZPL/EPL PDF renderer, PPD,
   runtime modules, and MIME rules.
2. Starts or restarts CUPS.
3. Repairs existing queues attached to a T4201 USB URI, or detects a connected
   T4201 and creates `OCOM_Ubuntu_Driver`.
4. Applies direct-thermal, 102 × 36 mm rendering, calibrated media tracking,
   a 1 mm top inset, speed 5, darkness 8, and no-backfeed defaults during setup.
   Upgrades retain the settings of queues that already pass the CUPS check.
5. Checks the OCOM driver and the EPL and ZPL formats on the running CUPS
   server. Automatic setup skips physical test printing.

Build an amd64 Ubuntu package from macOS, Linux, or another Docker host:

```sh
make deb-docker
```

The package is written to:

```text
dist/ocom-ocbp-t4201-driver_1.1.6_amd64.deb
```

Copy it to an Ubuntu 24.04 or newer computer (or Ubuntu 22.04 with Node.js 18+
already installed), connect and power on the printer, then install it with
`apt` so dependencies are resolved automatically:

```sh
sudo apt install ./ocom-ocbp-t4201-driver_1.1.6_amd64.deb
```

If the Ubuntu computer uses ARM64:

```sh
make deb-docker DEB_PLATFORM=linux/arm64
sudo apt install ./ocom-ocbp-t4201-driver_1.1.6_arm64.deb
```

The package remains successfully installed when no printer is connected.
Connect it later and finish configuration with:

```sh
sudo ocom-t4201-setup
```

If a queue already exists for the printer, use its name to repair it. For
example, run `sudo ocom-t4201-setup --queue OCBP-T4201 --no-test`.

Useful installed setup commands:

```sh
# Verify the selected queue without sudo or a print job
ocom-t4201-setup --check --queue OCBP-T4201

# Configure without consuming a label (the default)
sudo ocom-t4201-setup --no-test

# Print the ZPL test label after calibrating the loaded roll
sudo ocom-t4201-setup --test

# Configure 80 x 30 mm labels without printing the fixed-size sample
sudo ocom-t4201-setup --label-size 80x30mm --no-test

# Preserve the media geometry detected by calibration
sudo ocom-t4201-setup --media-tracking Calibrated --no-test

# Override the default 1 mm top inset
sudo ocom-t4201-setup --vertical 0mm --no-test

# Opt into tear positioning if the label must stop at the tear bar
sudo ocom-t4201-setup --post-action TearOff --no-test

# Select a printer when multiple USB printers are connected
lpinfo -v | grep -i usb
sudo ocom-t4201-setup --uri 'usb://THE_EXACT_URI'
```

Persistent package defaults can be changed in
`/etc/default/ocom-t4201-driver`.

On Ubuntu 24.04 or a Debian system providing Node.js 18+, the package can also
be built natively:

```sh
sudo apt install -y build-essential cups-client dpkg-dev \
  cups-filters ghostscript libcups2-dev libcupsimage2-dev \
  nodejs npm python3
make deb
```

## Build on Ubuntu 24.04 or newer

Install the CUPS development headers and compile:

```sh
sudo apt update
sudo apt install -y cups cups-filters ghostscript nodejs npm python3 \
  build-essential libcups2-dev libcupsimage2-dev
make
```

The equivalent direct compiler command is:

```sh
gcc -O2 -Wall -Wextra -Wpedantic \
  $(cups-config --cflags) raster_to_tspl.c -o raster_to_tspl \
  $(cups-config --libs) -lcupsimage
```

Node.js 18 or newer is required by the bundled PDF renderer. Ubuntu 24.04 and
newer provide a compatible `nodejs` package in the standard repositories.
Ubuntu 22.04 requires Node.js 18 or newer from an additional repository before
this package can be installed.

## Install from source

```sh
make
sudo make install
sudo systemctl restart cups
```

Alternatively, after installing the dependencies, one command can build,
validate, install, detect a single connected USB printer, configure the queue,
and physically print the included ZPL test label:

```sh
sudo make setup METHOD=Direct
```

Calibrate the loaded roll before using the printing form of this command.
The printed 102 × 36 mm label contains a Code 128 `JOHNDOE` barcode with
`JOHN DOE` underneath. To install and configure without consuming a label:

```sh
sudo make setup METHOD=Direct SETUP_TEST=none
```

The setup target deliberately stops if no USB printer or more than one USB
printer is present. If several are connected, select the URI explicitly:

```sh
lpinfo -v | grep -i usb
sudo make setup URI='usb://THE_EXACT_URI_FROM_LPINFO'
```

The setup defaults are a queue named `OCOM_Ubuntu_Driver`, direct thermal
printing, calibrated media tracking, a 102 × 36 mm PDF canvas, speed 5,
darkness 8, and a 1 mm downward raster alignment. The 3 mm gap value is used
only when fixed gap or black-mark tracking is explicitly selected. Horizontal
and vertical alignment can be overridden with `HORIZONTAL` and `VERTICAL`.
Settings can be overridden, for example:

```sh
sudo make setup METHOD=Transfer DARKNESS=10 SPEED=4
```

## Configure the label size

Use `--label-size` after installing the Debian package. A missing unit means
millimetres:

```sh
# These two commands are equivalent.
sudo ocom-t4201-setup --label-size 102x36 --no-test
sudo ocom-t4201-setup --label-size 102x36mm --no-test
```

Other examples:

```sh
sudo ocom-t4201-setup --label-size 80x30mm --no-test
sudo ocom-t4201-setup --label-size 4x6in --no-test
```

When installing from source, pass the CUPS custom media name:

```sh
sudo make setup PAGE_SIZE=Custom.80x30mm SETUP_TEST=none
```

To change an existing queue directly:

```sh
sudo lpadmin -p OCOM_Ubuntu_Driver -o PageSize=Custom.80x30mm
lpoptions -p OCOM_Ubuntu_Driver | tr ' ' '\n' | grep PageSize
```

To override the queue default for only one ZPL or EPL job:

```sh
lp -d OCOM_Ubuntu_Driver \
  -o media=Custom.80x30mm \
  -o document-format=application/vnd.ocom-zpl \
  /path/to/label.zpl
```

CUPS also accepts custom dimensions in inches (`in`), centimetres (`cm`), or
PostScript points when no unit is supplied after `Custom.`. The selected CUPS
size remains authoritative for the PDF and bitmap canvas. ZPL `^PW`/`^LL` and
EPL `q`/`Q` remain logical layout declarations and cannot resize that canvas.
The 25 mm roll core does not change the print geometry.

### Calibrated media tracking

The default `PaperType=Calibrated` mode does not send TSPL `SIZE`, `GAP`, or
`BLINE` commands. It leaves physical feeding and sensor selection at the values
measured by the printer's calibration. Calibrate after loading a different roll
and wait for the ready light before submitting a job.

The package upgrade migrates existing USB queues whose device URI identifies a
T4201. For a custom or network queue that retains the previous `LabelGaps`
choice, switch it explicitly using its exact name from `lpstat -e`:

```sh
sudo lpadmin -p OCOM_Ubuntu_Driver \
  -o PaperType=Calibrated
lpoptions -p OCOM_Ubuntu_Driver | tr ' ' '\n' |
  grep -E '^(PageSize|PaperType|PostAction|copies)='
```

To replace an existing queue with this driver's current PPD and calibrated
default without printing:

```sh
sudo ocom-t4201-setup \
  --queue OCOM_Ubuntu_Driver \
  --media-tracking Calibrated \
  --no-test
```

Only opt into fixed tracking when the adhesive-face height and the physical gap
or black mark have been measured. For an explicit 102 × 36 mm label face with
a 3 mm transmissive gap:

```sh
sudo lpadmin -p OCOM_Ubuntu_Driver \
  -o PageSize=OCOM102x36 \
  -o PaperType=LabelGaps \
  -o GapsHeight=3
```

`LabelMark` selects black-mark tracking and `Continue` selects continuous
media. `PostAction=None` keeps the next label origin at the print head;
`TearOff` deliberately advances it to the tear bar.

Find the printer URI:

```sh
lpinfo -v | grep -i usb
```

Create the queue, replacing the URI with the exact value reported by `lpinfo`:

```sh
sudo lpadmin -p OCOM_Ubuntu_Driver -E \
  -v 'usb://YOUR_LINUX_USB_URI' \
  -P /usr/share/ppd/OCOM_T4201_Linux.ppd
sudo lpoptions -p OCOM_Ubuntu_Driver -o PageSize=OCOM102x36
sudo lpoptions -p OCOM_Ubuntu_Driver -o PaperType=Calibrated
sudo cupsenable OCOM_Ubuntu_Driver
sudo cupsaccept OCOM_Ubuntu_Driver
```

Verify the queue and its defaults:

```sh
lpstat -p -d
lpoptions -p OCOM_Ubuntu_Driver -l
```

## Print a physical driver test

The following command generates a known one-bit CUPS raster page, converts it
with the installed raster-to-TSPL filter, and submits the TSPL through the
configured CUPS USB queue:

```sh
make test-printer
```

This physically prints one label. The command verifies that the queue and
installed filter exist, runs the filter using the configured media tracking,
speed, and darkness, and waits up to 30 seconds for the raw job to leave the
queue. On the 102 × 36 mm label, check that the barcode is complete and
`JOHN DOE` appears underneath.

Use the same overrides as setup when testing a non-default configuration:

```sh
make test-printer METHOD=Transfer DARKNESS=10 SPEED=4
```

## Sample PDF and raw TSPL2 commands

Four printable samples are included:

- `tests/OCOM_T4201_test_label.pdf` is a true 102 × 36 mm PDF that exercises
  CUPS document rendering, the PPD, and the raster-to-TSPL filter.
- `tests/OCOM_T4201_test_commands.tspl` is a readable TSPL2 program containing
  the page setup, border, Code 128 barcode for `JOHNDOE`, `JOHN DOE`
  underneath, and the print command.
- `tests/OCOM_T4201_test_label.zpl` contains the equivalent source label in
  ZPL II.
- `tests/OCOM_T4201_test_label.epl` contains a Code 128 and patient text in
  EPL.

Print the PDF through the complete driver pipeline:

```sh
make test-pdf
```

Render and print the included original command streams through the complete
driver-owned PDF path:

```sh
make test-zpl
make test-epl
```

Send the TSPL2 commands directly to the printer, bypassing document rendering:

```sh
make test-tspl
```

Each test target physically prints one label and waits for the job to leave the
CUPS queue. The TSPL test target converts the sample to CRLF command endings
and applies `METHOD`, `PAPER_TYPE`, `GAP_MM`, `SPEED`, and `DARKNESS`
overrides before printing. In the default calibrated mode it removes the
sample's `SIZE` and `GAP` commands. Fixed tracking is accepted by this raw
fixture only at `PAGE_SIZE=OCOM102x36`; use the PDF, ZPL, or EPL tests for
other sizes. For example:

```sh
make test-tspl METHOD=Transfer SPEED=4 DARKNESS=10
```

To regenerate the PDF from its dependency-free source:

```sh
make sample-pdf
```

## ZPL and EPL input support

The OCBP-T4201 does not receive ZPL or EPL directly. CUPS selects one of these
driver-owned chains from the submitted MIME type:

```text
application/vnd.ocom-zpl ─┐
                          ├─ command-to-PDF → OCOM PDF-to-raster → raster_to_tspl
application/vnd.ocom-epl ─┘
```

The command-to-PDF filter never submits a second CUPS job. It writes filtered
PDF to stdout, and the next driver stage selects the PDF rasterizer supplied by
the installed CUPS version. One original request therefore remains one CUPS
job.

The older direct ZPL-to-TSPL translator remains available as a diagnostic
command, but it is not used by the normal CUPS print path:

```sh
make translate-zpl INPUT=/path/to/label.zpl OUTPUT=/tmp/label.tspl
```

Before sending EPL or ZPL, applications using the Debian package can run
`ocom-t4201-setup --check --queue NAME` with the same queue and CUPS server
as their `lp` command. Check its exit status and display its error when it
fails. The check queries the running scheduler and verifies the OCOM driver
and both command formats without submitting a job. Install or repair the
driver on the host that runs that scheduler.

After setup, either language may be submitted through CUPS:

```sh
lp -d OCOM_Ubuntu_Driver \
  -o document-format=application/vnd.ocom-zpl \
  /path/to/label.zpl

lp -d OCOM_Ubuntu_Driver \
  -o document-format=application/vnd.ocom-epl \
  /path/to/label.epl
```

The PDF renderer supports the ZPL/EPL commands used by the supplied labels,
including:

- Label boundaries, size, home/shift, field origin, and field typesetting:
  `^XA`, `^XZ`, `^PW`, `^LL`, `^LH`, `^LS`, `^LT`, `^FO`, `^FT`
- Built-in fonts, text, and field-block wrapping:
  `^A*`, `^CF`, `^FB`, `^FD`, `^FH`, `^FS`, `^FW`
- Code 128, Code 39, and QR: `^BY`, `^BC`, `^B3`, `^BQ`
- Boxes, lines, circles, and uncompressed ASCII graphics:
  `^GB`, `^GC`, `^GFA`
- Embedded label copies: `^PQ`

The renderer makes the selected CUPS `PageSize` the PDF `MediaBox`, `CropBox`,
`TrimBox`, `BleedBox`, and `ArtBox`, clips every drawing to it, preserves EPL
reference/field coordinates and ZPL label-home/field coordinates, and skips
command-only empty label formats. These rules retain intentional label margins
while preventing oversized logical canvases and setup frames from feeding a
second blank label. Embedded EPL `P` and ZPL `^PQ` copies are expanded into
real PDF label pages.

This is a bounded renderer rather than a complete printer firmware emulator.
Compressed `^GF` graphics, stored/downloaded objects (`~DG`, `^XG`, `^XF`),
advanced field-block typography, and printer-management commands are not
reproduced. Malformed or clipped fields and unsupported graphic encodings
generate CUPS warnings; other unimplemented firmware-management commands may
be ignored because they do not affect the generated PDF.

Print a PDF at its original size (do not select "fit to page"):

```sh
lp -d OCOM_Ubuntu_Driver -o PageSize=OCOM102x36 label.pdf
```

If this is a direct-thermal printer with no ribbon installed, select **Direct
Thermal** in the printer options or use `-o MediaMethod=Direct`.

## Filter behavior

The final filter reads chunked CUPS Raster pages. The PPD requests one-bit `K` raster
data, so CUPS performs normal document rendering and halftoning. Each page is
streamed to a TSPL `BITMAP` command one scan line at a time; it does not retain
the entire page in memory. It also safely accepts 8-bit K/W, RGB, and common
CMY/CMYK raster input for diagnostic use.

In the default calibrated tracking mode, the filter does not emit `SIZE`,
`GAP`, or `BLINE`; the printer's calibrated transport settings remain active.
Explicit `LabelGaps`, `LabelMark`, and `Continue` choices emit the corresponding
TSPL media commands.

The filter reads saved PPD choices as well as per-job options. Horizontal and
vertical offsets are applied directly to raster pixels inside the unchanged
label canvas, with white padding and edge clipping. It keeps `REFERENCE 0,0`
so printer firmware cannot ignore or double-apply the alignment.

The standard CUPS invocation is:

```text
raster_to_tspl job-id user title copies options [raster-file]
```

For local filter testing, a CUPS raster stream may also be piped directly to
stdin.
