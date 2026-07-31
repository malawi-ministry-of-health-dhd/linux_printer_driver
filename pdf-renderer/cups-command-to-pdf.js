#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const path = require('node:path');

const { renderZplToPdf } = require('./zpl-to-pdf');
const { eplPrintQuantity, renderEplToPdf } = require('./epl-to-pdf');

const DEFAULT_PAGE_SIZE = 'OCOM102x36';
const DEFAULT_MEDIA = Object.freeze({
  pageSize: DEFAULT_PAGE_SIZE,
  widthMm: 102,
  heightMm: 36,
  widthDots: 815,
  heightDots: 288,
  dpi: 203,
});
const MAX_EXPANDED_LABELS = 999;
const MAX_COMMAND_BYTES = 5 * 1024 * 1024;
const READ_CHUNK_BYTES = 64 * 1024;

function integer(value, fallback = 0) {
  const parsed = Number.parseInt(String(value ?? '').trim(), 10);
  return Number.isFinite(parsed) ? parsed : fallback;
}

function commandByteLength(commands) {
  return Buffer.byteLength(String(commands), 'utf8');
}

function enforceCommandSize(byteLength, description) {
  if (byteLength > MAX_COMMAND_BYTES) {
    throw new RangeError(
      `${description} exceeds the ${MAX_COMMAND_BYTES}-byte command-stream limit`,
    );
  }
}

function mediaFromPageSize(pageSize) {
  const value = String(pageSize || DEFAULT_PAGE_SIZE).split(',', 1)[0];
  let match = value.match(/^w(\d+(?:\.\d+)?)h(\d+(?:\.\d+)?)$/i);
  if (match) {
    const widthPoints = Number(match[1]);
    const heightPoints = Number(match[2]);
    return {
      pageSize: value,
      widthMm: widthPoints * 25.4 / 72,
      heightMm: heightPoints * 25.4 / 72,
      widthDots: Math.round(widthPoints * 203 / 72),
      heightDots: Math.round(heightPoints * 203 / 72),
      dpi: 203,
    };
  }

  match = value.match(
    /^Custom\.(\d+(?:\.\d+)?)x(\d+(?:\.\d+)?)(mm|cm|in|pt)?$/i,
  );
  if (match) {
    const units = (match[3] || 'pt').toLowerCase();
    const scaleToMm = {
      mm: 1,
      cm: 10,
      in: 25.4,
      pt: 25.4 / 72,
    }[units];
    const widthMm = Number(match[1]) * scaleToMm;
    const heightMm = Number(match[2]) * scaleToMm;
    if (widthMm <= 0 || heightMm <= 0) {
      throw new TypeError('CUPS PageSize dimensions must be greater than zero');
    }
    return {
      pageSize: value,
      widthMm,
      heightMm,
      widthDots: Math.round(widthMm * 203 / 25.4),
      heightDots: Math.round(heightMm * 203 / 25.4),
      dpi: 203,
    };
  }

  const named = {
    ocom102x36: DEFAULT_MEDIA,
    w288h113: {
      pageSize: 'w288h113',
      widthMm: 101.6,
      heightMm: 113 * 25.4 / 72,
      widthDots: 812,
      heightDots: 319,
      dpi: 203,
    },
    w288h108: {
      pageSize: 'w288h108',
      widthMm: 101.6,
      heightMm: 38.1,
      widthDots: 812,
      heightDots: 305,
      dpi: 203,
    },
    w144h288: {
      pageSize: 'w144h288',
      widthMm: 50.8,
      heightMm: 101.6,
      widthDots: 406,
      heightDots: 812,
      dpi: 203,
    },
    w144h360: {
      pageSize: 'w144h360',
      widthMm: 50.8,
      heightMm: 127,
      widthDots: 406,
      heightDots: 1015,
      dpi: 203,
    },
    w216h288: {
      pageSize: 'w216h288',
      widthMm: 76.2,
      heightMm: 101.6,
      widthDots: 609,
      heightDots: 812,
      dpi: 203,
    },
    w216h432: {
      pageSize: 'w216h432',
      widthMm: 76.2,
      heightMm: 152.4,
      widthDots: 609,
      heightDots: 1218,
      dpi: 203,
    },
    w288h288: {
      pageSize: 'w288h288',
      widthMm: 101.6,
      heightMm: 101.6,
      widthDots: 812,
      heightDots: 812,
      dpi: 203,
    },
    w288h432: {
      pageSize: 'w288h432',
      widthMm: 101.6,
      heightMm: 152.4,
      widthDots: 812,
      heightDots: 1218,
      dpi: 203,
    },
  }[value.toLowerCase()];

  if (!named) {
    process.stderr.write(
      `WARNING: Unknown CUPS PageSize ${value}; using ${DEFAULT_PAGE_SIZE}\n`,
    );
    return { ...DEFAULT_MEDIA };
  }
  return { ...named };
}

function pageSizeFromOptions(options) {
  const text = String(options || '');
  for (const optionName of ['PageSize', 'media']) {
    const match = text.match(
      new RegExp(`(?:^|\\s)${optionName}=([^\\s]+)`, 'i'),
    );
    if (match) return match[1].split(',', 1)[0];
  }
  return DEFAULT_PAGE_SIZE;
}

function languageFromInvocation(executable, environment = process.env) {
  const explicit = String(environment.OCOM_COMMAND_LANGUAGE || '').toUpperCase();
  if (['ZPL', 'EPL'].includes(explicit)) return explicit;
  const contentType = String(
    environment.CONTENT_TYPE || environment.FINAL_CONTENT_TYPE || '',
  ).toLowerCase();
  const name = path.basename(executable).toLowerCase();
  if (contentType === 'application/vnd.ocom-epl' || name.includes('epl')) {
    return 'EPL';
  }
  if (contentType === 'application/vnd.ocom-zpl' || name.includes('zpl')) {
    return 'ZPL';
  }
  throw new TypeError(
    'Could not determine whether the CUPS command stream is ZPL or EPL',
  );
}

function repeatLabel(
  label,
  copies,
  runningTotal,
  byteBudget = MAX_COMMAND_BYTES,
  trimFinalNewline = false,
) {
  const count = Math.max(1, Math.min(MAX_EXPANDED_LABELS, integer(copies, 1)));
  if (runningTotal + count > MAX_EXPANDED_LABELS) {
    throw new RangeError(
      `The command stream requests more than ${MAX_EXPANDED_LABELS} labels`,
    );
  }
  const finalUnit = trimFinalNewline && label.endsWith('\n')
    ? label.slice(0, -1)
    : label;
  const repeatedBytes = commandByteLength(label) * Math.max(0, count - 1)
    + commandByteLength(finalUnit);
  if (repeatedBytes > byteBudget) {
    throw new RangeError(
      `Expanded command stream exceeds the ${MAX_COMMAND_BYTES}-byte limit`,
    );
  }
  return {
    text: count === 1 ? finalUnit : label.repeat(count - 1) + finalUnit,
    total: runningTotal + count,
    bytes: repeatedBytes,
  };
}

function expandZplCopies(zpl) {
  const source = String(zpl);
  let projectedBytes = commandByteLength(source);
  enforceCommandSize(projectedBytes, 'ZPL source');
  let labels = 0;
  return source.replace(/\^XA[\s\S]*?\^XZ/gi, label => {
    let copies = 1;
    for (const match of label.matchAll(/\^PQ(\d+)(?:,[^^~]*)?/gi)) {
      copies = integer(match[1], 1);
    }
    const normalized = label.replace(/\^PQ\d+(?:,[^^~]*)?/gi, '^PQ1');
    const retainedBytes = projectedBytes - commandByteLength(label);
    const repeated = repeatLabel(
      normalized,
      copies,
      labels,
      MAX_COMMAND_BYTES - retainedBytes,
    );
    projectedBytes = retainedBytes + repeated.bytes;
    labels = repeated.total;
    return repeated.text;
  });
}

function expandEplCopies(epl) {
  const source = String(epl);
  enforceCommandSize(commandByteLength(source), 'EPL source');
  const lines = source
    .replace(/\r\n?/g, '\n')
    .split('\n');
  const output = [];
  let outputBytes = 0;
  let format = null;
  let labels = 0;

  function pushOutput(text) {
    const separatorBytes = output.length ? 1 : 0;
    const projectedBytes = outputBytes + separatorBytes + commandByteLength(text);
    enforceCommandSize(projectedBytes, 'Expanded command stream');
    output.push(text);
    outputBytes = projectedBytes;
  }

  function finishFormat() {
    if (!format) return;
    const printIndex = format.findIndex(line => /^P\d+(?:,\d+)?$/i.test(line.trim()));
    if (printIndex < 0) {
      for (const line of format) pushOutput(line);
      format = null;
      return;
    }
    const copies = eplPrintQuantity(
      format[printIndex],
      MAX_EXPANDED_LABELS,
    );
    const normalized = [...format];
    normalized[printIndex] = 'P1';
    const separatorBytes = output.length ? 1 : 0;
    const repeated = repeatLabel(
      `${normalized.join('\n')}\n`,
      copies,
      labels,
      MAX_COMMAND_BYTES - outputBytes - separatorBytes,
      true,
    );
    labels = repeated.total;
    pushOutput(repeated.text);
    format = null;
  }

  for (const line of lines) {
    if (/^N$/i.test(line.trim())) {
      finishFormat();
      format = [line];
    } else if (format) {
      format.push(line);
      if (/^P\d+(?:,\d+)?$/i.test(line.trim())) finishFormat();
    } else {
      pushOutput(line);
    }
  }
  finishFormat();
  return output.join('\n');
}

function readCommandInput(filename) {
  const fd = filename ? fs.openSync(filename, 'r') : 0;
  const shouldClose = Boolean(filename);
  const chunks = [];
  const buffer = Buffer.allocUnsafe(READ_CHUNK_BYTES);
  let total = 0;

  try {
    for (;;) {
      const bytesRead = fs.readSync(fd, buffer, 0, buffer.length, null);
      if (!bytesRead) break;
      enforceCommandSize(total + bytesRead, 'Command source');
      chunks.push(Buffer.from(buffer.subarray(0, bytesRead)));
      total += bytesRead;
    }
  } finally {
    if (shouldClose) fs.closeSync(fd);
  }
  return Buffer.concat(chunks, total);
}

function expandEmbeddedCopies(commands, language) {
  return language === 'EPL'
    ? expandEplCopies(commands)
    : expandZplCopies(commands);
}

function parseInvocation(argv, executable, environment = process.env) {
  if (argv[0] === '--language') {
    const language = String(argv[1] || '').toUpperCase();
    if (!['ZPL', 'EPL'].includes(language)) {
      throw new TypeError('--language must be ZPL or EPL');
    }
    let pageSize = DEFAULT_PAGE_SIZE;
    let filename = null;
    for (let index = 2; index < argv.length; index += 1) {
      if (argv[index] === '--page-size') {
        pageSize = argv[index + 1];
        index += 1;
      } else {
        filename = argv[index];
      }
    }
    return { language, pageSize, filename };
  }

  if (argv.length < 5) {
    throw new TypeError(
      'usage: filter job-id user title copies options [command-file]',
    );
  }
  return {
    language: languageFromInvocation(executable, environment),
    pageSize: pageSizeFromOptions(argv[4]),
    filename: argv[5] || null,
  };
}

async function main() {
  const invocation = parseInvocation(
    process.argv.slice(2),
    process.argv[1],
    process.env,
  );
  const input = readCommandInput(invocation.filename);
  const commands = input.toString('utf8').replace(/^\uFEFF/, '');
  const expanded = expandEmbeddedCopies(commands, invocation.language);
  const media = mediaFromPageSize(invocation.pageSize);
  const rendered = invocation.language === 'EPL'
    ? await renderEplToPdf(expanded, media)
    : await renderZplToPdf(expanded, media);

  for (const warning of rendered.warnings) {
    process.stderr.write(`WARNING: ${warning}\n`);
  }
  process.stdout.write(rendered.pdf);
}

if (require.main === module) {
  main().catch(error => {
    process.stderr.write(`ERROR: ${error.message}\n`);
    process.exitCode = 1;
  });
}

module.exports = {
  DEFAULT_MEDIA,
  DEFAULT_PAGE_SIZE,
  MAX_COMMAND_BYTES,
  expandEmbeddedCopies,
  expandEplCopies,
  expandZplCopies,
  languageFromInvocation,
  mediaFromPageSize,
  pageSizeFromOptions,
  parseInvocation,
  readCommandInput,
};
