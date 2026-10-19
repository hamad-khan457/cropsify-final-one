require('dotenv').config();
const app = require('./src/app');
const { testConnection } = require('./src/config/database');
const jobs = require('./src/jobs');
const realtime = require('./src/realtime');

const PORT = process.env.PORT || 3000;

async function bootstrap() {
  // CNICs cannot be stored or read without it (NFR-S3) — refuse to start instead.
  require('./src/utils/pii.utils').assertKey();
  await testConnection();
  const server = app.listen(PORT, () => {
    console.log(`Cropsify API running on port ${PORT} [${process.env.NODE_ENV}]`);
    // Started here rather than in app.js: the tests import the app, and a
    // background timer firing mid-run would write rows nothing asked for.
    jobs.start();
  });
  // Live messages (src/realtime) share the API's port, at /api/v1/realtime.
  realtime.attach(server);
}

bootstrap();