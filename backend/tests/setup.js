const path = require('path');

// Same files the app reads, most specific first; dotenv never overwrites a value
// that is already set, so a TEST_* export on the command line always wins.
require('dotenv').config({ path: path.join(__dirname, '..', '.env') });
require('dotenv').config({ path: path.join(__dirname, '..', '..', '.env') });

process.env.NODE_ENV = 'test';

// These tests need PostGIS, so they must reach the cropsify_db container rather
// than whatever DB_HOST happens to point at. On the main dev machine a native
// Windows PostgreSQL owns IPv4 localhost:5432, which is why docker-compose.yml
// publishes the container on a second host port; that is the default here.
// Override with TEST_DB_HOST / TEST_DB_PORT / TEST_DB_NAME / TEST_DB_USER /
// TEST_DB_PASSWORD, e.g. TEST_DB_HOST=postgres TEST_DB_PORT=5432 inside Docker.
process.env.DB_HOST     = process.env.TEST_DB_HOST     || '127.0.0.1';
process.env.DB_PORT     = process.env.TEST_DB_PORT     || '5433';
process.env.DB_NAME     = process.env.TEST_DB_NAME     || process.env.DB_NAME || 'cropsify_db';
process.env.DB_USER     = process.env.TEST_DB_USER     || process.env.DB_USER || 'postgres';
process.env.DB_PASSWORD = process.env.TEST_DB_PASSWORD || process.env.DB_PASSWORD || '';

// The app refuses to start without these; the values are irrelevant to the tests
// as long as signing and verifying use the same one.
process.env.JWT_ACCESS_SECRET  = process.env.JWT_ACCESS_SECRET  || 'test_access_secret';
process.env.JWT_REFRESH_SECRET = process.env.JWT_REFRESH_SECRET || 'test_refresh_secret';

// Uploads go to a throwaway directory for the test run, never the real uploads
// volume. Tests assert on files landing on disk, so this must be a real path.
const os = require('os');
const fs = require('fs');
process.env.UPLOADS_DIR = process.env.UPLOADS_DIR
  || fs.mkdtempSync(path.join(os.tmpdir(), 'cropsify-uploads-'));
