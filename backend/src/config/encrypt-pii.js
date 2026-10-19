const { encrypt, isEncrypted, cnicHash } = require('../utils/pii.utils');

const TABLES = ['users', 'pending_registrations'];

/**
 * Encrypts CNICs still stored as plaintext (rows written before migration 040)
 * and fills in their lookup hash. Runs after the SQL migrations on every start,
 * so it must be safe to repeat: a converted row is never touched again.
 */
async function encryptLegacyCnic(pool) {
  let converted = 0;
  for (const table of TABLES) {
    const { rows } = await pool.query(
      `SELECT id, cnic FROM ${table}
       WHERE cnic IS NOT NULL AND (cnic NOT LIKE 'v1:%' OR cnic_hash IS NULL)`,
    );
    for (const row of rows) {
      if (isEncrypted(row.cnic)) continue; // hash missing only: cannot rebuild it without the plaintext
      await pool.query(
        `UPDATE ${table} SET cnic = $2, cnic_hash = $3 WHERE id = $1`,
        [row.id, encrypt(row.cnic), cnicHash(row.cnic)],
      );
      converted += 1;
    }
  }
  return converted;
}

module.exports = { encryptLegacyCnic };
