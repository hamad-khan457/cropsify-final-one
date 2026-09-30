require('dotenv').config();
const app = require('./src/app');
const { testConnection } = require('./src/config/database');
const jobs = require('./src/jobs');

const PORT = process.env.PORT || 3000;

async function bootstrap() {
  await testConnection();
  app.listen(PORT, () => {
    console.log(`Cropsify API running on port ${PORT} [${process.env.NODE_ENV}]`);
    // Started here rather than in app.js: the tests import the app, and a
    // background timer firing mid-run would write rows nothing asked for.
    jobs.start();
  });
}

bootstrap();