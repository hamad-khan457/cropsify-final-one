/**
 * Admin data export and scheduled reports (SRS FE-9, FR10.5).
 *
 * Every download is an audit-log row naming the dataset, the window and the
 * row count — an export is personal data leaving the platform, so who took
 * what, and when, is recorded like any other admin action (NFR-S5).
 *
 * CNIC never leaves in clear: the users dataset carries only its last digit.
 */
const repo = require('./report.repository');
const { transaction } = require('../../config/database');
const { toCsv, toPdf } = require('../../utils/tabular.utils');
const { decrypt } = require('../../utils/pii.utils');

const MAX_RANGE_DAYS = 366;
const DEFAULT_RANGE_DAYS = 30;
const PKT_OFFSET_MS = 5 * 60 * 60 * 1000;

const COLUMNS = {
  users: [
    { key: 'created_at', label: 'Joined' }, { key: 'full_name', label: 'Name' },
    { key: 'role', label: 'Role' }, { key: 'email', label: 'Email' }, { key: 'phone', label: 'Phone' },
    { key: 'cnic', label: 'CNIC (masked)' }, { key: 'is_verified', label: 'Verified' },
    { key: 'is_active', label: 'Active' }, { key: 'id', label: 'User id' },
  ],
  finance: [
    { key: 'submitted_at', label: 'Submitted' }, { key: 'owner_name', label: 'Landowner' },
    { key: 'parcel_name', label: 'Parcel' }, { key: 'category', label: 'Category' },
    { key: 'amount_pkr', label: 'Amount (PKR)' }, { key: 'status', label: 'Status' },
    { key: 'submitted_by', label: 'Submitted by' }, { key: 'is_possible_duplicate', label: 'Possible duplicate' },
    { key: 'description', label: 'Description' }, { key: 'id', label: 'Expense id' },
  ],
  tasks: [
    { key: 'created_at', label: 'Created' }, { key: 'title', label: 'Task' },
    { key: 'owner_name', label: 'Landowner' }, { key: 'parcel_name', label: 'Parcel' },
    { key: 'assigned_to', label: 'Manager' }, { key: 'status', label: 'Status' },
    { key: 'source', label: 'Source' }, { key: 'due_at', label: 'Due' },
    { key: 'approved_at', label: 'Approved' }, { key: 'escalated', label: 'Escalated' },
    { key: 'id', label: 'Task id' },
  ],
  kpis: [
    { key: 'day', label: 'Day (PKT)' }, { key: 'new_users', label: 'New users' },
    { key: 'tasks_created', label: 'Tasks created' }, { key: 'tasks_approved', label: 'Tasks approved' },
    { key: 'tasks_escalated', label: 'Tasks escalated' }, { key: 'expenses_submitted', label: 'Expenses submitted' },
    { key: 'approved_spend_pkr', label: 'Approved spend (PKR)' },
  ],
};

const LABELS = { users: 'Users', finance: 'Finance', tasks: 'Tasks', kpis: 'Platform KPIs' };

function invalid(field, message) {
  return Object.assign(new Error(message), { statusCode: 422, errors: [{ field, message }] });
}

/** Today's date in Pakistan, as YYYY-MM-DD. */
function pktDate(now = new Date(), minusDays = 0) {
  return new Date(now.getTime() + PKT_OFFSET_MS - minusDays * 86400000).toISOString().slice(0, 10);
}

/** The window asked for, defaulted and checked. */
function window({ from, to }, now = new Date()) {
  const end = to || pktDate(now);
  const start = from || pktDate(new Date(`${end}T00:00:00Z`), DEFAULT_RANGE_DAYS - 1);
  const days = (new Date(`${end}T00:00:00Z`) - new Date(`${start}T00:00:00Z`)) / 86400000;
  if (days < 0) throw invalid('from', 'The start date must be on or before the end date');
  if (days >= MAX_RANGE_DAYS) throw invalid('from', `Export at most ${MAX_RANGE_DAYS} days at a time`);
  return { from: start, to: end };
}

/** "*****-*******-7": enough to tell two people apart on a call, nothing more. */
function maskCnic(stored) {
  if (!stored) return '';
  let plain;
  try {
    plain = decrypt(stored);
  } catch {
    return '*****-*******-*';
  }
  const digits = String(plain || '').replace(/\D/g, '');
  return digits ? `*****-*******-${digits.slice(-1)}` : '';
}

async function build(dataset, format, range, now = new Date()) {
  let rows = await repo.rows(dataset, range);
  if (dataset === 'users') rows = rows.map((r) => ({ ...r, cnic: maskCnic(r.cnic) }));
  const columns = COLUMNS[dataset];
  const base = `cropsify-${dataset}-${range.from}-to-${range.to}`;
  if (format === 'pdf') {
    return {
      rowCount: rows.length,
      filename: `${base}.pdf`,
      contentType: 'application/pdf',
      content: await toPdf({
        title: `Cropsify — ${LABELS[dataset]} report`,
        subtitle: [
          `Period: ${range.from} to ${range.to} (Pakistan time) · ${rows.length} rows`,
          `Generated ${now.toISOString().slice(0, 16).replace('T', ' ')} UTC · CNIC masked`
            + ' · long cells are shortened here; the CSV export has them in full',
        ],
        columns,
        rows,
      }),
    };
  }
  return {
    rowCount: rows.length,
    filename: `${base}.csv`,
    contentType: 'text/csv; charset=utf-8',
    content: toCsv(columns, rows),
  };
}

/** One download: built, then recorded. A failed build leaves no audit row claiming data left. */
async function exportFor(admin, { dataset, format = 'csv', from, to }) {
  const range = window({ from, to });
  const file = await build(dataset, format, range);
  const { recordAudit } = require('../admin/admin.service');
  await recordAudit(admin, {
    action: 'export.download',
    targetType: 'export',
    detail: { dataset, format, from: range.from, to: range.to, rows: file.rowCount },
  });
  return file;
}

// ---------------------------------------------------------------------------
// Schedules
// ---------------------------------------------------------------------------

/** 08:00 PKT (03:00 UTC) on a given UTC calendar date. */
const at0800Pkt = (y, m, d) => new Date(Date.UTC(y, m, d, 3, 0, 0));

/**
 * When a schedule is next due: weekly reports go out Monday morning, monthly
 * ones on the 1st, both at 08:00 Pakistan time — after the night's jobs, before
 * anyone reads email.
 */
function nextDue(frequency, after = new Date()) {
  const local = new Date(after.getTime() + PKT_OFFSET_MS);
  const y = local.getUTCFullYear();
  const m = local.getUTCMonth();
  const d = local.getUTCDate();
  if (frequency === 'monthly') {
    const thisMonth = at0800Pkt(y, m, 1);
    return thisMonth > after ? thisMonth : at0800Pkt(y, m + 1, 1);
  }
  const daysToMonday = (8 - local.getUTCDay()) % 7;
  const candidate = at0800Pkt(y, m, d + daysToMonday);
  return candidate > after ? candidate : at0800Pkt(y, m, d + daysToMonday + 7);
}

/** The period a report sent at [dueAt] covers: the week to yesterday, or last calendar month. */
function periodFor(frequency, dueAt) {
  const yesterday = pktDate(dueAt, 1);
  if (frequency === 'monthly') {
    const end = new Date(`${yesterday}T00:00:00Z`);
    const start = new Date(Date.UTC(end.getUTCFullYear(), end.getUTCMonth(), 1));
    return { from: start.toISOString().slice(0, 10), to: yesterday };
  }
  return { from: pktDate(dueAt, 7), to: yesterday };
}

async function createSchedule(admin, body) {
  const { recordAudit } = require('../admin/admin.service');
  const recipients = [...new Set(body.recipients.map((r) => r.trim().toLowerCase()))];
  return transaction(async (client) => {
    const s = await repo.insertSchedule(client, {
      dataset: body.dataset, format: body.format || 'csv', frequency: body.frequency,
      recipients, nextDueAt: nextDue(body.frequency), createdBy: admin.sub,
    });
    await recordAudit(admin, {
      action: 'report_schedule.create', targetType: 'report_schedule', targetId: s.id,
      reason: body.reason?.trim() || null,
      detail: { dataset: s.dataset, format: s.format, frequency: s.frequency, recipients },
    }, client);
    return s;
  });
}

async function disableSchedule(admin, id, { reason }) {
  const { recordAudit } = require('../admin/admin.service');
  return transaction(async (client) => {
    const s = await repo.disableSchedule(client, id);
    if (!s) {
      if (!await repo.findSchedule(id)) {
        throw Object.assign(new Error('Schedule not found'), { statusCode: 404 });
      }
      throw Object.assign(new Error('This schedule is already off'), { statusCode: 409 });
    }
    await recordAudit(admin, {
      action: 'report_schedule.disable', targetType: 'report_schedule', targetId: id,
      reason: reason.trim(), detail: { dataset: s.dataset, frequency: s.frequency },
    }, client);
    return s;
  });
}

const listSchedules = () => repo.listSchedules();

/**
 * The job: send every report that is due. Each schedule is claimed (moved to its
 * next date) before it is sent, so an overlapping run cannot mail it twice; a
 * failed send is recorded on the schedule and waits for its next date rather
 * than retrying every hour into a broken mail server.
 *
 * `ids` narrows the run — the tests share the dev database.
 */
async function sendDue({ now = new Date(), ids = null, mailer = require('../../utils/email.utils') } = {}) {
  const due = await repo.dueSchedules(now, ids);
  const result = { due: due.length, sent: 0, failed: 0 };
  for (const s of due) {
    if (!await repo.claimSchedule(s.id, now, nextDue(s.frequency, now))) continue;
    try {
      const range = periodFor(s.frequency, now);
      const file = await build(s.dataset, s.format, range, now);
      await mailer.sendAdminReportEmail(s.recipients, {
        label: LABELS[s.dataset], from: range.from, to: range.to, rowCount: file.rowCount,
        attachment: { filename: file.filename, content: file.content, contentType: file.contentType },
      });
      await repo.recordSend(s.id);
      result.sent += 1;
    } catch (err) {
      console.error('[reports] scheduled report failed:', s.id, err.message);
      await repo.recordSend(s.id, err.message.slice(0, 300));
      result.failed += 1;
    }
  }
  if (result.failed && !result.sent) {
    // Recorded as a failed run, so System health shows it in red.
    throw new Error(`${result.failed} scheduled report(s) could not be sent`);
  }
  return result;
}

module.exports = {
  exportFor, createSchedule, disableSchedule, listSchedules, sendDue, nextDue, periodFor, window,
  maskCnic, DATASETS: Object.keys(COLUMNS),
};
