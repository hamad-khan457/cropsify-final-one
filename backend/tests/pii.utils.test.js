/**
 * CNIC encryption helpers (NFR-S3) — no database needed.
 *
 * What must hold: a stored CNIC is unreadable without the key, tampering is
 * detected rather than decrypted into garbage, the lookup hash ignores dashes,
 * and a missing key stops the app instead of silently storing plaintext.
 */
const pii = require('../src/utils/pii.utils');

const CNIC = '35202-1234567-1';

test('encrypts to a prefixed value that does not contain the CNIC, and decrypts back', () => {
  const stored = pii.encrypt(CNIC);
  expect(stored.startsWith('v1:')).toBe(true);
  expect(stored).not.toContain('1234567');
  expect(pii.decrypt(stored)).toBe(CNIC);
});

test('the same CNIC encrypts differently each time, so equal values cannot be spotted', () => {
  expect(pii.encrypt(CNIC)).not.toBe(pii.encrypt(CNIC));
});

test('a tampered ciphertext is rejected, not decrypted', () => {
  const stored = pii.encrypt(CNIC);
  const raw = Buffer.from(stored.slice(3), 'base64');
  raw[raw.length - 1] ^= 0x01;
  expect(() => pii.decrypt(`v1:${raw.toString('base64')}`)).toThrow();
});

test('the lookup hash is the same with or without dashes, and differs per CNIC', () => {
  expect(pii.cnicHash(CNIC)).toBe(pii.cnicHash('3520212345671'));
  expect(pii.cnicHash(CNIC)).toMatch(/^[0-9a-f]{64}$/);
  expect(pii.cnicHash(CNIC)).not.toBe(pii.cnicHash('35202-1234567-2'));
});

test('empty values stay empty, and a legacy plaintext value is passed through', () => {
  expect(pii.encrypt(null)).toBeNull();
  expect(pii.encrypt('')).toBeNull();
  expect(pii.decrypt(null)).toBeNull();
  expect(pii.cnicHash('')).toBeNull();
  expect(pii.decrypt(CNIC)).toBe(CNIC);
});

test('withPlainCnic decrypts a repository row in place and tolerates no row', () => {
  const row = { id: 'u1', cnic: pii.encrypt(CNIC) };
  expect(pii.withPlainCnic(row).cnic).toBe(CNIC);
  expect(pii.withPlainCnic(undefined)).toBeUndefined();
});

test('a missing or wrong-length key stops the app', () => {
  const saved = process.env.PII_ENCRYPTION_KEY;
  try {
    for (const bad of [undefined, Buffer.alloc(16).toString('base64')]) {
      jest.isolateModules(() => {
        if (bad === undefined) delete process.env.PII_ENCRYPTION_KEY;
        else process.env.PII_ENCRYPTION_KEY = bad;
        const fresh = require('../src/utils/pii.utils');
        expect(() => fresh.assertKey()).toThrow(/PII_ENCRYPTION_KEY/);
        expect(() => fresh.encrypt(CNIC)).toThrow(/PII_ENCRYPTION_KEY/);
      });
    }
  } finally {
    process.env.PII_ENCRYPTION_KEY = saved;
  }
});

test('a different key cannot read a stored CNIC', () => {
  const stored = pii.encrypt(CNIC);
  const saved = process.env.PII_ENCRYPTION_KEY;
  try {
    jest.isolateModules(() => {
      process.env.PII_ENCRYPTION_KEY = Buffer.alloc(32, 9).toString('base64');
      const other = require('../src/utils/pii.utils');
      expect(() => other.decrypt(stored)).toThrow();
    });
  } finally {
    process.env.PII_ENCRYPTION_KEY = saved;
  }
});
