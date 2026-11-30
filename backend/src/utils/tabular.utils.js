/**
 * Rows → CSV or PDF, for the admin exports (FE-9, FR10.5).
 *
 * Both formats are built from the same `columns` and `rows`, so a downloaded
 * CSV and the emailed PDF of the same report cannot disagree.
 *
 * The PDF embeds Noto Naskh Arabic (assets/fonts, SIL OFL) for Urdu, because
 * names on this platform are as often Urdu as English. Naskh rather than
 * Nastaliq: fontkit, which pdfkit lays text out with, crashes on Noto Nastaliq
 * Urdu's positioning tables. Naskh is the plain printed Urdu style and reads
 * correctly; only the calligraphy is less familiar.
 */
const path = require('path');
const PDFDocument = require('pdfkit');

/**
 * One CSV cell. Quoted when it holds a separator, and a leading = + - @ is
 * defused: a user's name like "=HYPERLINK(...)" must not become a live formula
 * on an admin's machine when the file is opened in Excel.
 */
function csvCell(value) {
  if (value === null || value === undefined) return '';
  let text = value instanceof Date ? value.toISOString() : String(value);
  if (/^[=+\-@\t\r]/.test(text)) text = `'${text}`;
  return /[",\n\r]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
}

/** columns: [{ key, label }] */
function toCsv(columns, rows) {
  const lines = [columns.map((c) => csvCell(c.label)).join(',')];
  for (const row of rows) lines.push(columns.map((c) => csvCell(row[c.key])).join(','));
  return `﻿${lines.join('\r\n')}\r\n`;
}

// ---------------------------------------------------------------------------
// Mixed English / Urdu text
// ---------------------------------------------------------------------------

const ARABIC = '؀-ۿݐ-ݿࢠ-ࣿﭐ-﷿ﹰ-﻿';
const HAS_ARABIC = new RegExp(`[${ARABIC}]`);
// A stretch of Urdu, keeping the spaces between its words inside the stretch.
const ARABIC_RUN = new RegExp(`([${ARABIC}]+(?:[\\s${ARABIC}]*[${ARABIC}])?)`, 'g');

/**
 * Split a cell into runs of one script each, in reading order.
 *
 * pdfkit shapes an all-Urdu string correctly with the `rtla` feature, but has
 * no bidi algorithm: given "Ali Khan (لاہور)" whole, it prints the Urdu word
 * with its letters reversed. So the cell is cut into runs, each drawn on its
 * own, and the runs are placed left to right for an English cell and right to
 * left for an Urdu one (the first strong letter decides, as in Unicode bidi).
 */
function splitRuns(text) {
  const runs = String(text).split(ARABIC_RUN)
    .filter((t) => t.length)
    .map((t) => ({ text: t, rtl: HAS_ARABIC.test(t) }));
  const firstStrong = String(text).match(new RegExp(`[A-Za-z${ARABIC}]`));
  const rtl = Boolean(firstStrong && HAS_ARABIC.test(firstStrong[0]));
  return { rtl, runs };
}

// ---------------------------------------------------------------------------
// PDF
// ---------------------------------------------------------------------------

const URDU_FONT = path.join(__dirname, '..', '..', 'assets', 'fonts', 'NotoNaskhArabic.ttf');
const LATIN_FONT = 'Helvetica';
const LATIN_BOLD = 'Helvetica-Bold';

// A4 landscape, in points.
const PAGE = { width: 842, height: 595, margin: 30 };
const FONT_SIZE = 7.5;
const ROW_HEIGHT = 14;
const MAX_COL_CHARS = 30;

function cellText(value) {
  if (value === null || value === undefined) return '';
  if (value instanceof Date) return value.toISOString().slice(0, 16).replace('T', ' ');
  return String(value).replace(/\s+/g, ' ').trim();
}

function runFont(run, bold) {
  if (run.rtl) return 'urdu';
  return bold ? LATIN_BOLD : LATIN_FONT;
}

function runOptions(run) {
  return run.rtl ? { features: ['rtla'] } : {};
}

function widthOf(doc, run, bold) {
  doc.font(runFont(run, bold)).fontSize(FONT_SIZE);
  return doc.widthOfString(run.text, runOptions(run));
}

/** Shorten a run, from its logical end, until it fits [max] points. */
function fitRun(doc, run, max, bold) {
  if (widthOf(doc, run, bold) <= max) return run;
  let text = run.text;
  while (text.length > 1) {
    text = text.slice(0, -1);
    const trimmed = { ...run, text: `${text.trimEnd()}…` };
    if (widthOf(doc, trimmed, bold) <= max) return trimmed;
  }
  return { ...run, text: '…' };
}

/**
 * Draw one cell on one line, clipped to its width. Runs that do not fit are
 * dropped (the CSV has the full text); the last one that partly fits is
 * shortened with an ellipsis.
 */
function drawCell(doc, value, x, y, width, { bold = false, urduShift = 0 } = {}) {
  const text = cellText(value);
  if (!text) return;
  const { rtl, runs } = splitRuns(text);
  let room = width;
  const placed = [];
  for (const run of runs) {
    if (room <= 4) break;
    const fitted = fitRun(doc, run, room, bold);
    const w = widthOf(doc, fitted, bold);
    placed.push({ run: fitted, w });
    room -= w;
    if (fitted !== run) break;
  }
  // An Urdu cell reads from the right edge leftwards; an English one from the left.
  let cursor = rtl ? x + width : x;
  for (const { run, w } of placed) {
    if (rtl) cursor -= w;
    doc.font(runFont(run, bold)).fontSize(FONT_SIZE)
      .text(run.text, cursor, run.rtl ? y + urduShift : y, { lineBreak: false, ...runOptions(run) });
    if (!rtl) cursor += w;
  }
}

/**
 * pdfkit places text by the top of the font's box, and Naskh's ascent is much
 * taller than Helvetica's — drawn at the same y, Urdu sits visibly lower than
 * the English beside it. This is the nudge that puts both on one baseline.
 */
function urduBaselineShift(doc) {
  const ascent = (font) => {
    doc.font(font).fontSize(FONT_SIZE);
    // eslint-disable-next-line no-underscore-dangle
    return (doc._font.ascender / 1000) * FONT_SIZE;
  };
  return ascent(LATIN_FONT) - ascent('urdu');
}

/** Column widths in points: by content length (capped), scaled to the page. */
function columnWidths(columns, rows) {
  const chars = columns.map((c) => Math.min(MAX_COL_CHARS,
    Math.max(c.label.length, ...rows.map((r) => cellText(r[c.key]).length), 4)));
  const total = chars.reduce((a, b) => a + b, 0);
  const usable = PAGE.width - 2 * PAGE.margin;
  return chars.map((n) => (n / total) * usable);
}

/**
 * A table PDF: a title block, then the rows, paginated with the header row
 * repeated on every page and "Page n of m" at the foot. `sections` are further
 * tables after the main one, each `{ heading, columns, rows }` with its own
 * column widths. Resolves to a Buffer.
 */
function toPdf({ title, subtitle = [], columns, rows, sections = [] }) {
  return new Promise((resolve, reject) => {
    const doc = new PDFDocument({
      size: 'A4', layout: 'landscape', margin: PAGE.margin, bufferPages: true,
      info: { Title: title, Producer: 'Cropsify' },
    });
    doc.registerFont('urdu', URDU_FONT);
    const chunks = [];
    doc.on('data', (c) => chunks.push(c));
    doc.on('end', () => resolve(Buffer.concat(chunks)));
    doc.on('error', reject);

    // Room between columns: an Urdu cell ends at its right edge, an English one
    // starts at its left, so without it they would touch.
    const gap = 12;
    const urduShift = urduBaselineShift(doc);
    const bottom = PAGE.height - PAGE.margin - ROW_HEIGHT;
    let y = PAGE.margin;

    const drawRow = (cells, bold, widths) => {
      let x = PAGE.margin;
      cells.forEach((value, i) => {
        drawCell(doc, value, x, y, widths[i] - gap, { bold, urduShift });
        x += widths[i];
      });
      y += ROW_HEIGHT;
    };
    const drawHeader = (cols, widths) => {
      drawRow(cols.map((c) => c.label), true, widths);
      doc.moveTo(PAGE.margin, y - 3).lineTo(PAGE.width - PAGE.margin, y - 3).lineWidth(0.5).stroke('#888888');
    };
    const drawTable = (cols, tableRows) => {
      const widths = columnWidths(cols, tableRows);
      drawHeader(cols, widths);
      if (!tableRows.length) drawRow(['(no rows in this period)'], false, [PAGE.width - 2 * PAGE.margin]);
      for (const row of tableRows) {
        if (y > bottom) {
          doc.addPage();
          y = PAGE.margin;
          drawHeader(cols, widths);
        }
        drawRow(cols.map((c) => row[c.key]), row.bold === true, widths);
      }
    };

    doc.font(LATIN_BOLD).fontSize(13).text(title, PAGE.margin, y, { lineBreak: false });
    y += 20;
    for (const line of subtitle) {
      doc.font(LATIN_FONT).fontSize(8).fillColor('#555555').text(line, PAGE.margin, y, { lineBreak: false });
      y += 11;
    }
    doc.fillColor('#000000');
    y += 6;
    drawTable(columns, rows);

    for (const section of sections) {
      // The heading, its header row and one row stay together on a page.
      if (y + 18 + 2 * ROW_HEIGHT > bottom) {
        doc.addPage();
        y = PAGE.margin;
      } else {
        y += 12;
      }
      doc.font(LATIN_BOLD).fontSize(10).fillColor('#000000').text(section.heading, PAGE.margin, y, { lineBreak: false });
      y += 18;
      drawTable(section.columns, section.rows);
    }

    const range = doc.bufferedPageRange();
    for (let i = 0; i < range.count; i += 1) {
      doc.switchToPage(range.start + i);
      // The footer sits inside the bottom margin; without this pdfkit would
      // start a fresh page for it.
      doc.page.margins.bottom = 0;
      doc.font(LATIN_FONT).fontSize(7).fillColor('#888888')
        .text(`Page ${i + 1} of ${range.count}`, PAGE.margin, PAGE.height - PAGE.margin / 2 - 8,
          { lineBreak: false });
    }
    doc.end();
  });
}

module.exports = { toCsv, toPdf, csvCell, splitRuns };
