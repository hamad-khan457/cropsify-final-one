/**
 * System configuration (SRS M10 FE-3): feature flags and a few parameters an
 * admin may change without a deploy.
 *
 * The defaults live here, in code. A row in system_settings only records an
 * admin's change, so a missing row, an empty table or a database hiccup all
 * fall back to the default — reading a setting can never break the request
 * that asked for it.
 *
 * API keys are deliberately not settings. Secrets stay in .env (root CLAUDE.md);
 * integrations() reports only whether each one is configured and reachable,
 * and never returns, or accepts, a key's value.
 */
const repo = require('./settings.repository');
const { transaction } = require('../../config/database');

/**
 * Every setting there is. Adding one here is the only place it is declared;
 * update() refuses any key not in this map.
 */
const DEFINITIONS = {
  sms_alerts_enabled: {
    kind: 'flag', default: true, group: 'Feature flags', label: 'SMS alerts',
    description: 'Urgent alerts also go out by SMS to users who switched SMS on. Off stops every text.',
  },
  satellite_job_enabled: {
    kind: 'flag', default: true, group: 'Feature flags', label: 'Satellite job',
    description: 'The six-hourly Sentinel-2 fetch and stress-zone analysis for every parcel.',
  },
  weather_polling_enabled: {
    kind: 'flag', default: true, group: 'Feature flags', label: 'Weather polling',
    description: 'The half-hourly Open-Meteo forecast poll that raises weather alerts.',
  },
  assistant_enabled: {
    kind: 'flag', default: true, group: 'Feature flags', label: 'AI assistant',
    description: 'The chat assistant (knowledge base, farm figures, diagnosis). Off answers every '
      + 'message with "switched off" and makes no language-model call.',
  },
  email_digest_enabled: {
    kind: 'flag', default: true, group: 'Feature flags', label: 'Email digest',
    description: 'The 19:00 summary email to users who keep the Email switch on.',
  },
  // The four farm agents (migration 064). Each is a scheduled or event-driven
  // rule set that files to the Risk Log and raises tasks with no landowner in
  // the loop; switching one off stops it acting, never what it already did.
  disease_agent_enabled: {
    kind: 'flag', default: true, group: 'Agents', label: 'Disease response agent',
    description: 'A confident "danger" scan on a parcel alerts the landowner, logs the risk and gives '
      + 'the manager a treatment task (ER27).',
  },
  irrigation_agent_enabled: {
    kind: 'flag', default: true, group: 'Agents', label: 'Irrigation agent',
    description: 'Daily: when the water balance says a parcel runs short within two days, the watering '
      + 'goes on the calendar as the manager\'s task.',
  },
  disease_watch_enabled: {
    kind: 'flag', default: true, group: 'Agents', label: 'Disease early warning',
    description: 'Daily: weather that favours a crop\'s main disease gives the manager a scouting task, '
      + 'at most one a week per parcel.',
  },
  satellite_verify_enabled: {
    kind: 'flag', default: true, group: 'Agents', label: 'Satellite recovery check',
    description: 'A stressed patch marked fixed is checked on the next clear satellite pass; if it is '
      + 'still stressed the landowner is told and the manager is sent back.',
  },
  // The autonomous farm agent (migration 068, docs/AGENT-PLAN.md): one language-model
  // agent woken by triggers. Off by default; on but not live, it records what it
  // would do (shadow mode) and changes nothing.
  ai_agent_enabled: {
    kind: 'flag', default: false, group: 'Agents', label: 'AI farm agent',
    description: 'Triggers (daily review, crop stage, weather alert, heavy rain, satellite stress, overdue '
      + 'task, budget) queue a run that checks the parcel and proposes changes. Needs ASSISTANT_AGENT_CHAIN '
      + 'and its key.',
  },
  ai_agent_live: {
    kind: 'flag', default: false, group: 'Agents', label: 'AI farm agent: live',
    description: 'Off = shadow mode: every run and verdict is recorded, nothing is changed or sent. On = '
      + 'allowed changes happen, the rest wait for the landowner\'s approval.',
  },
  ai_agent_rain_mm: {
    kind: 'int', default: 10, min: 1, max: 100, unit: 'mm', group: 'Agents',
    label: 'AI agent: heavy rain',
    description: 'Rain recorded yesterday at or above this wakes the agent for the parcel.',
  },
  ai_agent_review_hour_pkt: {
    kind: 'int', default: 6, min: 0, max: 23, unit: 'hour, PKT', group: 'Agents',
    label: 'AI agent: daily review',
    description: 'From this hour the agent reviews each parcel with an active crop plan, once a day.',
  },
  ai_agent_max_actions: {
    kind: 'int', default: 3, min: 1, max: 5, unit: 'actions', group: 'Agents',
    label: 'AI agent: actions per run',
    description: 'Changes one run may propose; more are refused.',
  },
  ai_agent_max_notifications: {
    kind: 'int', default: 3, min: 1, max: 10, unit: 'per day', group: 'Agents',
    label: 'AI agent: messages per parcel',
    description: 'Messages the agent may send about one parcel in a day.',
  },
  budget_alert_default_pct: {
    kind: 'int', default: 80, min: 1, max: 100, unit: '%', group: 'Parameters',
    label: 'Default budget alert',
    description: 'Used when a landowner sets a budget without choosing their own alert threshold.',
  },
  overdue_escalation_hours: {
    kind: 'int', default: 24, min: 1, max: 168, unit: 'hours', group: 'Parameters',
    label: 'Overdue escalation',
    description: 'How long past its deadline a task waits before the landowner is alerted (FR5.5).',
  },
  auto_checkout_hour_pkt: {
    kind: 'int', default: 18, min: 12, max: 23, unit: 'hour, PKT', group: 'Parameters',
    label: 'Auto check-out time',
    description: 'From this hour, workers who never checked out are closed and flagged auto_checkout.',
  },
  scan_low_confidence_pct: {
    kind: 'int', default: 60, min: 1, max: 99, unit: '%', group: 'Parameters',
    label: 'Scan low-confidence threshold',
    description: 'Disease scans below this confidence are flagged and referred to the helpline (FR6.6).',
  },
  payout_account_hold_hours: {
    kind: 'int', default: 24, min: 0, max: 72, unit: 'hours', group: 'Payments',
    label: 'Payout account safety hold',
    description: 'A manager who changes their wallet or bank details gets no payouts to the new account '
      + 'for this long, so someone who got into the account cannot redirect money unnoticed. '
      + 'A first account is usable at once. 0 turns the hold off (useful for a demo).',
  },
};

/** How long a read is trusted before the table is asked again. */
const CACHE_TTL_MS = 30 * 1000;
let cache = null; // { values: Map, loadedAt }

function isValid(def, value) {
  if (def.kind === 'flag') return typeof value === 'boolean';
  return Number.isInteger(value) && value >= def.min && value <= def.max;
}

async function load() {
  if (cache && Date.now() - cache.loadedAt < CACHE_TTL_MS) return cache;
  try {
    const rows = await repo.all();
    cache = { values: new Map(rows.map((r) => [r.key, r])), loadedAt: Date.now() };
  } catch (err) {
    // The defaults stand in until the table answers again.
    console.error('[settings] could not read system_settings, using defaults:', err.message);
    return { values: new Map(), loadedAt: 0 };
  }
  return cache;
}

function invalidate() {
  cache = null;
}

/** One setting's effective value: the admin's choice when it is still valid, else the default. */
async function get(key) {
  const def = DEFINITIONS[key];
  if (!def) throw new Error(`Unknown setting "${key}". Declare it in settings.service.js.`);
  const row = (await load()).values.get(key);
  return row && isValid(def, row.value) ? row.value : def.default;
}

function describe(key, row) {
  const def = DEFINITIONS[key];
  const stored = row && isValid(def, row.value);
  return {
    key,
    kind: def.kind,
    group: def.group,
    label: def.label,
    description: def.description,
    unit: def.unit || null,
    min: def.min ?? null,
    max: def.max ?? null,
    default: def.default,
    value: stored ? row.value : def.default,
    isDefault: !stored,
    updatedAt: row ? row.updated_at : null,
    updatedBy: row ? row.updated_by_email : null,
  };
}

/** Every setting, for the panel. Read fresh — an admin should see what is stored now. */
async function list() {
  invalidate();
  const { values } = await load();
  return Object.keys(DEFINITIONS).map((key) => describe(key, values.get(key)));
}

function invalid(message, field) {
  return Object.assign(new Error(message), { statusCode: 422, errors: [{ field, message }] });
}

/**
 * Change one setting. The new value, its history row and the audit entry commit
 * together; the reason is mandatory (the house rule for this surface).
 */
async function update(admin, key, value, reason) {
  const def = DEFINITIONS[key];
  if (!def) throw Object.assign(new Error('Setting not found'), { statusCode: 404 });
  if (!isValid(def, value)) {
    throw invalid(def.kind === 'flag'
      ? 'Choose on or off'
      : `Enter a whole number from ${def.min} to ${def.max}`, 'value');
  }
  const { recordAudit } = require('../admin/admin.service');

  await transaction(async (client) => {
    const previous = await repo.findForUpdate(client, key);
    const from = previous && isValid(def, previous.value) ? previous.value : def.default;
    await repo.upsert(client, { key, value, adminId: admin.sub });
    await repo.insertHistory(client, {
      key, oldValue: previous ? previous.value : undefined, newValue: value,
      adminId: admin.sub, adminEmail: admin.email, reason,
    });
    await recordAudit(admin, {
      action: 'setting.update', targetType: 'setting', reason, detail: { key, from, to: value },
    }, client);
  });
  invalidate();
  return (await list()).find((s) => s.key === key);
}

const history = (key) => repo.history(key || null);

/** What the app needs to know, and nothing else — no flag here is a secret, but none is the app's business. */
async function clientSettings() {
  return { scanLowConfidencePct: await get('scan_low_confidence_pct') };
}

// ---------------------------------------------------------------------------
// Integrations: configured or missing, and a live check — never a key's value
// ---------------------------------------------------------------------------

const CHECK_TIMEOUT_MS = 8000;

function withTimeout(promise, ms = CHECK_TIMEOUT_MS) {
  let timer;
  return Promise.race([
    promise,
    new Promise((_, reject) => {
      timer = setTimeout(() => reject(Object.assign(new Error('timed out'), { code: 'TIMEOUT' })), ms);
    }),
  ]).finally(() => clearTimeout(timer));
}

const has = (name) => Boolean(process.env[name] && String(process.env[name]).trim());

/**
 * Only an error's code or class reaches the panel. A provider's message can
 * quote the request it failed on, and a request can carry a key.
 */
function safeDetail(err) {
  if (err?.code === 'TIMEOUT') return 'No answer within 8 seconds';
  return `Check failed (${err?.code || err?.name || 'error'})`;
}

const INTEGRATIONS = [
  {
    key: 'fcm',
    label: 'Firebase Cloud Messaging (push)',
    envVars: ['FIREBASE_SERVICE_ACCOUNT', 'FIREBASE_SERVICE_ACCOUNT_FILE'],
    configured: () => has('FIREBASE_SERVICE_ACCOUNT') || has('FIREBASE_SERVICE_ACCOUNT_FILE'),
    check: () => require('../notifications/push.provider').healthCheck(),
  },
  {
    key: 'open_meteo',
    label: 'Open-Meteo (weather)',
    // Needs no key; the base URL may be overridden.
    envVars: ['WEATHER_API_BASE'],
    configured: () => true,
    check: async () => {
      await require('../weather/weather.provider').fetchForPoint(31.52, 74.35);
      return 'Forecast fetched for Lahore';
    },
  },
  {
    key: 'earth_search',
    label: 'Earth Search (Sentinel-2, via the satellite service)',
    envVars: ['SATELLITE_SERVICE_URL', 'SATELLITE_SERVICE_TOKEN'],
    configured: () => has('SATELLITE_SERVICE_URL') && has('SATELLITE_SERVICE_TOKEN'),
    check: async () => {
      const h = await require('../../utils/satellite.client').health();
      if (!h.imagery_configured) {
        throw Object.assign(new Error('imagery not configured'), { code: 'IMAGERY_NOT_CONFIGURED' });
      }
      return `Satellite service up, imagery from ${h.imagery_provider}`;
    },
  },
  {
    key: 's3',
    label: 'S3 file storage',
    envVars: ['STORAGE_DRIVER', 'S3_BUCKET', 'S3_REGION', 'S3_ENDPOINT'],
    configured: () => (process.env.STORAGE_DRIVER || 'local').toLowerCase() === 's3' && has('S3_BUCKET'),
    notUsed: () => (process.env.STORAGE_DRIVER || 'local').toLowerCase() !== 's3'
      && 'Files are kept on the server disk (STORAGE_DRIVER=local)',
    check: () => require('../attachments/storage/s3.driver').healthCheck(),
  },
  {
    key: 'assistant_service',
    label: 'AI assistant service (classifier, knowledge base, language model)',
    // The language model's own settings (OPENROUTER_API_KEY, LLM_PROVIDER...) are the
    // service's; the check makes one real one-token call through it.
    envVars: ['ASSISTANT_SERVICE_URL', 'ASSISTANT_SERVICE_TOKEN'],
    configured: () => require('../../utils/assistant.client').configured(),
    check: () => require('../../utils/assistant.client').checkLanguageModel(),
  },
  {
    key: 'smtp',
    label: 'SMTP (email)',
    envVars: ['SMTP_HOST', 'SMTP_PORT', 'SMTP_USER', 'SMTP_PASS'],
    configured: () => has('SMTP_HOST'),
    check: async () => {
      await require('../../utils/email.utils').verifySmtp();
      return 'SMTP server accepted the connection';
    },
  },
];

async function checkOne(integration) {
  const base = { key: integration.key, label: integration.label, envVars: integration.envVars };
  const notUsed = integration.notUsed && integration.notUsed();
  if (notUsed) return { ...base, configured: false, status: 'not_used', detail: notUsed };
  if (!integration.configured()) {
    return { ...base, configured: false, status: 'missing', detail: 'Not set in .env' };
  }
  const started = Date.now();
  try {
    const detail = await withTimeout(Promise.resolve().then(integration.check));
    return { ...base, configured: true, status: 'ok', detail: detail || 'Reachable', ms: Date.now() - started };
  } catch (err) {
    return { ...base, configured: true, status: 'failed', detail: safeDetail(err), ms: Date.now() - started };
  }
}

const integrations = () => Promise.all(INTEGRATIONS.map(checkOne));

module.exports = {
  DEFINITIONS, get, list, update, history, clientSettings, integrations, invalidate,
};
