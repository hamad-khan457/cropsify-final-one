/**
 * The text drawn in a PDF, for assertions about what an exported report says.
 *
 * pdfkit compresses each page and writes text as hex strings split into
 * kerned runs, so searching the raw bytes for a sentence finds nothing. This
 * inflates the content streams and decodes the strings of each text operator
 * (TJ arrays, Tj), one line per operator.
 *
 * Only text in a standard font (Helvetica, WinAnsi) comes back readable. Text
 * in an embedded font — the Urdu runs — is glyph numbers, not characters, and
 * decodes to noise; assert on Urdu through the CSV instead.
 */
const zlib = require('zlib');

// The standard fonts are WinAnsi (Windows-1252): 0x97 is an em dash, not a control character.
const winAnsi = new TextDecoder('windows-1252');
const decodeHex = (hex) => winAnsi.decode(Buffer.from(hex, 'hex'));
const unescape = (literal) => literal.replace(/\\([()\\])/g, '$1');

function stringsIn(operand) {
  return [...operand.matchAll(/<([0-9a-fA-F]*)>|\(((?:\\.|[^\\)])*)\)/g)]
    .map((m) => (m[1] !== undefined ? decodeHex(m[1]) : unescape(m[2])))
    .join('');
}

function pdfText(buffer) {
  const raw = Buffer.isBuffer(buffer) ? buffer : Buffer.from(buffer);
  const source = raw.toString('latin1');
  const lines = [];
  for (const m of source.matchAll(/stream\r?\n([\s\S]*?)\r?\nendstream/g)) {
    let data = Buffer.from(m[1], 'latin1');
    try {
      data = zlib.inflateSync(data);
    } catch {
      // Not compressed: read as it is.
    }
    const content = data.toString('latin1');
    for (const op of content.matchAll(/\[((?:[^\]\\]|\\.)*)\]\s*TJ|(<[0-9a-fA-F]*>|\((?:\\.|[^\\)])*\))\s*Tj/g)) {
      lines.push(stringsIn(op[1] ?? op[2]));
    }
  }
  return lines.join('\n');
}

module.exports = { pdfText };
