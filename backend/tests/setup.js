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
// The assistant microservice: the assistant tests start a stub of it and point
// ASSISTANT_SERVICE_URL there; elsewhere a closed port, so nothing reaches a real
// service (or, through it, a paid language model).
process.env.ASSISTANT_SERVICE_URL = 'http://127.0.0.1:9';
process.env.ASSISTANT_SERVICE_TOKEN = 'test-assistant-token';
// CNIC encryption (NFR-S3). The .env key wins when present, so rows the dev API
// wrote stay readable; otherwise a fixed throwaway key.
process.env.PII_ENCRYPTION_KEY = process.env.PII_ENCRYPTION_KEY || Buffer.alloc(32, 7).toString('base64');

// Uploads go to a throwaway directory for the test run, never the real uploads
// volume. Tests assert on files landing on disk, so this must be a real path.
const os = require('os');
const fs = require('fs');
process.env.UPLOADS_DIR = process.env.UPLOADS_DIR
  || fs.mkdtempSync(path.join(os.tmpdir(), 'cropsify-uploads-'));

// The weather screen fetches afresh when a parcel's reading is old. In tests that
// must never reach the real provider: point it at a closed local port, so an
// unplanned fetch fails at once and the stored reading is served instead. Tests
// that exercise fetching pass a stub provider explicitly.
process.env.WEATHER_API_BASE = 'http://127.0.0.1:9/forecast';
// Same for place search: tests use recorded Photon answers, never the live service.
process.env.PLACES_API_BASE = 'http://127.0.0.1:9';
// And for the sign-in location lookup (ip-api.com).
process.env.IP_LOCATION_URL = 'http://127.0.0.1:9';

// Every landowner on Pro unless a test says otherwise: the other modules' tests
// add parcels and managers freely and are not about plan limits. The billing
// tests switch this off to test the Free limits themselves.
process.env.BILLING_DEFAULT_PLAN = 'pro';

// The satellite job's DBSCAN model runs in the satellite microservice
// (ml/satellite-service), so the strategy tests reach the real service rather
// than a second, quietly different copy of the algorithm — the clustering
// assertions here are about what a cluster *is*. docker-compose publishes it on
// loopback for exactly this. Override with TEST_SATELLITE_URL /
// TEST_SATELLITE_TOKEN (e.g. http://satellite-service:8001 inside Docker). The
// model's own suite, with the PostGIS cross-checks, is ml/satellite-service/tests.
process.env.SATELLITE_SERVICE_URL = process.env.TEST_SATELLITE_URL
  || process.env.SATELLITE_SERVICE_URL || 'http://127.0.0.1:8001';
process.env.SATELLITE_SERVICE_TOKEN = process.env.TEST_SATELLITE_TOKEN
  || process.env.SATELLITE_SERVICE_TOKEN || 'dev_satellite_token_change_in_prod';

// The satellite catalogue search pauses before its one retry; not in tests.
process.env.EARTH_SEARCH_RETRY_DELAY_MS = process.env.EARTH_SEARCH_RETRY_DELAY_MS || '0';
