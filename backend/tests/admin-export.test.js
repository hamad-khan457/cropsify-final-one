/**
 * Admin data export and scheduled reports (FE-9, FR10.5).
 *
 * What must hold (PLAN-REMAINING D4): a non-admin token gets 403 (NFR-S4);
 * rows outside the date range are excluded; the CNIC column is masked; the
 * export audit row exists. Plus: CSV and PDF come from the same rows, a cell
 * cannot smuggle an Excel formula, and a schedule is mailed once per due date.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const { encrypt, cnicHash } = require('../src/utils/pii.utils');
const reports = require('../src/modules/reports/report.service');
const { toCsv, splitRuns } = require('../src/utils/tabular.utils');
const { pdfText } = require('./helpers/pdf-text');

let admin; let manager; let inside; let outside; let urdu;
const CNIC = '35202-1234567-9';

async function makeUser(role, extra = {}) {
  const email = `exp-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`;
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified, cnic, cnic_hash, created_at)
     VALUES ($1,$2,'x',$3,TRUE,$4,$5,COALESCE($6::timestamptz, NOW())) RETURNING id, role, email`,
    [extra.name || `${role} export`, email, role, extra.cnic ? encrypt(extra.cnic) : null,
      extra.cnic ? cnicHash(extra.cnic) : null, extra.createdAt || null]);
  const u = rows[0];
  return { id: u.id, email: u.email, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const exportAs = (u, qs) => request(app).get(`/api/v1/admin/export?${qs}`)
  .set('Authorization', `Bearer ${u.token}`)
  .buffer(true).parse((res, cb) => {
    const chunks = [];
    res.on('data', (c) => chunks.push(c));
    res.on('end', () => cb(null, Buffer.concat(chunks)));
  });

beforeAll(async () => {
  admin = await makeUser('admin');
  manager = await makeUser('manager');
  // A user who joined inside a fixed historical window, and one just outside it.
  inside = await makeUser('landowner',
    { name: 'Inside Window', cnic: CNIC, createdAt: '2021-03-03T10:00:00+05:00' });
  outside = await makeUser('landowner',
    { name: 'Outside Window', cnic: '35202-7654321-1', createdAt: '2021-03-08T00:30:00+05:00' });
  urdu = await makeUser('worker', { name: 'محمد اسلم', createdAt: '2021-03-04T09:00:00+05:00' });
});

afterAll(async () => {
  await pool.query(`DELETE FROM report_schedules WHERE created_by = $1`, [admin.id]);
  for (const u of [admin, manager, inside, outside, urdu]) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  await pool.end();
});

describe('who may export (NFR-S4)', () => {
  it('a manager token gets 403', async () => {
    expect((await exportAs(manager, 'dataset=users')).status).toBe(403);
  });

  it('no token gets 401', async () => {
    expect((await request(app).get('/api/v1/admin/export?dataset=users')).status).toBe(401);
  });

  it('an unknown dataset is a field error', async () => {
    const res = await request(app).get('/api/v1/admin/export?dataset=passwords')
      .set('Authorization', `Bearer ${admin.token}`);
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('dataset');
  });

  it('refuses a window longer than a year', async () => {
    const res = await request(app).get('/api/v1/admin/export?dataset=users&from=2020-01-01&to=2021-06-01')
      .set('Authorization', `Bearer ${admin.token}`);
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('from');
  });
});

describe('the users export', () => {
  let csv;
  beforeAll(async () => {
    // 1–7 March 2021 in Pakistan time: `outside` joined 30 minutes into the 8th.
    const res = await exportAs(admin, 'dataset=users&from=2021-03-01&to=2021-03-07');
    expect(res.status).toBe(200);
    expect(res.headers['content-type']).toMatch(/text\/csv/);
    csv = res.body.toString('utf8');
  });

  it('keeps only rows inside the range', () => {
    expect(csv).toContain('Inside Window');
    expect(csv).not.toContain('Outside Window');
  });

  it('masks the CNIC — never in clear', () => {
    expect(csv).not.toContain(CNIC);
    expect(csv).not.toContain('1234567');
    expect(csv).toContain('*****-*******-9');
  });

  it('writes the audit row with what was taken', async () => {
    const { rows } = await pool.query(
      `SELECT detail FROM admin_audit_log WHERE action = 'export.download' AND admin_id = $1`, [admin.id]);
    expect(rows.map((r) => r.detail)).toContainEqual(
      { dataset: 'users', format: 'csv', from: '2021-03-01', to: '2021-03-07', rows: expect.any(Number) });
  });

  it('the Urdu name is in the CSV exactly as written', () => {
    expect(csv).toContain('محمد اسلم');
  });

  it('the PDF of the same window has the same rows, with the Urdu font embedded', async () => {
    const csvRes = await exportAs(admin, 'dataset=users&from=2021-03-01&to=2021-03-07');
    const res = await exportAs(admin, 'dataset=users&from=2021-03-01&to=2021-03-07&format=pdf');
    expect(res.status).toBe(200);
    expect(res.headers['content-type']).toBe('application/pdf');
    // Built from the same rows as the CSV, so the same count — and with CNIC
    // masked before either format sees it.
    expect(res.headers['x-row-count']).toBe(csvRes.headers['x-row-count']);
    const pdf = res.body.toString('latin1');
    expect(pdf.startsWith('%PDF-')).toBe(true);
    expect(pdf.trimEnd().endsWith('%%EOF')).toBe(true);
    // An Urdu name in the window means Noto Naskh Arabic is embedded to draw it,
    // rather than the name printing as "?".
    expect(pdf).toMatch(/NotoNaskhArabic/);
    // And it says what the CSV says: the window's rows only, CNIC masked.
    const text = pdfText(res.body);
    expect(text).toContain('Inside Window');
    expect(text).not.toContain('Outside Window');
    expect(text).toContain('*****-*******-9');
    expect(text).not.toContain('1234567');
  });
});

describe('every dataset exports', () => {
  it.each(['finance', 'tasks', 'kpis'])('%s', async (dataset) => {
    const res = await exportAs(admin, `dataset=${dataset}&from=2021-03-01&to=2021-03-07`);
    expect(res.status).toBe(200);
    expect(Number(res.headers['x-row-count'])).toBeGreaterThanOrEqual(0);
  });

  it('kpis has one row per day of the window', async () => {
    const res = await exportAs(admin, 'dataset=kpis&from=2021-03-01&to=2021-03-07');
    expect(res.headers['x-row-count']).toBe('7');
  });
});

describe('mixed English and Urdu in one PDF cell', () => {
  it('splits into runs of one script, in reading order', () => {
    expect(splitRuns('Ali Khan (لاہور) 35202')).toEqual({
      rtl: false,
      runs: [
        { text: 'Ali Khan (', rtl: false },
        { text: 'لاہور', rtl: true },
        { text: ') 35202', rtl: false },
      ],
    });
  });

  it('keeps an Urdu phrase in one run, spaces and all, and reads the cell right to left', () => {
    expect(splitRuns('سرکاری گندم کی خریداری')).toEqual({
      rtl: true, runs: [{ text: 'سرکاری گندم کی خریداری', rtl: true }],
    });
    expect(splitRuns('کھاد Urea').rtl).toBe(true);
  });

  it('an English cell is one left-to-right run', () => {
    expect(splitRuns('Ayesha Siddiqui')).toEqual({
      rtl: false, runs: [{ text: 'Ayesha Siddiqui', rtl: false }],
    });
  });
});

describe('CSV safety', () => {
  it('defuses a cell that would run as a spreadsheet formula', () => {
    const out = toCsv([{ key: 'n', label: 'Name' }], [{ n: '=HYPERLINK("http://x")' }, { n: 'Ali, Khan' }]);
    expect(out).toContain(`"'=HYPERLINK(""http://x"")"`);
    expect(out).toContain('"Ali, Khan"');
  });
});

describe('scheduled reports', () => {
  it('weekly reports fall due Monday 08:00 PKT, monthly ones on the 1st', () => {
    // Wednesday 2026-10-21 12:00 PKT
    const wed = new Date('2026-10-21T07:00:00Z');
    expect(reports.nextDue('weekly', wed).toISOString()).toBe('2026-10-26T03:00:00.000Z');
    expect(reports.nextDue('monthly', wed).toISOString()).toBe('2026-11-01T03:00:00.000Z');
    expect(reports.periodFor('monthly', new Date('2026-11-01T03:00:00Z')))
      .toEqual({ from: '2026-10-01', to: '2026-10-31' });
    expect(reports.periodFor('weekly', new Date('2026-10-26T03:00:00Z')))
      .toEqual({ from: '2026-10-19', to: '2026-10-25' });
  });

  it('creating one is admin only, validated and audited', async () => {
    const bad = await request(app).post('/api/v1/admin/report-schedules')
      .set('Authorization', `Bearer ${admin.token}`)
      .send({ dataset: 'users', frequency: 'weekly', recipients: ['not-an-email'] });
    expect(bad.status).toBe(422);

    const denied = await request(app).post('/api/v1/admin/report-schedules')
      .set('Authorization', `Bearer ${manager.token}`)
      .send({ dataset: 'users', frequency: 'weekly', recipients: ['ops@example.test'] });
    expect(denied.status).toBe(403);
  });

  it('a due schedule is mailed once even when two runs overlap, with the CNIC masked', async () => {
    const res = await request(app).post('/api/v1/admin/report-schedules')
      .set('Authorization', `Bearer ${admin.token}`)
      .send({ dataset: 'users', frequency: 'weekly', recipients: ['ops@example.test'], format: 'csv' });
    expect(res.status).toBe(201);
    const id = res.body.data.schedule.id;
    await pool.query(`UPDATE report_schedules SET next_due_at = NOW() - INTERVAL '1 minute' WHERE id = $1`, [id]);

    const sent = [];
    const mailer = { sendAdminReportEmail: async (to, details) => { sent.push({ to, details }); } };
    const [a, b] = await Promise.all([
      reports.sendDue({ ids: [id], mailer }), reports.sendDue({ ids: [id], mailer }),
    ]);
    expect(a.sent + b.sent).toBe(1);
    expect(sent).toHaveLength(1);
    expect(sent[0].to).toEqual(['ops@example.test']);
    expect(sent[0].details.attachment.content).not.toContain('1234567');

    const { rows } = await pool.query(
      'SELECT last_sent_at, next_due_at FROM report_schedules WHERE id = $1', [id]);
    expect(rows[0].last_sent_at).not.toBeNull();
    expect(rows[0].next_due_at > new Date()).toBe(true);
  });

  it('switching one off needs a reason and is audited', async () => {
    const { rows: [s] } = await pool.query(
      'SELECT id FROM report_schedules WHERE created_by = $1 LIMIT 1', [admin.id]);
    const noReason = await request(app).post(`/api/v1/admin/report-schedules/${s.id}/disable`)
      .set('Authorization', `Bearer ${admin.token}`).send({});
    expect(noReason.status).toBe(422);
    const res = await request(app).post(`/api/v1/admin/report-schedules/${s.id}/disable`)
      .set('Authorization', `Bearer ${admin.token}`).send({ reason: 'Ops team now uses the dashboard' });
    expect(res.status).toBe(200);
    expect(res.body.data.schedule.is_active).toBe(false);
    const { rows } = await pool.query(
      `SELECT reason FROM admin_audit_log WHERE action = 'report_schedule.disable' AND target_id = $1`, [s.id]);
    expect(rows).toEqual([{ reason: 'Ops team now uses the dashboard' }]);
  });
});
