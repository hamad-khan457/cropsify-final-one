const { Pool, types } = require('pg');

/**
 * Return DATE columns as 'YYYY-MM-DD' strings rather than JavaScript Dates.
 *
 * A DATE has no time and no timezone, but the driver parses it into a Date at
 * *local* midnight. Serialised to JSON on a UTC+5 machine, 2026-11-01 becomes
 * "2026-10-31T19:00:00.000Z" — every sowing date, attendance day and forecast
 * date the API returns reads a day early to the client.
 *
 * 1082 is the OID for `date`. TIMESTAMPTZ (1184) is left alone: it genuinely is
 * a moment in time and a Date is the right shape for it.
 */
types.setTypeParser(1082, (value) => value);

const pool = new Pool({
  host: process.env.DB_HOST,
  port: parseInt(process.env.DB_PORT || '5432'),
  database: process.env.DB_NAME,
  user: process.env.DB_USER,
  password: process.env.DB_PASSWORD,
  max: 20,
  idleTimeoutMillis: 30000,
  connectionTimeoutMillis: 2000,
});

async function testConnection() {
  try {
    const client = await pool.connect();
    console.log('PostgreSQL connected successfully');
    client.release();
  } catch (err) {
    console.error('PostgreSQL connection failed:', err.message);
    process.exit(1);
  }
}

/**
 * Execute a single query with optional params.
 * @param {string} text  - SQL string
 * @param {any[]}  params - Parameterised values
 */
async function query(text, params) {
  const start = Date.now();
  const result = await pool.query(text, params);
  const duration = Date.now() - start;
  if (process.env.NODE_ENV === 'development') {
    console.log(`[DB] ${duration}ms — ${text.substring(0, 80)}`);
  }
  return result;
}

/**
 * Run multiple queries inside a single transaction.
 * @param {Function} callback - async (client) => {...}
 */
async function transaction(callback) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const result = await callback(client);
    await client.query('COMMIT');
    return result;
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
}

module.exports = { pool, query, transaction, testConnection };