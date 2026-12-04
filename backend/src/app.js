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
const moderationRoutes      = require('./modules/moderation/moderation.routes');
const moderationAdminRoutes = require('./modules/moderation/moderation.admin.routes');
const settingsRoutes        = require('./modules/settings/settings.routes');
const settingsAdminRoutes   = require('./modules/settings/settings.admin.routes');
const announcementRoutes      = require('./modules/announcements/announcement.routes');
const announcementAdminRoutes = require('./modules/announcements/announcement.admin.routes');
const reportAdminRoutes     = require('./modules/reports/report.admin.routes');
const payoutRoutes          = require('./modules/payouts/payouts.routes');
const payoutPublicRoutes    = require('./modules/payouts/payouts.public.routes');
const payoutAdminRoutes     = require('./modules/payouts/payouts.admin.routes');
const wageRoutes            = require('./modules/wages/wages.routes');
const wageAdminRoutes       = require('./modules/wages/wages.admin.routes');
const agentRoutes = require('./modules/agents/agents.routes');
const agentAdminRoutes = require('./modules/agents/agents.admin.routes');
const assistantRoutes       = require('./modules/assistant/assistant.routes');
const { errorHandler, notFoundHandler } = require('./middleware/error.middleware');
const { assignRequestId, bindRequestId } = require('./middleware/requestId.middleware');
const { apiLimiter } = require('./middleware/rateLimiter.middleware');

const app = express();

// Trust Docker/nginx reverse proxy so rate-limiter sees real client IP
app.set('trust proxy', 1);

// Every request's X-Request-ID, first, so even a rejected request has one.
app.use(assignRequestId);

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
// The same for a landowner paying a manager through Cropsify.
app.use('/api/v1/payouts/safepay', payoutPublicRoutes);
app.use(express.json({ limit: '10mb' }));
app.use(express.urlencoded({ extended: true }));
// From here on the id is in context, and every service client forwards it.
app.use(bindRequestId);

if (process.env.NODE_ENV !== 'test') {
  morgan.token('id', (req) => req.id);
  app.use(morgan('[:id] :method :url :status :response-time ms'));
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
// Moderation, system settings, announcements and exports (M10 FE-2/3/8/9)
app.use('/api/v1/admin/moderation', moderationAdminRoutes);
app.use('/api/v1/admin/settings', settingsAdminRoutes);
app.use('/api/v1/admin/announcements', announcementAdminRoutes);
app.use('/api/v1/admin/payouts', payoutAdminRoutes);
app.use('/api/v1/admin/wage-payouts', wageAdminRoutes);
app.use('/api/v1/admin/agents', agentAdminRoutes);
app.use('/api/v1/admin', reportAdminRoutes);
app.use('/api/v1/admin',   adminRoutes);

// Module 2 routes
app.use('/api/v1/parcels', parcelRoutes);
app.use('/api/v1/places', placesRoutes);
app.use('/api/v1/notifications', notificationRoutes);
app.use('/api/v1/attachments', attachmentRoutes);
app.use('/api/v1/managers', managerRoutes);
app.use('/api/v1/tasks', taskRoutes);
app.use('/api/v1/agents', agentRoutes);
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
app.use('/api/v1/payouts', payoutRoutes);
app.use('/api/v1/wages', wageRoutes);
app.use('/api/v1/support', supportRoutes);
app.use('/api/v1/moderation', moderationRoutes);
app.use('/api/v1/settings', settingsRoutes);
app.use('/api/v1/announcements', announcementRoutes);

// ML scan
app.use('/api/v1/scan', scanRoutes);

// Crop recommendation pipeline (landowners only) — proxied to cropsify-agro-service
app.use('/api/v1/recommendations', recommendationRoutes);

// AI assistant (SRS M9): knowledge base, farm figures, diagnosis; answers stream as SSE
app.use('/api/v1/assistant', assistantRoutes);

// Error handling
app.use(notFoundHandler);
app.use(errorHandler);

module.exports = app;