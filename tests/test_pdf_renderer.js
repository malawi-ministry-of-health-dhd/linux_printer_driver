'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');
const { spawnSync } = require('node:child_process');

const {
  MAX_COMMAND_BYTES,
  expandEmbeddedCopies,
  languageFromInvocation,
  mediaFromPageSize,
  pageSizeFromOptions,
} = require('../pdf-renderer/cups-command-to-pdf');
const { renderEplToPdf } = require('../pdf-renderer/epl-to-pdf');
const { renderZplToPdf } = require('../pdf-renderer/zpl-to-pdf');

const projectRoot = path.resolve(__dirname, '..');
const cli = path.join(projectRoot, 'pdf-renderer', 'cups-command-to-pdf.js');
const pdfToRasterAdapter = path.join(
  projectRoot,
  'filters',
  'ocom_pdf_to_raster',
);
const eplSample = fs.readFileSync(
  path.join(__dirname, 'OCOM_T4201_test_label.epl'),
  'utf8',
);
const zplSample = fs.readFileSync(
  path.join(__dirname, 'OCOM_T4201_test_label.zpl'),
  'utf8',
);

function assertExactOneLabelPdf(pdf) {
  const text = pdf.toString('latin1');
  assert.equal(pdf.subarray(0, 5).toString('ascii'), '%PDF-');
  assert.equal((text.match(/\/Type \/Page\b/g) || []).length, 1);
  for (const box of ['MediaBox', 'CropBox', 'TrimBox', 'BleedBox', 'ArtBox']) {
    assert.match(
      text,
      new RegExp(`/${box} \\[0 0 289\\.133858 102\\.047244\\]`),
    );
  }
  assert.match(text, /0 0 289\.133858 102\.047244 re\s+W n/);
}

function pdfPageCount(pdf) {
  return (pdf.toString('latin1').match(/\/Type \/Page\b/g) || []).length;
}

test('parses the configured CUPS media instead of the EPL or ZPL canvas', () => {
  assert.equal(pageSizeFromOptions(''), 'OCOM102x36');
  assert.equal(
    pageSizeFromOptions(
      'copies=1 PageSize=OCOM102x36 PaperType=LabelGaps GapsHeight=3',
    ),
    'OCOM102x36',
  );
  assert.deepEqual(mediaFromPageSize('OCOM102x36'), {
    pageSize: 'OCOM102x36',
    widthMm: 102,
    heightMm: 36,
    widthDots: 815,
    heightDots: 288,
    dpi: 203,
  });
  assert.deepEqual(
    mediaFromPageSize('Custom.102x36mm'),
    {
      pageSize: 'Custom.102x36mm',
      widthMm: 102,
      heightMm: 36,
      widthDots: 815,
      heightDots: 288,
      dpi: 203,
    },
  );
  assert.deepEqual(mediaFromPageSize('w288h113'), {
    pageSize: 'w288h113',
    widthMm: 101.6,
    heightMm: 113 * 25.4 / 72,
    widthDots: 812,
    heightDots: 319,
    dpi: 203,
  });
  const custom = mediaFromPageSize('Custom.80x30mm');
  assert.equal(custom.widthDots, 639);
  assert.equal(custom.heightDots, 240);
});

test('detects the language-specific OCOM MIME type', () => {
  assert.equal(
    languageFromInvocation('ocom_zpl_to_pdf', {
      CONTENT_TYPE: 'application/vnd.ocom-zpl',
    }),
    'ZPL',
  );
  assert.equal(
    languageFromInvocation('ocom_epl_to_pdf', {
      CONTENT_TYPE: 'application/vnd.ocom-epl',
    }),
    'EPL',
  );
});

test('expands embedded language copies into real PDF label pages', async () => {
  const zpl = expandEmbeddedCopies(
    '^XA^FO0,0^FDONE^FS^PQ2^XZ',
    'ZPL',
  );
  assert.equal((zpl.match(/\^XA/g) || []).length, 2);
  assert.doesNotMatch(zpl, /\^PQ2/);

  const epl = expandEmbeddedCopies(
    'N\nA0,0,0,3,1,1,N,"ONE"\nP2,3\n',
    'EPL',
  );
  assert.equal((epl.match(/^N$/gm) || []).length, 6);
  assert.doesNotMatch(epl, /^P2,3$/m);

  const media = mediaFromPageSize('OCOM102x36');
  const renderedZpl = await renderZplToPdf(zpl, media);
  const renderedEpl = await renderEplToPdf(epl, media);
  const directEpl = await renderEplToPdf(
    'N\nA0,0,0,3,1,1,N,"ONE"\nP2,3\n',
    media,
  );
  assert.equal(renderedZpl.pages, 2);
  assert.equal(renderedZpl.copies, 1);
  assert.equal(pdfPageCount(renderedZpl.pdf), 2);
  assert.equal(renderedEpl.pages, 6);
  assert.equal(renderedEpl.copies, 1);
  assert.equal(pdfPageCount(renderedEpl.pdf), 6);
  assert.equal(directEpl.pages, 1);
  assert.equal(directEpl.copies, 6);
});

test('rejects oversized source and projected copy expansion before repeating it', () => {
  assert.throws(
    () => expandEmbeddedCopies('X'.repeat(MAX_COMMAND_BYTES + 1), 'ZPL'),
    /ZPL source exceeds the .* command-stream limit/,
  );

  const payload = 'X'.repeat(6 * 1024);
  assert.throws(
    () => expandEmbeddedCopies(
      `^XA^FO0,0^FD${payload}^FS^PQ999^XZ`,
      'ZPL',
    ),
    /Expanded command stream exceeds the .*byte limit/,
  );
  assert.throws(
    () => expandEmbeddedCopies(
      `N\nA0,0,0,3,1,1,N,"${payload}"\nP999\n`,
      'EPL',
    ),
    /Expanded command stream exceeds the .*byte limit/,
  );
  assert.throws(
    () => expandEmbeddedCopies(
      'N\nA0,0,0,3,1,1,N,"TOO MANY"\nP500,2\n',
      'EPL',
    ),
    /requests more than 999 labels/,
  );
});

test('caps a CUPS command stream while reading stdin and keeps stdout empty', () => {
  const result = spawnSync(
    process.execPath,
    [
      cli,
      '1',
      'test-user',
      'Oversized OCOM test',
      '1',
      'PageSize=OCOM102x36',
    ],
    {
      env: {
        ...process.env,
        CONTENT_TYPE: 'application/vnd.ocom-zpl',
      },
      input: Buffer.alloc(MAX_COMMAND_BYTES + 1, 0x58),
      maxBuffer: 10 * 1024 * 1024,
    },
  );

  assert.equal(result.status, 1);
  assert.equal(result.stdout.length, 0);
  assert.match(
    result.stderr.toString(),
    /Command source exceeds the .* command-stream limit/,
  );
});

test('PDF-to-raster adapter supports cups-filters 1.x and 2.x via stdin', () => {
  for (const rasterizer of ['gstoraster', 'universal']) {
    const serverBin = fs.mkdtempSync(
      path.join(os.tmpdir(), `ocom-${rasterizer}-`),
    );
    const filterDir = path.join(serverBin, 'filter');
    fs.mkdirSync(filterDir);
    fs.writeFileSync(
      path.join(filterDir, rasterizer),
      [
        '#!/bin/sh',
        `printf 'rasterizer=${rasterizer} type=%s argc=%s file=%s\\n' \\`,
        '  "$CONTENT_TYPE" "$#" "${6:-}"',
        'cat',
      ].join('\n'),
      { mode: 0o755 },
    );

    try {
      const pdf = Buffer.from('%PDF-1.4\nadapter-test\n%%EOF\n');
      const result = spawnSync(
        '/bin/sh',
        [
          pdfToRasterAdapter,
          '1',
          'test-user',
          'OCOM adapter test',
          '1',
          'PageSize=OCOM102x36',
          '/tmp/original-command-stream.zpl',
        ],
        {
          env: {
            ...process.env,
            CONTENT_TYPE: 'application/vnd.ocom-zpl',
            CUPS_SERVERBIN: serverBin,
          },
          input: pdf,
        },
      );

      assert.equal(result.status, 0, result.stderr.toString());
      const separator = result.stdout.indexOf(0x0a);
      assert.equal(
        result.stdout.subarray(0, separator).toString(),
        `rasterizer=${rasterizer} type=application/pdf argc=5 file=`,
      );
      assert.deepEqual(result.stdout.subarray(separator + 1), pdf);
    } finally {
      fs.rmSync(serverBin, { recursive: true, force: true });
    }
  }
});

test('renders both command languages at their supplied coordinates on one exact-size label', async () => {
  const media = mediaFromPageSize('OCOM102x36');
  const epl = await renderEplToPdf(eplSample, media);
  const zpl = await renderZplToPdf(zplSample, media);
  const eplText = epl.pdf.toString('latin1');
  const zplText = zpl.pdf.toString('latin1');

  assert.equal(epl.pages, 1);
  assert.equal(epl.copies, 1);
  assert.deepEqual(epl.contentOrigins, [{ x: 35, y: 30 }]);
  assert.match(eplText, /1 0 0 1 12\.413793 86\.944978 Tm/);
  assert.match(
    eplText,
    /\d+(?:\.\d+)? 0 0 -\d+(?:\.\d+)? 17\.73399 81\.576355 cm/,
  );
  assertExactOneLabelPdf(epl.pdf);

  assert.equal(zpl.pages, 1);
  assert.equal(zpl.copies, 1);
  assert.deepEqual(zpl.contentOrigins, [{ x: 8, y: 8 }]);
  assert.match(zplText, /2\.837438 2\.837438 \d+(?:\.\d+)? \d+(?:\.\d+)? re/);
  assertExactOneLabelPdf(zpl.pdf);
});

test('rejects ZPL formats that cannot put ink on the configured label', async () => {
  const media = mediaFromPageSize('OCOM102x36');
  const nonPrintingFormats = [
    '^XA^FO0,0^GFA^XZ',
    '^XA^ZZunsupported^XZ',
    '^XA^FO0,0^GB20,20,2,W^FS^XZ',
    '^XA^FO0,0^GB0,0,1,B^FS^FO999,999^FDOUTSIDE^FS^XZ',
  ];

  for (const zpl of nonPrintingFormats) {
    await assert.rejects(
      renderZplToPdf(zpl, media),
      /No ZPL label format contained anything to print/,
    );
  }
});

test('rejects EPL formats that cannot put ink on the configured label', async () => {
  const media = mediaFromPageSize('OCOM102x36');
  const nonPrintingFormats = [
    'N\nA1,1\nP1\n',
    'N\nB0,0,0,ZZ,2,2,20,N,"ABC"\nP1\n',
    'N\nA0,0,0,3,1,1,N,"   "\nP1\n',
    'N\nLO0,0,0,0\nA999,999,0,3,1,1,N,"OUTSIDE"\nP1\n',
  ];

  for (const epl of nonPrintingFormats) {
    await assert.rejects(
      renderEplToPdf(epl, media),
      /No EPL label format contained anything to print/,
    );
  }
});

test('CUPS filter invocation writes only PDF bytes to stdout', () => {
  for (const [mimeType, sample] of [
    ['application/vnd.ocom-zpl', 'OCOM_T4201_test_label.zpl'],
    ['application/vnd.ocom-epl', 'OCOM_T4201_test_label.epl'],
  ]) {
    const result = spawnSync(
      process.execPath,
      [
        cli,
        '1',
        'test-user',
        'OCOM test',
        '1',
        'PageSize=OCOM102x36 PaperType=LabelGaps GapsHeight=3',
        path.join(__dirname, sample),
      ],
      {
        env: {
          ...process.env,
          CONTENT_TYPE: mimeType,
        },
        maxBuffer: 10 * 1024 * 1024,
      },
    );

    assert.equal(result.status, 0, result.stderr.toString());
    assert.equal(result.stdout.subarray(0, 5).toString('ascii'), '%PDF-');
    assertExactOneLabelPdf(result.stdout);
  }
});
