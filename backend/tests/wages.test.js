/**
 * Paying workers through Cropsify: the manager asks for a period's wages
 * (worked out from attendance by the server), the landowner approves and pays
 * once through Safepay, Cropsify pays each worker to their own SMS-confirmed
 * account, and the worker confirms. Wages go through Cropsify only: a new cash
 * line is refused, and a cash line left from before that rule is closed by the
 * manager (cash-paid).
 *
 * Safepay is stood in for, as in payouts.test.js. The payout rail is the real
 * sandbox (…0000 rejected, …1111 times out) with PAYOUT_SANDBOX_SECONDS=0.
 * The SMS gateway is not configured, so the account code comes back as the
 * sandbox code — exactly what the demo screen shows.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const safepay = require('../src/modules/billing/safepay.provider');
const wagesEngine = require('../src/modules/wages/wages.payouts.service');

process.env.PAYOUT_SANDBOX_SECONDS = '0';

const SQUARE = [
  { lat: 33.6390, lng: 72.9990 }, { lat: 33.6390, lng: 73.0010 },
  { lat: 33.6410, lng: 73.0010 }, { lat: 33.6410, lng: 72.9990 },
];
let owner; let manager; let admin; let stranger;
let ali; let bilal; let chand; // workers: Cropsify, one with no account at first, one with a flagged wallet
let parcelId;
const records = {}; // worker user id -> workers.id
let trackerSeq = 0;

/** A Pakistani mobile no one else in the dev database has. */
const randomPhone = () => `03${String(Math.floor(Math.random() * 1e9)).padStart(9, '0')}`;

async function makeUser(role, { phone = null } = {}) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified, phone)
     VALUES ($1, $2, 'x', $3, TRUE, $4) RETURNING id, role, email, full_name, phone`,
    [`Wages ${role} ${Math.random().toString(36).slice(2, 6)}`,
     `wages-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role, phone],
  );
  const u = rows[0];
  return { ...u, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get: (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  put: (p, b) => request(app).put(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

/** YYYY-MM-DD, `n` days before today in Pakistan. */
const daysAgo = (n) => new Date(Date.now() + 5 * 3600 * 1000 - n * 86400000).toISOString().slice(0, 10);
const FROM = daysAgo(6);
const TO = daysAgo(1);

/** Attendance written straight in: statuses for days 6..1 ago. */
async function attendance(workerUserId, statuses) {
  const workerId = records[workerUserId];
  for (const [i, status] of statuses.entries()) {
    await pool.query(
      `INSERT INTO attendance (worker_id, parcel_id, work_date, status) VALUES ($1,$2,$3,$4)
       ON CONFLICT (worker_id, work_date) DO UPDATE SET status = EXCLUDED.status`,
      [workerId, parcelId, daysAgo(6 - i), status],
    );
  }
}

/** The worker adds a wallet and confirms it with the (sandbox) SMS code. */
async function confirmedWallet(worker, number = worker.phone, method = 'easypaisa') {
  const start = await as(worker).put('/api/v1/payouts/account', { method, accountTitle: 'Wages Worker', accountNumber: number });
  expect(start.status).toBe(200);
  expect(start.body.message).toBe('Code sent');
  const ok = await as(worker).post('/api/v1/payouts/account/verify',
    { requestId: start.body.data.pending.id, code: start.body.data.sandboxCode });
  expect(ok.status).toBe(200);
  return ok.body.data.account;
}

function stubCheckout() {
  safepay.createCheckout.mockImplementation(async ({ txnRefNo }) => {
    trackerSeq += 1;
    const tracker = `track_wagestest_${Date.now()}_${trackerSeq}`;
    return { tracker, checkoutUrl: `https://sandbox.api.getsafepay.com/embedded/?tracker=${tracker}&order_id=${txnRefNo}` };
  });
}

const safepaySays = (status) => safepay.inquire.mockResolvedValue({
  status, code: { paid: 'TRACKER_ENDED', pending: 'TRACKER_STARTED', failed: 'TRACKER_CANCELLED' }[status], message: null,
});

const runJob = () => wagesEngine.runWagePayouts({ ownerIds: [owner.id] });

async function sendRequest(lines, { from = FROM, to = TO } = {}) {
  return as(manager).post('/api/v1/wages/requests', { parcelId, from, to, lines });
}

/** The landowner approves, Safepay says paid, the app asks again. */
async function approveAndPay(requestId) {
  const start = await as(owner).post(`/api/v1/wages/requests/${requestId}/approve`);
  expect(start.status).toBe(201);
  expect(start.body.data.checkoutUrl).toContain('sandbox.api.getsafepay.com');
  safepaySays('paid');
  const res = await as(owner).post(`/api/v1/wages/requests/${requestId}/refresh`);
  expect(res.status).toBe(200);
  return res.body.data.request;
}

const lineOf = (req, user) => req.lines.find((l) => l.workerId === records[user.id]);
const lineRow = async (id) => (await pool.query(
  'SELECT payout_status, payout_attempts, issue, issue_resolved_at, received_at, flag_released_at FROM wage_request_lines WHERE id = $1',
  [id])).rows[0];

beforeAll(async () => {
  [owner, stranger, admin] = await Promise.all(['landowner', 'landowner', 'admin'].map((r) => makeUser(r)));
  manager = await makeUser('manager', { phone: randomPhone() });
  [ali, bilal, chand] = await Promise.all([1, 2, 3].map(() => makeUser('worker', { phone: randomPhone() })));
  const parcel = await as(owner).post('/api/v1/parcels', { name: 'Wages test plot', coordinates: SQUARE });
  parcelId = parcel.body.data.parcel.id;
  const assign = await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id, monthlySalaryPkr: 30000 });
  expect(assign.status).toBe(201);
  for (const w of [ali, bilal, chand]) {
    const res = await as(manager).post('/api/v1/workers', { parcelId, userId: w.id, dailyWagePkr: 1000, lateDeductionPct: 20 });
    expect(res.status).toBe(201);
    records[w.id] = res.body.data.worker.id;
  }
});

beforeEach(async () => {
  jest.restoreAllMocks();
  jest.spyOn(safepay, 'isConfigured').mockReturnValue(true);
  jest.spyOn(safepay, 'createCheckout').mockRejectedValue(new Error('createCheckout not stubbed'));
  jest.spyOn(safepay, 'inquire').mockResolvedValue({ status: 'pending', code: 'TRACKER_STARTED', message: null });
  stubCheckout();
  await pool.query('DELETE FROM wage_requests WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM attendance WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM payout_account_requests WHERE user_id = ANY($1::uuid[])', [[ali.id, bilal.id, chand.id, manager.id]]);
  await pool.query('DELETE FROM payout_accounts WHERE user_id = ANY($1::uuid[])', [[ali.id, bilal.id, chand.id, manager.id]]);
});

afterAll(async () => {
  await pool.query('DELETE FROM wage_requests WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM admin_audit_log WHERE admin_id = $1', [admin.id]).catch(() => {});
  for (const u of [owner, manager, stranger, admin, ali, bilal, chand]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]).catch(() => {});
  }
  await pool.end();
});

describe('a worker’s payout account', () => {
  it('only counts once the worker types the code texted to their own phone', async () => {
    const start = await as(ali).put('/api/v1/payouts/account',
      { method: 'jazzcash', accountTitle: 'Ali Worker', accountNumber: ali.phone });
    expect(start.status).toBe(200);
    expect(start.body.data.pending.sentTo).toBe(`•••• ${ali.phone.slice(-4)}`);
    expect(start.body.data.account).toBeNull(); // nothing saved yet
    expect(start.body.data.sandboxCode).toMatch(/^\d{6}$/);

    const wrongCode = start.body.data.sandboxCode === '000000' ? '111111' : '000000';
    const wrong = await as(ali).post('/api/v1/payouts/account/verify', { requestId: start.body.data.pending.id, code: wrongCode });
    expect(wrong.status).toBe(422);
    expect(wrong.body.errors[0].field).toBe('code');

    // Someone else cannot use the worker's code request.
    const other = await as(bilal).post('/api/v1/payouts/account/verify',
      { requestId: start.body.data.pending.id, code: start.body.data.sandboxCode });
    expect(other.status).toBe(422);

    const ok = await as(ali).post('/api/v1/payouts/account/verify',
      { requestId: start.body.data.pending.id, code: start.body.data.sandboxCode });
    expect(ok.status).toBe(200);
    expect(ok.body.data.account).toMatchObject({ method: 'jazzcash', last4: ali.phone.slice(-4), verifiedVia: 'sms_code' });

    // A code works once.
    const again = await as(ali).post('/api/v1/payouts/account/verify',
      { requestId: start.body.data.pending.id, code: start.body.data.sandboxCode });
    expect(again.status).toBe(422);
  });

  it('answers the worker in Urdu', async () => {
    const res = await request(app).put('/api/v1/payouts/account').set('Authorization', `Bearer ${ali.token}`)
      .set('Accept-Language', 'ur').send({ method: 'easypaisa', accountTitle: 'Ali Worker', accountNumber: '0412' });
    expect(res.status).toBe(422);
    expect(res.body.errors[0].message).toMatch(/[؀-ۿ]/);
  });
});

describe('a wage request', () => {
  it('is worked out from attendance, paid once by the landowner, and paid out to each worker', async () => {
    await confirmedWallet(ali);
    await attendance(ali.id, ['present', 'present', 'late', 'present', 'absent', 'present']); // 4×1000 + 800
    await attendance(bilal.id, ['present', 'present', 'present', 'leave', 'present', 'present']); // 5×1000

    const preview = await as(manager).get(`/api/v1/wages/preview?parcelId=${parcelId}&from=${FROM}&to=${TO}`);
    expect(preview.status).toBe(200);
    const pAli = preview.body.data.workers.find((w) => w.workerId === records[ali.id]);
    const pBilal = preview.body.data.workers.find((w) => w.workerId === records[bilal.id]);
    expect(pAli).toMatchObject({ earnedPkr: 4800, canCropsify: true, suggestedMethod: 'cropsify' });
    expect(pAli.days).toEqual({ present: 4, late: 1, absent: 1, leave: 0 });
    // Through Cropsify only: no cash suggested, even for a worker with no account yet.
    expect(pBilal).toMatchObject({ earnedPkr: 5000, canCropsify: false, suggestedMethod: 'cropsify' });

    // A changed amount needs a reason; a client-sent amount is ignored.
    const noReason = await sendRequest([{ workerId: records[ali.id], payMethod: 'cropsify', adjustmentPkr: 500 }]);
    expect(noReason.status).toBe(422);
    expect(noReason.body.errors[0].field).toBe('lines[0].adjustmentReason');
    // No account: refused, telling the manager where the worker adds one.
    const noAccount = await sendRequest([{ workerId: records[bilal.id], payMethod: 'cropsify' }]);
    expect(noAccount.status).toBe(422);
    expect(noAccount.body.errors[0]).toMatchObject({ field: 'lines[0].payMethod', message: expect.stringContaining('Wallet tab') });
    // Cash is no longer a way to pay, for a worker with or without an account.
    const cash = await sendRequest([{ workerId: records[bilal.id], payMethod: 'cash' }]);
    expect(cash.status).toBe(422);
    expect(cash.body.errors[0].field).toBe('lines[0].payMethod');

    await confirmedWallet(bilal);
    const sent = await sendRequest([
      { workerId: records[ali.id], payMethod: 'cropsify', adjustmentPkr: 500, adjustmentReason: 'Stayed late for the wheat harvest', amountPkr: 999999 },
      { workerId: records[bilal.id] }, // no method given: Cropsify
    ]);
    expect(sent.status).toBe(201);
    const req = sent.body.data.request;
    expect(req).toMatchObject({ cropsifyPkr: 10300, cashPkr: 0, totalPkr: 10300, status: 'awaiting_approval', canWithdraw: true });
    expect(lineOf(req, ali)).toMatchObject({ earnedPkr: 4800, adjustmentPkr: 500, amountPkr: 5300, status: 'awaiting_approval' });

    // The same days cannot be asked for twice.
    const twice = await sendRequest([{ workerId: records[ali.id], payMethod: 'cropsify' }]);
    expect(twice.status).toBe(409);

    // Only the landowner decides; a stranger does not even see it.
    expect((await as(manager).post(`/api/v1/wages/requests/${req.id}/approve`)).status).toBe(403);
    expect((await as(stranger).post(`/api/v1/wages/requests/${req.id}/approve`)).status).toBe(404);
    const ownerView = await as(owner).get(`/api/v1/wages/requests/${req.id}`);
    expect(ownerView.body.data.request).toMatchObject({ canApprove: true, canReject: true });

    // Safepay is asked once for the whole request: every line goes through Cropsify.
    const paid = await approveAndPay(req.id);
    expect(safepay.createCheckout).toHaveBeenCalledWith(expect.objectContaining({ amountPkr: 10300 }));
    // Only Cropsify lines and a zero-second sandbox: the refresh carries it all the way.
    expect(paid.status).toBe('completed');

    await runJob();
    const delivered = (await as(owner).get(`/api/v1/wages/requests/${req.id}`)).body.data.request;
    expect(lineOf(delivered, ali)).toMatchObject({ status: 'sent', canConfirm: true });
    expect(lineOf(delivered, bilal)).toMatchObject({ status: 'sent', canConfirm: true });

    // Each worker sees and confirms their own; then the request is complete.
    const mine = await as(ali).get('/api/v1/wages/mine');
    const myLine = mine.body.data.lines.find((l) => l.requestId === req.id);
    expect(myLine).toMatchObject({ amountPkr: 5300, status: 'sent' });
    expect((await as(ali).post(`/api/v1/wages/lines/${myLine.id}/received`)).status).toBe(200);
    // Not a cash line, so the manager has nothing to mark paid by hand.
    const bilalLine = lineOf(delivered, bilal);
    expect((await as(manager).post(`/api/v1/wages/lines/${bilalLine.id}/cash-paid`)).status).toBe(409);
    expect((await as(bilal).post(`/api/v1/wages/lines/${bilalLine.id}/received`)).status).toBe(200);

    const done = (await as(owner).get(`/api/v1/wages/requests/${req.id}`)).body.data;
    expect(done.request.status).toBe('completed');
    expect(done.events.map((e) => e.event)).toEqual(expect.arrayContaining(
      ['requested', 'checkout_opened', 'payment_received', 'approved', 'payout_submitted', 'payout_sent', 'received', 'completed']));
    expect(done.events.map((e) => e.event)).not.toContain('cash_paid');
  });

  it('a rejected request frees the days to ask for again', async () => {
    await confirmedWallet(bilal);
    await attendance(bilal.id, ['present', 'present', 'present', 'present', 'present', 'present']);
    const first = (await sendRequest([{ workerId: records[bilal.id], payMethod: 'cropsify' }])).body.data.request;
    const noReason = await as(owner).post(`/api/v1/wages/requests/${first.id}/reject`, {});
    expect(noReason.status).toBe(422);
    const rejected = await as(owner).post(`/api/v1/wages/requests/${first.id}/reject`, { reason: 'Two of these days were rain days' });
    expect(rejected.status).toBe(200);
    expect(rejected.body.data.request.status).toBe('rejected');

    const second = await sendRequest([{ workerId: records[bilal.id], payMethod: 'cropsify' }]);
    expect(second.status).toBe(201);
    expect(second.body.data.request).toMatchObject({ cropsifyPkr: 6000, totalPkr: 6000 });
  });

  it('a cash line left from before the Cropsify-only rule is approved without Safepay and closed by the manager', async () => {
    await confirmedWallet(bilal);
    await attendance(bilal.id, ['present', 'present', 'present', 'present', 'present', 'present']);
    const sent = (await sendRequest([{ workerId: records[bilal.id] }])).body.data.request;
    // Made the way the app made cash lines before the rule: no API does it now.
    await pool.query("UPDATE wage_request_lines SET pay_method = 'cash' WHERE wage_request_id = $1", [sent.id]);
    await pool.query('UPDATE wage_requests SET cash_pkr = total_pkr, cropsify_pkr = 0 WHERE id = $1', [sent.id]);

    const approved = await as(owner).post(`/api/v1/wages/requests/${sent.id}/approve`);
    expect(approved.status).toBe(200);
    expect(approved.body.data.checkoutUrl).toBeNull();
    expect(safepay.createCheckout).not.toHaveBeenCalled();
    expect(approved.body.data.request.status).toBe('approved');
    const line = approved.body.data.request.lines[0];
    expect(line.status).toBe('cash_due');

    // The worker cannot confirm it before the manager marks it paid.
    expect((await as(bilal).post(`/api/v1/wages/lines/${line.id}/received`)).status).toBe(409);
    expect((await as(manager).post(`/api/v1/wages/lines/${line.id}/cash-paid`)).status).toBe(200);
    expect((await as(bilal).post(`/api/v1/wages/lines/${line.id}/received`)).status).toBe(200);
    const done = (await as(owner).get(`/api/v1/wages/requests/${sent.id}`)).body.data;
    expect(done.request.status).toBe('completed');
    expect(done.events.map((e) => e.event)).toContain('cash_paid');
  });

  it('a cancelled checkout charges nothing and the landowner can pay again', async () => {
    await confirmedWallet(ali);
    await attendance(ali.id, ['present', 'present', 'present', 'present', 'present', 'present']);
    const req = (await sendRequest([{ workerId: records[ali.id], payMethod: 'cropsify' }])).body.data.request;
    await as(owner).post(`/api/v1/wages/requests/${req.id}/approve`);
    const cancelled = await as(owner).post(`/api/v1/wages/requests/${req.id}/cancel-checkout`);
    expect(cancelled.status).toBe(200);
    expect(cancelled.body.data.request).toMatchObject({ status: 'payment_failed', canApprove: true });
    const paid = await approveAndPay(req.id);
    // One Cropsify line and a zero-second sandbox: the refresh carries it all the way.
    expect(paid.status).toBe('completed');
    const { rows } = await pool.query('SELECT old_trackers FROM wage_requests WHERE id = $1', [req.id]);
    expect(rows[0].old_trackers).toHaveLength(1); // the replaced checkout is remembered
  });
});

describe('issues and the admin', () => {
  it('a wallet on another user’s phone is held until support releases it', async () => {
    await confirmedWallet(chand, manager.phone); // the manager's own number
    await attendance(chand.id, ['present', 'present', 'present', 'present', 'present', 'present']);
    const preview = await as(manager).get(`/api/v1/wages/preview?parcelId=${parcelId}&from=${FROM}&to=${TO}`);
    const p = preview.body.data.workers.find((w) => w.workerId === records[chand.id]);
    expect(p.flags.map((f) => f.code)).toEqual(expect.arrayContaining(['other_user_phone', 'not_own_phone']));

    const req = (await sendRequest([{ workerId: records[chand.id], payMethod: 'cropsify' }])).body.data.request;
    expect(lineOf(req, chand).flags.find((f) => f.code === 'other_user_phone').holds).toBe(true);
    const paid = await approveAndPay(req.id);
    const line = lineOf(paid, chand);
    expect(line.status).toBe('held');
    expect(await lineRow(line.id)).toMatchObject({ payout_status: 'on_hold', issue: 'account_flagged', payout_attempts: 0 });

    const queue = await as(admin).get('/api/v1/admin/wage-payouts?view=attention');
    expect(queue.body.data.items.map((i) => i.id)).toContain(line.id);
    const detail = await as(admin).get(`/api/v1/admin/wage-payouts/${line.id}`);
    expect(detail.body.data.actions).toMatchObject({ release: true, retry: true });
    expect(detail.body.data.currentAccount.accountNumber).toBe(manager.phone);

    const released = await as(admin).post(`/api/v1/admin/wage-payouts/${line.id}/retry`, { note: 'Called Chand — his brother’s phone' });
    expect(released.status).toBe(200);
    await runJob();
    expect(await lineRow(line.id)).toMatchObject({ payout_status: 'sent' });
    const { rows } = await pool.query("SELECT 1 FROM admin_audit_log WHERE admin_id = $1 AND target_id = $2 AND action = 'payout.retry'", [admin.id, line.id]);
    expect(rows).toHaveLength(1);
  });

  it('a rejected account fails for good; support pays it by hand', async () => {
    await confirmedWallet(ali, '03009990000'); // sandbox: …0000 is rejected
    await attendance(ali.id, ['present', 'present', 'present', 'present', 'present', 'present']);
    const req = (await sendRequest([{ workerId: records[ali.id], payMethod: 'cropsify' }])).body.data.request;
    const paid = await approveAndPay(req.id);
    const line = lineOf(paid, ali);
    await runJob();
    expect(await lineRow(line.id)).toMatchObject({ payout_status: 'failed', issue: 'payout_failed', payout_attempts: 1 });

    const manual = await as(admin).post(`/api/v1/admin/wage-payouts/${line.id}/manual`, { reference: 'EP-778812', note: 'Sent from the Cropsify Easypaisa' });
    expect(manual.status).toBe(200);
    expect(manual.body.data.line).toMatchObject({ status: 'sent', manualReference: 'EP-778812' });
    expect(manual.body.data.line.issue.open).toBe(false);
  });

  it('“not received” opens an issue the admin can close', async () => {
    await confirmedWallet(ali);
    await attendance(ali.id, ['present', 'present', 'present', 'present', 'present', 'present']);
    const req = (await sendRequest([{ workerId: records[ali.id], payMethod: 'cropsify' }])).body.data.request;
    const line = lineOf(await approveAndPay(req.id), ali);
    await runJob();
    const report = await as(ali).post(`/api/v1/wages/lines/${line.id}/not-received`, { note: 'Nothing in my JazzCash' });
    expect(report.status).toBe(200);
    expect(report.body.data.line.status).toBe('disputed');
    expect((await as(ali).post(`/api/v1/wages/lines/${line.id}/not-received`, {})).status).toBe(409);

    const closed = await as(admin).post(`/api/v1/admin/wage-payouts/${line.id}/resolve`, { note: 'Checked with Easypaisa: delivered at 14:02' });
    expect(closed.status).toBe(200);
    expect(closed.body.data.line.issue.open).toBe(false);
  });

  it('a worker with no account yet: on hold, sent as soon as they confirm one', async () => {
    // The account is removed after the request was made (e.g. the worker reset it).
    await confirmedWallet(ali);
    await attendance(ali.id, ['present', 'present', 'present', 'present', 'present', 'present']);
    const req = (await sendRequest([{ workerId: records[ali.id], payMethod: 'cropsify' }])).body.data.request;
    await pool.query('DELETE FROM payout_accounts WHERE user_id = $1', [ali.id]);
    const line = lineOf(await approveAndPay(req.id), ali);
    expect(await lineRow(line.id)).toMatchObject({ payout_status: 'on_hold', issue: 'no_account' });
    await confirmedWallet(ali);
    await runJob();
    expect(await lineRow(line.id)).toMatchObject({ payout_status: 'sent' });
  });
});

describe('removing a worker', () => {
  it('is refused while they have worked days no wage request covers, and allowed once one does', async () => {
    const dawood = await makeUser('worker', { phone: randomPhone() });
    try {
      const reg = await as(manager).post('/api/v1/workers', { parcelId, userId: dawood.id, dailyWagePkr: 1000 });
      expect(reg.status).toBe(201);
      records[dawood.id] = reg.body.data.worker.id;
      const remove = () => request(app).delete(`/api/v1/workers/${records[dawood.id]}`)
        .set('Authorization', `Bearer ${manager.token}`);

      await attendance(dawood.id, ['present', 'late', 'absent', 'present', 'leave', 'present']);
      const refused = await remove();
      expect(refused.status).toBe(409);
      expect(refused.body).toMatchObject({ code: 'UNPAID_WAGES', days: 4, firstDay: FROM, lastDay: TO });

      // A request that is only sent already covers the days: the payout goes to their login.
      await confirmedWallet(dawood);
      const sent = await sendRequest([{ workerId: records[dawood.id], payMethod: 'cropsify' }]);
      expect(sent.status).toBe(201);
      expect((await remove()).status).toBe(200);
      expect((await as(manager).get(`/api/v1/workers?parcelId=${parcelId}`)).body.data.workers
        .some((w) => w.id === records[dawood.id])).toBe(false);
    } finally {
      await pool.query('DELETE FROM users WHERE id = $1', [dawood.id]).catch(() => {});
    }
  });

  it('is allowed straight away for a worker with no unpaid days', async () => {
    const res = await as(manager).post('/api/v1/workers', { parcelId, fullName: 'Short Stay', phone: randomPhone(), dailyWagePkr: 800 });
    expect(res.status).toBe(201);
    const del = await request(app).delete(`/api/v1/workers/${res.body.data.worker.id}`)
      .set('Authorization', `Bearer ${manager.token}`);
    expect(del.status).toBe(200);
  });
});

describe('the manager paying a worker directly', () => {
  // A fresh worker per test: Pay & remove takes them off the parcel.
  async function hire() {
    const w = await makeUser('worker', { phone: randomPhone() });
    const reg = await as(manager).post('/api/v1/workers', { parcelId, userId: w.id, dailyWagePkr: 1000, lateDeductionPct: 20 });
    expect(reg.status).toBe(201);
    records[w.id] = reg.body.data.worker.id;
    return w;
  }
  const hired = [];
  const owedOf = async (w) => (await as(manager).get(`/api/v1/wages/workers/${records[w.id]}/owed`)).body.data.owed;
  const pay = (w, body) => as(manager).post(`/api/v1/wages/workers/${records[w.id]}/pay`, body);
  const stillHired = async (w) => (await pool.query('SELECT is_active FROM workers WHERE id = $1', [records[w.id]])).rows[0].is_active;

  afterAll(async () => {
    for (const w of hired) await pool.query('DELETE FROM users WHERE id = $1', [w.id]).catch(() => {});
  });

  it('owes days worked × the daily wage, a late day less the deduction', async () => {
    const w = await hire(); hired.push(w);
    await attendance(w.id, ['present', 'late', 'absent', 'present', 'leave', 'present']);
    const owed = await owedOf(w);
    expect(owed).toMatchObject({ owedPkr: 3800, days: { present: 3, late: 1 }, periodStart: FROM, openRequest: null });
    // Only the manager pays this way.
    expect((await as(owner).get(`/api/v1/wages/workers/${records[w.id]}/owed`)).status).toBe(403);
  });

  it('Pay & remove through Cropsify: removed only once Safepay confirms the manager paid', async () => {
    const w = await hire(); hired.push(w);
    await confirmedWallet(w);
    await attendance(w.id, ['present', 'present', 'present', 'absent', 'absent', 'absent']);

    const start = await pay(w, { method: 'cropsify', settle: true });
    expect(start.status).toBe(201);
    expect(start.body.data.checkoutUrl).toContain('sandbox.api.getsafepay.com');
    const req = start.body.data.request;
    expect(req).toMatchObject({ paidBy: 'manager', settlesWorker: true, totalPkr: 3000, canCheckPayment: true, status: 'awaiting_payment' });

    // Not paid yet: still hired, and a plain remove is still refused.
    expect(await stillHired(w)).toBe(true);
    const del = await request(app).delete(`/api/v1/workers/${records[w.id]}`).set('Authorization', `Bearer ${manager.token}`);
    expect(del.status).toBe(409);
    // The landowner sees it but has nothing to approve or reject.
    const seen = (await as(owner).get(`/api/v1/wages/requests/${req.id}`)).body.data.request;
    expect(seen).toMatchObject({ canApprove: false, canReject: false });
    expect((await as(owner).post(`/api/v1/wages/requests/${req.id}/approve`)).status).toBe(404);

    safepaySays('paid');
    const done = (await as(manager).post(`/api/v1/wages/requests/${req.id}/refresh`)).body.data.request;
    expect(done.status).not.toBe('awaiting_payment');
    expect(await stillHired(w)).toBe(false);
    await runJob();
    expect(await lineRow(done.lines[0].id)).toMatchObject({ payout_status: 'sent' });
  });

  it('Pay settles the days once Safepay confirms; Pay & remove with nothing owed just removes', async () => {
    const w = await hire(); hired.push(w);
    await confirmedWallet(w);
    await attendance(w.id, ['present', 'present', 'absent', 'absent', 'absent', 'absent']);

    // Cash is not a way to pay any more.
    const cash = await pay(w, { method: 'cash' });
    expect(cash.status).toBe(422);
    expect(cash.body.errors[0].field).toBe('method');

    const start = await pay(w, {});
    expect(start.status).toBe(201);
    expect(start.body.data.checkoutUrl).toContain('sandbox.api.getsafepay.com');
    expect(start.body.data.request).toMatchObject({ paidBy: 'manager', settlesWorker: false, totalPkr: 2000 });
    safepaySays('paid');
    await as(manager).post(`/api/v1/wages/requests/${start.body.data.request.id}/refresh`);
    expect((await owedOf(w)).owedPkr).toBe(0);
    expect((await pay(w, {})).body.code).toBe('NOTHING_OWED');

    const out = await pay(w, { settle: true });
    expect(out.status).toBe(201);
    expect(out.body.data.removed).toBe(true);
    expect(await stillHired(w)).toBe(false);
  });

  it('a worker with no payout details cannot be paid until they add an account', async () => {
    const w = await hire(); hired.push(w);
    await attendance(w.id, ['present', 'absent', 'absent', 'absent', 'absent', 'absent']);
    const res = await pay(w, { method: 'cropsify', settle: true });
    expect(res.status).toBe(422);
    expect(res.body.errors[0]).toMatchObject({ field: 'method', message: expect.stringContaining('Wallet tab') });
    expect(await stillHired(w)).toBe(true);
  });
});
