require('dotenv').config({ path: require('path').join(__dirname, '../../.env') });

const fs   = require('fs');
const path = require('path');
const { pool, testConnection } = require('./database');
const { encryptLegacyCnic } = require('./encrypt-pii');

async function runMigrations() {
  await testConnection();

  const migrationsDir = path.join(__dirname, '../../migrations');
  const files = fs.readdirSync(migrationsDir)
    .filter(f => f.endsWith('.sql'))
    .sort();

  for (const file of files) {
    const sql = fs.readFileSync(path.join(migrationsDir, file), 'utf8');
    console.log(`Running migration: ${file}`);
    await pool.query(sql);
    console.log(`  Done: ${file}`);
  }

  console.log('All migrations applied successfully.');

  const converted = await encryptLegacyCnic(pool);
  if (converted > 0) console.log(`Encrypted ${converted} CNIC value(s) stored before migration 040.`);
  await pool.end();
}

runMigrations().catch(err => {
  console.error('Migration failed:', err.message);
  process.exit(1);
});