/**
 * The parcel geometry tests are integration tests on purpose: ST_IsValid and the
 * geodesic ST_Area are the things under test, so they need a real PostGIS
 * database. See tests/setup.js for how one is chosen.
 */
module.exports = {
  testEnvironment: 'node',
  setupFiles: ['<rootDir>/tests/setup.js'],
  testMatch: ['<rootDir>/tests/**/*.test.js'],
  // One shared pg pool, and tests that create and drop rows in the same database.
  maxWorkers: 1,
  testTimeout: 20000,
};
