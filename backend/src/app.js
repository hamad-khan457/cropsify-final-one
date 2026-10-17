const express = require('express');
const helmet = require('helmet');
const cors = require('cors');
const morgan = require('morgan');

const authRoutes    = require('./modules/auth/auth.routes');
const usersRoutes   = require('./modules/users/users.routes');
const adminRoutes   = require('./modules/admin/admin.routes');
const parcelRoutes  = require('./modules/parcels/parcel.routes');
const notificationRoutes   = require('./modules/notifications/notification.routes');
const attachmentRoutes     = require('./modules/attachments/attachment.routes');
const managerRoutes        = require('./modules/managers/manager.routes');
const taskRoutes           = require('./modules/tasks/task.routes');
const financeRoutes        = require('./modules/finance/finance.routes');
const workerRoutes         = require('./modules/workers/worker.routes');
const messageRoutes        = require('./modules/messages/message.routes');
const weatherRoutes        = require('./modules/weather/weather.routes');
const priceRoutes          = require('./modules/prices/price.routes');
const satelliteRoutes      = require('./modules/satellite/satellite.routes');
const invitePageRoutes     = require('./modules/managers/manager.public.routes');
const planRoutes           = require('./modules/plans/plan.routes');
const riskRoutes           = require('./modules/risks/risk.routes');
const dashboardRoutes      = require('./modules/dashboard/dashboard.routes');
const scanRoutes    = require('./modules/scan/scan.routes');
const recommendationRoutes = require('./modules/recommendations/recommendation.routes');
const agroAdminRoutes      = require('./modules/agro-admin/agro-admin.routes');
const placesRoutes         = require('./modules/places/places.routes');
const billingRoutes        = require('./modules/billing/billing.routes');
const billingPublicRoutes  = require('./modules/billing/billing.public.routes');
const supportRoutes        = require('./modules/support/support.routes');
const supportAdminRoutes   = require('./modules/support/support.admin.routes');
const { errorHandler, notFoundHandler } = require('./middleware/error.middleware');
const { apiLimiter } = require('./middleware/rateLimiter.middleware');

const app = express();

// Trust Docker/nginx reverse proxy so rate-limiter sees real client IP
app.set('trust proxy', 1);

// Security & parsing
app.use(helmet());
// `flutter run -d chrome` serves the app from a NEW random port every run, so
// a fixed localhost allowlist rejects it and the browser reports only
// "Failed to fetch". Any loopback port is therefore allowed in development;
// production keeps the explicit list.
const isProd = process.env.NODE_ENV === 'production';

app.use(cors({
  origin: [
    'http://localhost:3000',
    'http://localhost:5173',
    ...(isProd ? [] : [
      /^http:\/\/localhost:\d+$/,
      /^http:\/\/127\.0\.0\.1:\d+$/,
    ]),
    /^http:\/\/192\.168\.\d+\.\d+:\d+$/,   // Home networks (192.168.x.x)
    /^http:\/\/10\.\d+\.\d+\.\d+:\d+$/,    // University / corporate (10.x.x.x)
    /^http:\/\/172\.(1[6-9]|2\d|3[01])\.\d+\.\d+:\d+$/,  // Docker / VPN
  ],
  credentials: true,
}));
// Safepay's side — the browser coming back from checkout, and webhooks — before
// the JSON parser (the webhook signature is over the exact bytes Safepay sent)
// and before the logged-in /billing routes. No login: nothing there is trusted,
// it only prompts the server to ask Safepay.
app.use('/api/v1/billing/safepay', billingPublicRoutes);
app.use(express.json({ limit: '10mb' }));
app.use(express.urlencoded({ extended: true }));

if (process.env.NODE_ENV !== 'test') {
  app.use(morgan('dev'));
}

// Health check
app.get('/health', (req, res) => res.json({ status: 'ok', service: 'cropsify-api' }));

// The page a manager invitation email links to — HTML for a phone's browser,
// so outside /api/v1 and its JSON envelope.
app.use('/invite', invitePageRoutes);

// Module 1 routes
// Baseline limiter for the whole API. Auth routes layer a stricter one on top.
app.use('/api/v1', apiLimiter);

app.use('/api/v1/auth',    authRoutes);
app.use('/api/v1/users',   usersRoutes);
// Admin access to the crop recommendation microservice (training data, models, knowledge base)
app.use('/api/v1/admin/agro', agroAdminRoutes);
// The support queue and help-centre editor (admin's side of /api/v1/support)
app.use('/api/v1/admin/support', supportAdminRoutes);
app.use('/api/v1/admin',   adminRoutes);

// Module 2 routes
app.use('/api/v1/parcels', parcelRoutes);
app.use('/api/v1/places', placesRoutes);
app.use('/api/v1/notifications', notificationRoutes);
app.use('/api/v1/attachments', attachmentRoutes);
app.use('/api/v1/managers', managerRoutes);
app.use('/api/v1/tasks', taskRoutes);
app.use('/api/v1/finance', financeRoutes);
app.use('/api/v1/workers', workerRoutes);
app.use('/api/v1/messages', messageRoutes);
app.use('/api/v1/weather', weatherRoutes);
app.use('/api/v1/prices', priceRoutes);
app.use('/api/v1/satellite', satelliteRoutes);
app.use('/api/v1/plans', planRoutes);
app.use('/api/v1/risks', riskRoutes);
app.use('/api/v1/dashboard', dashboardRoutes);
app.use('/api/v1/billing', billingRoutes);
app.use('/api/v1/support', supportRoutes);

// ML scan
app.use('/api/v1/scan', scanRoutes);

// Crop recommendation pipeline (landowners only) — proxied to cropsify-agro-service
app.use('/api/v1/recommendations', recommendationRoutes);

// Error handling
app.use(notFoundHandler);
app.use(errorHandler);

module.exports = app;