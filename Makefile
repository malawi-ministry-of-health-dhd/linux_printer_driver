SHELL := /bin/sh

CC ?= gcc
NODE ?= node
NPM ?= npm
PYTHON ?= python3
CUPS_CONFIG ?= cups-config
CFLAGS ?= -O2
CPPFLAGS += $(shell $(CUPS_CONFIG) --cflags)
CFLAGS += -Wall -Wextra -Wpedantic
LDLIBS += $(shell $(CUPS_CONFIG) --libs) -lcupsimage

QUEUE ?= OCOM_Ubuntu_Driver
URI ?=
METHOD ?= Direct
PAGE_SIZE ?= OCOM102x36
PAPER_TYPE ?= Calibrated
GAP_MM ?= 3
SPEED ?= 5
DARKNESS ?= 8
POST_ACTION ?= None
HORIZONTAL ?= 0mm
VERTICAL ?= 1mm
SETUP_TEST ?= zpl
INPUT ?= tests/OCOM_T4201_test_label.zpl
OUTPUT ?= /tmp/OCOM_T4201_translated.tspl
VERSION ?= 1.1.6
DEB_PLATFORM ?= linux/amd64
DEB_IMAGE ?= node:20-bullseye

CUPS_SERVERBIN ?= $(shell $(CUPS_CONFIG) --serverbin 2>/dev/null || printf '%s' /usr/lib/cups)
FILTER_DIR ?= $(CUPS_SERVERBIN)/filter
PPD_DIR ?= /usr/share/ppd
MIME_DIR ?= /usr/share/cups/mime
PPD_PATH := $(abspath OCOM_T4201_Linux.ppd)
TEST_RASTER_GENERATOR := $(abspath tests/generate_test_raster)
SAMPLE_PDF := $(abspath tests/OCOM_T4201_test_label.pdf)
SAMPLE_TSPL := $(abspath tests/OCOM_T4201_test_commands.tspl)
SAMPLE_ZPL := $(abspath tests/OCOM_T4201_test_label.zpl)
PDF_RENDERER_DIR := $(abspath pdf-renderer)
OCOM_SUPPORT_DIR ?= /usr/lib/ocom-t4201
PDF_RENDERER_INSTALL_DIR ?= $(OCOM_SUPPORT_DIR)/pdf-renderer
QUEUE_CHECK := $(abspath build/check-printer)
SAMPLE_EPL := $(abspath tests/OCOM_T4201_test_label.epl)

.NOTPARALLEL:
.PHONY: all check clean configure deb deb-docker help install package-version pdf-renderer-deps sample-pdf restart-cups setup test-epl test-pdf test-printer test-tspl test-zpl translate-zpl

all: raster_to_tspl build/check-printer

raster_to_tspl: raster_to_tspl.c
	$(CC) $(CPPFLAGS) $(CFLAGS) $< -o $@ $(LDFLAGS) $(LDLIBS)

build/check-printer: check_printer.c
	mkdir -p build
	$(CC) $(CPPFLAGS) $(CFLAGS) $< -o $@ $(LDFLAGS) $(LDLIBS)

tests/generate_test_raster: tests/generate_test_raster.c
	$(CC) $(CPPFLAGS) $(CFLAGS) $< -o $@ $(LDFLAGS) $(LDLIBS)

pdf-renderer/node_modules/.package-lock.json: pdf-renderer/package.json pdf-renderer/package-lock.json
	cd pdf-renderer && $(NPM) ci --ignore-scripts --no-audit --no-fund

pdf-renderer-deps: pdf-renderer/node_modules/.package-lock.json

check: all tests/generate_test_raster pdf-renderer-deps
	./raster_to_tspl </dev/null 2>/dev/null; test $$? -eq 1
	./tests/generate_test_raster | ./raster_to_tspl >/dev/null
	./tests/test_raster_filter.sh
	$(PYTHON) -m unittest tests/test_zpl_translator.py
	$(NODE) --test tests/test_pdf_renderer.js
	for script in scripts/*.sh scripts/ocom-t4201-setup packaging/debian/postinst packaging/debian/postrm tests/test_cups_package.sh; do sh -n "$$script" || exit; done
	./tests/test_auto_setup.sh
	./tests/test_postinst.sh
	cupstestppd -q -I filters OCOM_T4201_Linux.ppd

deb: check
	VERSION="$(VERSION)" ./scripts/build-deb.sh

deb-docker:
	VERSION="$(VERSION)" DEB_PLATFORM="$(DEB_PLATFORM)" DEB_IMAGE="$(DEB_IMAGE)" \
	./scripts/build-deb-docker.sh

package-version:
	@printf '%s\n' "$(VERSION)"

install: all zpl_to_tspl.py pdf-renderer-deps OCOM_T4201_Linux.ppd mime/ocom-zpl.types mime/ocom-zpl.convs
	install -d -o root -g root -m 0755 "$(FILTER_DIR)" "$(PPD_DIR)" "$(MIME_DIR)" "$(OCOM_SUPPORT_DIR)" "$(PDF_RENDERER_INSTALL_DIR)"
	install -o root -g root -m 0755 "$(QUEUE_CHECK)" "$(OCOM_SUPPORT_DIR)/check-printer"
	install -o root -g root -m 0755 raster_to_tspl "$(FILTER_DIR)/raster_to_tspl"
	install -o root -g root -m 0755 zpl_to_tspl.py "$(FILTER_DIR)/zpl_to_tspl"
	install -o root -g root -m 0755 filters/ocom_zpl_to_pdf "$(FILTER_DIR)/ocom_zpl_to_pdf"
	install -o root -g root -m 0755 filters/ocom_epl_to_pdf "$(FILTER_DIR)/ocom_epl_to_pdf"
	install -o root -g root -m 0755 filters/ocom_pdf_to_raster "$(FILTER_DIR)/ocom_pdf_to_raster"
	install -o root -g root -m 0755 pdf-renderer/cups-command-to-pdf.js "$(PDF_RENDERER_INSTALL_DIR)/cups-command-to-pdf.js"
	install -o root -g root -m 0644 pdf-renderer/zpl-to-pdf.js "$(PDF_RENDERER_INSTALL_DIR)/zpl-to-pdf.js"
	install -o root -g root -m 0644 pdf-renderer/epl-to-pdf.js "$(PDF_RENDERER_INSTALL_DIR)/epl-to-pdf.js"
	install -o root -g root -m 0644 pdf-renderer/package.json pdf-renderer/package-lock.json "$(PDF_RENDERER_INSTALL_DIR)/"
	rm -rf "$(PDF_RENDERER_INSTALL_DIR)/node_modules"
	cp -R pdf-renderer/node_modules "$(PDF_RENDERER_INSTALL_DIR)/node_modules"
	chown -R root:root "$(PDF_RENDERER_INSTALL_DIR)/node_modules"
	install -o root -g root -m 0644 OCOM_T4201_Linux.ppd "$(PPD_DIR)/OCOM_T4201_Linux.ppd"
	install -o root -g root -m 0644 mime/ocom-zpl.types "$(MIME_DIR)/ocom-zpl.types"
	install -o root -g root -m 0644 mime/ocom-zpl.convs "$(MIME_DIR)/ocom-zpl.convs"

restart-cups:
	@if command -v systemctl >/dev/null 2>&1; then \
		systemctl enable --now cups; \
		systemctl restart cups; \
	elif command -v service >/dev/null 2>&1; then \
		service cups restart; \
	else \
		echo "ERROR: unable to find systemctl or service" >&2; \
		exit 1; \
	fi

configure: build/check-printer
	QUEUE="$(QUEUE)" URI="$(URI)" METHOD="$(METHOD)" \
	PAGE_SIZE="$(PAGE_SIZE)" PAPER_TYPE="$(PAPER_TYPE)" GAP_MM="$(GAP_MM)" \
	SPEED="$(SPEED)" DARKNESS="$(DARKNESS)" POST_ACTION="$(POST_ACTION)" \
	HORIZONTAL="$(HORIZONTAL)" VERTICAL="$(VERTICAL)" \
	PPD_PATH="$(PPD_PATH)" OCOM_CHECK_PRINTER="$(QUEUE_CHECK)" \
	./scripts/configure-printer.sh

setup: all check install restart-cups configure
	@echo "Configured CUPS queue: $(QUEUE)"
	@case "$(SETUP_TEST)" in \
	  zpl) \
	    echo "Printing the ZPL-to-PDF-to-TSPL test label..."; \
	    $(MAKE) --no-print-directory test-zpl ;; \
	  none) \
	    echo "Skipping the physical test print (SETUP_TEST=none)." ;; \
	  *) \
	    echo "ERROR: SETUP_TEST must be zpl or none" >&2; \
	    exit 1 ;; \
	esac

test-printer: tests/generate_test_raster
	QUEUE="$(QUEUE)" METHOD="$(METHOD)" PAGE_SIZE="$(PAGE_SIZE)" \
	PAPER_TYPE="$(PAPER_TYPE)" GAP_MM="$(GAP_MM)" SPEED="$(SPEED)" \
	DARKNESS="$(DARKNESS)" POST_ACTION="$(POST_ACTION)" \
	HORIZONTAL="$(HORIZONTAL)" VERTICAL="$(VERTICAL)" \
	FILTER_PATH="$(FILTER_DIR)/raster_to_tspl" \
	RASTER_GENERATOR="$(TEST_RASTER_GENERATOR)" ./scripts/test-printer.sh

sample-pdf:
	$(NODE) scripts/generate-test-pdf.js "$(SAMPLE_PDF)"

test-pdf:
	QUEUE="$(QUEUE)" METHOD="$(METHOD)" PAGE_SIZE="$(PAGE_SIZE)" \
	PAPER_TYPE="$(PAPER_TYPE)" GAP_MM="$(GAP_MM)" SPEED="$(SPEED)" \
	DARKNESS="$(DARKNESS)" POST_ACTION="$(POST_ACTION)" \
	HORIZONTAL="$(HORIZONTAL)" VERTICAL="$(VERTICAL)" \
	SAMPLE_FILE="$(SAMPLE_PDF)" \
	./scripts/print-sample.sh pdf

test-tspl:
	QUEUE="$(QUEUE)" METHOD="$(METHOD)" PAGE_SIZE="$(PAGE_SIZE)" \
	PAPER_TYPE="$(PAPER_TYPE)" GAP_MM="$(GAP_MM)" \
	SPEED="$(SPEED)" DARKNESS="$(DARKNESS)" POST_ACTION="$(POST_ACTION)" \
	SAMPLE_FILE="$(SAMPLE_TSPL)" \
	./scripts/print-sample.sh tspl

test-zpl: build/check-printer
	QUEUE="$(QUEUE)" METHOD="$(METHOD)" PAGE_SIZE="$(PAGE_SIZE)" \
	PAPER_TYPE="$(PAPER_TYPE)" GAP_MM="$(GAP_MM)" SPEED="$(SPEED)" \
	DARKNESS="$(DARKNESS)" POST_ACTION="$(POST_ACTION)" \
	HORIZONTAL="$(HORIZONTAL)" VERTICAL="$(VERTICAL)" \
	SAMPLE_FILE="$(SAMPLE_ZPL)" OCOM_CHECK_PRINTER="$(QUEUE_CHECK)" \
	./scripts/print-sample.sh zpl

test-epl: build/check-printer
	QUEUE="$(QUEUE)" METHOD="$(METHOD)" PAGE_SIZE="$(PAGE_SIZE)" \
	PAPER_TYPE="$(PAPER_TYPE)" GAP_MM="$(GAP_MM)" SPEED="$(SPEED)" \
	DARKNESS="$(DARKNESS)" POST_ACTION="$(POST_ACTION)" \
	HORIZONTAL="$(HORIZONTAL)" VERTICAL="$(VERTICAL)" \
	SAMPLE_FILE="$(SAMPLE_EPL)" OCOM_CHECK_PRINTER="$(QUEUE_CHECK)" \
	./scripts/print-sample.sh epl

translate-zpl:
	@test -r "$(INPUT)" || { echo "ERROR: cannot read INPUT=$(INPUT)" >&2; exit 1; }
	$(PYTHON) zpl_to_tspl.py "$(INPUT)" > "$(OUTPUT)"
	@echo "Translated $(INPUT) -> $(OUTPUT)"

help:
	@echo "make                         Build the raster_to_tspl filter"
	@echo "make deb                     Build a .deb on Debian/Ubuntu"
	@echo "make deb-docker              Build an amd64 .deb using Docker"
	@echo "sudo make setup              Install/configure, then print the sample ZPL label"
	@echo "sudo make setup SETUP_TEST=none  Install/configure without physical printing"
	@echo "sudo make setup PAGE_SIZE=Custom.80x30mm  Configure an 80 x 30 mm label"
	@echo "make test-printer            Test raster filter and USB connection"
	@echo "make test-pdf                Print the sample PDF through the driver"
	@echo "make test-tspl               Send readable TSPL2 commands directly"
	@echo "make test-zpl                Render ZPL to PDF and print one label"
	@echo "make test-epl                Render and print the sample EPL through PDF"
	@echo "make translate-zpl INPUT=... OUTPUT=...  Translate ZPL without printing"
	@echo "make sample-pdf              Regenerate the sample PDF using Node.js"
	@echo "sudo make configure URI=...  Configure using an explicit USB URI"
	@echo
	@echo "Overrides: QUEUE, URI, METHOD, PAGE_SIZE, PAPER_TYPE, GAP_MM, SPEED, DARKNESS, POST_ACTION, HORIZONTAL, VERTICAL, SETUP_TEST"

clean:
	rm -f raster_to_tspl build/check-printer tests/generate_test_raster
