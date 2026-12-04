/**
 * Paying a manager through Cropsify: the landowner pays Cropsify (Safepay
 * checkout), Cropsify pays the manager out (sandbox payout rail), and what
 * cannot finish by itself is raised to the admin.
 *
 * Safepay is stood in for, as in billing.test.js. The payout rail is the real
 * sandbox provider, steered by its magic account numbers (…0000 rejected,
 * …1111 times out) with PAYOUT_SANDBOX_SECONDS=0 so "processing" ends at the
 * next look. Earned salary comes from dates, so assignments are backdated.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const { hashPassword } = require('../src/utils/hash.utils');
const safepay = require('../src/modules/billing/safepay.provider');
const transfers = require('../src/modules/payouts/transfers.service');
const accounts = require('../src/modules/payouts/payout.accounts.service');
const mailer = require('../src/utils/email.utils');

process.env.PAYOUT_SANDBOX_SECONDS = '0';

const SQUARE = [
  { lat: 33.6290, lng: 72.9990 }, { lat: 33.6290, lng: 73.0010 },
  { lat: 33.6310, lng: 73.0010 }, { lat: 33.6310, lng: 72.9990 },
];
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(32, 1)]);
const PASSWORD = 'Payout-test-pass1';
// A valid Pakistani IBAN shape with correct check digits (built in the test below).
let owner; let manager; let stranger; let admin; let parcelId;
let trackerSeq = 0;

async function makeUser(role, password = null) {
  const hash = password ? await hashPassword(password) : 'x';
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1, $2, $3, $4, TRUE) RETURNING id, role, email, full_name`,
    [`Payout ${role}`, `payout-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, hash, role],
  );
  const u = rows[0];
  return { ...u, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get: (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  put: (p, b) => request(app).put(p).set('Authorization', `Bearer ${u.token}`).send(b),
  del: (p) => request(app).delete(p).set('Authorization', `Bearer ${u.token}`),
});

/** Assign the manager at Rs 30,000 a month, as if 15 days ago. */
async function assignBackdated(days = 15) {
  const res = await as(owner).post('/api/v1/managers/assignments',
    { parcelId, managerId: manager.id, monthlySalaryPkr: 30000 });
  expect(res.status).toBe(201);
  const id = res.body.data.assignment.id;
  await pool.query(
    'UPDATE parcel_managers SET assigned_at = assigned_at - make_interval(days => $2) WHERE id = $1', [id, days]);
  await pool.query(
    'UPDATE manager_salary_rates SET effective_from = effective_from - $2::int WHERE assignment_id = $1', [id, days]);
  return id;
}

/** The manager pays Rs 8,400 from their own pocket; the landowner approves it. */
async function ownPocketExpense(amountPkr = 8400) {
  const up = await request(app).post('/api/v1/attachments')
    .set('Authorization', `Bearer ${manager.token}`)
    .field('kind', 'expense_receipt')
    .attach('file', JPEG, { filename: 'r.jpg', contentType: 'image/jpeg' });
  const res = await as(manager).post('/api/v1/finance/expenses', {
    parcelId, category: 'fertiliser', amountPkr, paidBySubmitter: true,
    description: 'Two bags of DAP bought with my own money at the Rawat market',
    receiptAttachmentId: up.body.data.attachment.id,
  });
  expect(res.status).toBe(201);
  const id = res.body.data.expense.id;
  const ok = await as(owner).post(`/api/v1/finance/expenses/${id}/approve`, { confirm: true });
  expect(ok.status).toBe(200);
  return id;
}

const saveAccount = (body, who = manager) => as(who).put('/api/v1/payouts/account', body);
const easypaisa = (number = '03001234567') => ({ method: 'easypaisa', accountTitle: 'Payout Manager', accountNumber: number });

const payOf = async (assignmentId) => (await as(owner).get(`/api/v1/managers/assignments/${assignmentId}/pay`)).body.data;

function stubCheckout() {
  safepay.createCheckout.mockImplementation(async ({ txnRefNo }) => {
    trackerSeq += 1;
    const tracker = `track_payouttest_${Date.now()}_${trackerSeq}`;
    return { tracker, checkoutUrl: `https://sandbox.api.getsafepay.com/embedded/?tracker=${tracker}&order_id=${txnRefNo}` };
  });
}

const safepaySays = (status) => safepay.inquire.mockResolvedValue({
  status,
  code: { paid: 'TRACKER_ENDED', pending: 'TRACKER_STARTED', failed: 'TRACKER_CANCELLED' }[status],
  message: status === 'failed' ? 'The payment was cancelled' : null,
});

async function startPaying(assignmentId, kind = 'payment') {
  const res = await as(owner).post(`/api/v1/payouts/assignments/${assignmentId}/checkout`, { kind });
  expect(res.status).toBe(201);
  return res.body.data;
}

/** Safepay says paid; the app asks again; the job moves the payout on. */
async function landownerPays(transferId) {
  safepaySays('paid');
  const res = await as(owner).post(`/api/v1/payouts/transfers/${transferId}/refresh`);
  expect(res.status).toBe(200);
  return res.body.data.transfer;
}

const runJob = () => transfers.runPayouts({ ownerIds: [owner.id] });
const row = async (id) => (await pool.query(
  'SELECT payout_status, payout_attempts, issue, issue_resolved_at, resolution, received_at FROM manager_transfers WHERE id = $1', [id])).rows[0];

beforeAll(async () => {
  [owner, stranger, admin] = await Promise.all(['landowner', 'landowner', 'admin'].map((r) => makeUser(r)));
  manager = await makeUser('manager', PASSWORD);
  const res = await as(owner).post('/api/v1/parcels', { name: 'Payout test plot', coordinates: SQUARE });
  parcelId = res.body.data.parcel.id;
});

beforeEach(async () => {
  jest.restoreAllMocks();
  jest.spyOn(safepay, 'isConfigured').mockReturnValue(true);
  jest.spyOn(safepay, 'createCheckout').mockRejectedValue(new Error('createCheckout not stubbed'));
  jest.spyOn(safepay, 'inquire').mockResolvedValue({ status: 'pending', code: 'TRACKER_STARTED', message: null });
  stubCheckout();
  await pool.query('DELETE FROM manager_transfers WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM expenses WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM parcel_managers WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM payout_accounts WHERE user_id = $1', [manager.id]);
});

afterAll(async () => {
  await pool.query('DELETE FROM manager_transfers WHERE parcel_id = $1', [parcelId]);
  await pool.query("DELETE FROM admin_audit_log WHERE admin_id = $1", [admin.id]).catch(() => {});
  for (const u of [owner, manager, stranger, admin]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]).catch(() => {});
  }
  await pool.end();
});

describe('payout account', () => {
  it('checks the number before storing it, and stores it encrypted', async () => {
    const bad = await saveAccount(easypaisa('0412345678'));
    expect(bad.status).toBe(422);
    expect(bad.body.errors[0].field).toBe('accountNumber');

    const ibanBadSum = await saveAccount({ method: 'bank', accountTitle: 'Payout Manager',
      accountNumber: 'PK00HABB0000001234567890' });
    expect(ibanBadSum.status).toBe(422);
    expect(ibanBadSum.body.errors[0].message).toMatch(/does not add up/);

    const ok = await saveAccount(easypaisa('+92 300 1234567'));
    expect(ok.status).toBe(200);
    expect(ok.body.data.account).toMatchObject({ method: 'easypaisa', last4: '4567', onHold: false });
    expect(JSON.stringify(ok.body)).not.toContain('03001234567');

    const { rows } = await pool.query('SELECT account_number FROM payout_accounts WHERE user_id = $1', [manager.id]);
    expect(rows[0].account_number.startsWith('v1:')).toBe(true);
    expect((await as(owner).get('/api/v1/payouts/account')).status).toBe(403);
  });

  it('accepts a real IBAN and names its bank', () => {
    // Build check digits for a made-up HBL account the ISO way.
    const bban = 'HABB0001234567890123';
    const digits = (bban + 'PK00').replace(/[A-Z]/g, (c) => String(c.charCodeAt(0) - 55));
    const check = String(98 - Number(BigInt(digits) % 97n)).padStart(2, '0');
    const r = accounts.normaliseIban(`PK${check} ${bban}`);
    expect(r.error).toBeUndefined();
    expect(r.bankName).toBe('HBL');
  });

  it('a change needs the password and starts a safety hold', async () => {
    expect((await saveAccount(easypaisa())).status).toBe(200);
    const noPass = await saveAccount({ ...easypaisa('03111234567'), method: 'jazzcash' });
    expect(noPass.status).toBe(422);
    expect(noPass.body.errors[0].field).toBe('password');
    const wrong = await saveAccount({ ...easypaisa('03111234567'), method: 'jazzcash', password: 'nope' });
    expect(wrong.status).toBe(400);
    const ok = await saveAccount({ ...easypaisa('03111234567'), method: 'jazzcash', password: PASSWORD });
    expect(ok.status).toBe(200);
    expect(ok.body.data.account).toMatchObject({ method: 'jazzcash', onHold: true });
    const { rows } = await pool.query(
      'SELECT COUNT(*)::int AS n FROM payout_accounts WHERE user_id = $1', [manager.id]);
    expect(rows[0].n).toBe(2); // the old one is kept as history
  });
});

describe('the landowner pays through Cropsify', () => {
  it('collects salary owed plus own-pocket expenses, then pays the manager out', async () => {
    await saveAccount(easypaisa());
    const assignmentId = await assignBackdated(15);
    const expenseId = await ownPocketExpense(8400);

    const before = await payOf(assignmentId);
    expect(before.owedPkr).toBeGreaterThan(14000);
    expect(before.reimbursements.owedPkr).toBe(8400);
    expect(before.totalOwedPkr).toBeCloseTo(before.owedPkr + 8400, 2);
    expect(before.payoutAccount).toMatchObject({ method: 'easypaisa', last4: '4567' });

    // Only the landowner opens a checkout, and the amount is the server's.
    expect((await as(manager).post(`/api/v1/payouts/assignments/${assignmentId}/checkout`)).status).toBe(403);
    const { transfer, checkoutUrl } = await startPaying(assignmentId);
    expect(checkoutUrl).toContain('sandbox');
    expect(transfer).toMatchObject({ status: 'awaiting_payment', reimbursementPkr: 8400 });
    expect(transfer.amountPkr).toBeCloseTo(before.totalOwedPkr, 2);
    expect(safepay.createCheckout.mock.calls[0][0].amountPkr).toBeCloseTo(before.totalOwedPkr, 2);

    // While open, the expense is reserved for it.
    const mid = await payOf(assignmentId);
    expect(mid.reimbursements.items[0].status).toBe('in_payment');
    expect((await as(stranger).get(`/api/v1/payouts/transfers/${transfer.id}`)).status).toBe(404);

    const paid = await landownerPays(transfer.id);
    expect(['sending', 'sent']).toContain(paid.status);
    await runJob();
    const done = (await as(manager).get(`/api/v1/payouts/transfers/${transfer.id}`)).body.data;
    expect(done.transfer).toMatchObject({ status: 'sent', canConfirm: true });
    expect(done.transfer.payout.ref).toMatch(/^SBX-/);
    expect(done.events.map((e) => e.event)).toEqual(expect.arrayContaining(
      ['checkout_opened', 'payment_received', 'payout_queued', 'payout_submitted', 'payout_sent']));

    // The salary is paid and the expense repaid — nothing owed any more.
    const after = await payOf(assignmentId);
    expect(after.owedPkr).toBe(0);
    expect(after.totalOwedPkr).toBe(0);
    expect(after.payments[0]).toMatchObject({ method: 'cropsify', transfer_id: transfer.id });
    const exp = await pool.query('SELECT reimbursed_method FROM expenses WHERE id = $1', [expenseId]);
    expect(exp.rows[0].reimbursed_method).toBe('cropsify');

    // A payment that moved through Cropsify cannot be voided by hand.
    const v = await as(owner).post(`/api/v1/managers/assignments/${assignmentId}/payments/${after.payments[0].id}/void`,
      { reason: 'trying to undo it' });
    expect(v.status).toBe(409);

    const { rows: notes } = await pool.query(
      "SELECT type FROM notifications WHERE user_id = $1 AND type LIKE 'payout_%'", [manager.id]);
    expect(notes.map((n) => n.type)).toEqual(expect.arrayContaining(['payout_incoming', 'payout_sent']));

    const got = await as(manager).post(`/api/v1/payouts/transfers/${transfer.id}/received`);
    expect(got.status).toBe(200);
    expect(got.body.data.transfer.status).toBe('received');
  });

  it('"Pay & remove" removes the manager once Safepay confirms', async () => {
    await saveAccount(easypaisa());
    const assignmentId = await assignBackdated(10);
    const { transfer } = await startPaying(assignmentId, 'settlement');
    let a = await pool.query('SELECT is_active FROM parcel_managers WHERE id = $1', [assignmentId]);
    expect(a.rows[0].is_active).toBe(true); // not until the money is in

    await landownerPays(transfer.id);
    a = await pool.query('SELECT is_active FROM parcel_managers WHERE id = $1', [assignmentId]);
    expect(a.rows[0].is_active).toBe(false);
    const p = await pool.query('SELECT is_settlement FROM manager_payments WHERE transfer_id = $1', [transfer.id]);
    expect(p.rows[0].is_settlement).toBe(true);
  });

  it('a cancelled checkout charges nothing and gives the expenses back', async () => {
    const assignmentId = await assignBackdated(5);
    await ownPocketExpense(1200);
    const { transfer } = await startPaying(assignmentId);
    safepaySays('pending');
    const page = await request(app).get(`/api/v1/payouts/safepay/cancel/${transfer.ref}`);
    expect(page.status).toBe(200);
    expect(page.text).toContain('did not go through');
    expect((await row(transfer.id)).payout_status).toBe('cancelled');
    expect((await payOf(assignmentId)).reimbursements.items[0].status).toBe('owed');
  });

  it('recording a cash payment closes an open checkout so nothing is paid twice', async () => {
    const assignmentId = await assignBackdated(5);
    const { transfer } = await startPaying(assignmentId);
    safepaySays('pending');
    const owed = (await payOf(assignmentId)).owedPkr;
    const cash = await as(owner).post(`/api/v1/managers/assignments/${assignmentId}/payments`,
      { amountPkr: owed, method: 'cash' });
    expect(cash.status).toBe(201);
    const t = await pool.query('SELECT collect_status, collect_code FROM manager_transfers WHERE id = $1', [transfer.id]);
    expect(t.rows[0]).toMatchObject({ collect_status: 'failed', collect_code: 'SUPERSEDED' });
  });

  it('the return page asks Safepay rather than trusting the visit', async () => {
    await saveAccount(easypaisa());
    const assignmentId = await assignBackdated(5);
    const { transfer } = await startPaying(assignmentId);
    safepaySays('pending');
    let page = await request(app).get(`/api/v1/payouts/safepay/return/${transfer.ref}`);
    expect(page.text).toContain('Waiting for Safepay');
    safepaySays('paid');
    page = await request(app).get(`/api/v1/payouts/safepay/return/${transfer.ref}`);
    expect(page.text).toContain('paid');
    expect((await row(transfer.id)).payout_status).not.toBe('waiting');
  });
});

describe('issues and the admin', () => {
  it('no payout account: on hold with an issue, sent as soon as the manager adds one', async () => {
    const assignmentId = await assignBackdated(5);
    const { transfer } = await startPaying(assignmentId);
    const t = await landownerPays(transfer.id);
    expect(t.status).toBe('needs_account');

    const list = await as(admin).get('/api/v1/admin/payouts?view=attention');
    expect(list.status).toBe(200);
    expect(list.body.data.items.map((i) => i.id)).toContain(transfer.id);
    expect(list.body.data.counts.attention).toBeGreaterThanOrEqual(1);

    expect((await saveAccount(easypaisa())).status).toBe(200);
    await runJob();
    const r = await row(transfer.id);
    expect(r).toMatchObject({ payout_status: 'sent', resolution: 'auto_retried' });
    expect(r.issue_resolved_at).not.toBeNull();
  });

  it('a rejected account fails for good; the admin pays it by hand with a reference', async () => {
    await saveAccount(easypaisa('03001230000')); // sandbox: account does not exist
    const assignmentId = await assignBackdated(5);
    const { transfer } = await startPaying(assignmentId);
    await landownerPays(transfer.id);
    await runJob();
    expect(await row(transfer.id)).toMatchObject({ payout_status: 'failed', issue: 'payout_failed' });

    const d = await as(admin).get(`/api/v1/admin/payouts/${transfer.id}`);
    expect(d.status).toBe(200);
    expect(d.body.data.accountUsed.accountNumber).toBe('03001230000'); // the admin sees it whole
    expect(d.body.data.actions).toMatchObject({ retry: true, manual: true, resolve: true });
    expect((await as(owner).get(`/api/v1/admin/payouts/${transfer.id}`)).status).toBe(403);

    const tooShort = await as(admin).post(`/api/v1/admin/payouts/${transfer.id}/manual`, { reference: 'x' });
    expect(tooShort.status).toBe(422);
    const m = await as(admin).post(`/api/v1/admin/payouts/${transfer.id}/manual`,
      { reference: 'EP-88231907', note: 'Sent from the Cropsify Easypaisa account' });
    expect(m.status).toBe(200);
    expect(m.body.data.transfer).toMatchObject({ status: 'sent', manualReference: 'EP-88231907' });
    expect(m.body.data.transfer.issue).toMatchObject({ open: false, resolution: 'manual_payment' });
    const audit = await pool.query(
      "SELECT action FROM admin_audit_log WHERE target_id = $1 AND action = 'payout.manual'", [transfer.id]);
    expect(audit.rows).toHaveLength(1);
  });

  it('a rail that times out: one try, a 30-minute wait, a status check, one retry, then the admin', async () => {
    await saveAccount(easypaisa('03001231111')); // sandbox: times out every time
    const assignmentId = await assignBackdated(5);
    const { transfer } = await startPaying(assignmentId);
    await landownerPays(transfer.id);
    let r = await row(transfer.id);
    expect(r).toMatchObject({ payout_status: 'queued', payout_attempts: 1 });
    const { rows: [due] } = await pool.query(
      'SELECT EXTRACT(EPOCH FROM next_attempt_at - NOW())::int AS secs FROM manager_transfers WHERE id = $1', [transfer.id]);
    expect(due.secs).toBeGreaterThan(29 * 60);
    expect(due.secs).toBeLessThanOrEqual(30 * 60);
    // Not due yet: the job leaves it alone.
    await runJob();
    expect((await row(transfer.id)).payout_attempts).toBe(1);

    for (let i = 0; i < transfers.MAX_ATTEMPTS; i += 1) {
      await pool.query('UPDATE manager_transfers SET next_attempt_at = NOW() WHERE id = $1', [transfer.id]);
      await runJob();
    }
    r = await row(transfer.id);
    expect(transfers.MAX_ATTEMPTS).toBe(2);
    expect(r).toMatchObject({ payout_status: 'failed', payout_attempts: 2, issue: 'payout_failed' });
    const ev = await pool.query(
      "SELECT event FROM manager_transfer_events WHERE transfer_id = $1 AND event = 'status_checked'", [transfer.id]);
    expect(ev.rows).toHaveLength(1); // checked once, before the one retry

    // The manager fixes their number: the failed payout goes again by itself.
    expect((await saveAccount({ ...easypaisa('03007654321'), password: PASSWORD })).status).toBe(200);
    await pool.query("UPDATE payout_accounts SET usable_from = NOW() WHERE user_id = $1 AND is_current", [manager.id]);
    await pool.query('UPDATE manager_transfers SET next_attempt_at = NOW() WHERE id = $1', [transfer.id]);
    await runJob();
    await runJob();
    expect((await row(transfer.id)).payout_status).toBe('sent');
  });

  it('the admin emails the manager about a missing payout account; the payout is unchanged', async () => {
    const assignmentId = await assignBackdated(5);
    const { transfer } = await startPaying(assignmentId);
    expect((await landownerPays(transfer.id)).status).toBe('needs_account');
    const sent = jest.spyOn(mailer, 'sendPayoutIssueEmail').mockResolvedValue();
    try {
      const d = await as(admin).get(`/api/v1/admin/payouts/${transfer.id}`);
      expect(d.body.data.actions.email).toBe(true);

      const message = 'Please add your Easypaisa number under Payout details so we can send your salary.';
      const res = await as(admin).post(`/api/v1/admin/payouts/${transfer.id}/email`, { message });
      expect(res.status).toBe(200);
      expect(sent).toHaveBeenCalledTimes(1);
      expect(sent).toHaveBeenCalledWith(manager.email, expect.objectContaining({
        name: manager.full_name, ref: transfer.ref, message,
      }));
      expect(res.body.data.transfer.status).toBe('needs_account');
      expect(res.body.data.events.map((e) => e.event)).toContain('emailed');
      const audit = await pool.query(
        "SELECT reason, detail FROM admin_audit_log WHERE target_id = $1 AND action = 'payout.email'", [transfer.id]);
      expect(audit.rows).toHaveLength(1);
      expect(audit.rows[0]).toMatchObject({ reason: message, detail: expect.objectContaining({ to: 'manager' }) });

      // The landowner can be written to as well.
      expect((await as(admin).post(`/api/v1/admin/payouts/${transfer.id}/email`,
        { to: 'landowner', message: 'Your payment is safe with Cropsify until the manager adds an account.' })).status).toBe(200);
      expect(sent).toHaveBeenLastCalledWith(owner.email, expect.anything());

      // A message too short, a stranger recipient, a non-admin: refused, nothing sent.
      expect((await as(admin).post(`/api/v1/admin/payouts/${transfer.id}/email`, { message: 'hi' })).status).toBe(422);
      expect((await as(admin).post(`/api/v1/admin/payouts/${transfer.id}/email`,
        { to: 'worker', message: 'A message long enough to send.' })).status).toBe(422);
      expect((await as(owner).post(`/api/v1/admin/payouts/${transfer.id}/email`,
        { message: 'A message long enough to send.' })).status).toBe(403);
      expect(sent).toHaveBeenCalledTimes(2);
    } finally {
      sent.mockRestore();
    }
  });

  it('when the mail server refuses, the admin is told and nothing is recorded as sent', async () => {
    const assignmentId = await assignBackdated(5);
    const { transfer } = await startPaying(assignmentId);
    await landownerPays(transfer.id);
    const sent = jest.spyOn(mailer, 'sendPayoutIssueEmail').mockRejectedValue(new Error('connect ECONNREFUSED'));
    try {
      const res = await as(admin).post(`/api/v1/admin/payouts/${transfer.id}/email`,
        { message: 'Please add your payout details in the app.' });
      expect(res.status).toBe(502);
      expect(res.body.message).toMatch(/could not be sent/);
      const ev = await pool.query(
        "SELECT 1 FROM manager_transfer_events WHERE transfer_id = $1 AND event = 'emailed'", [transfer.id]);
      expect(ev.rows).toHaveLength(0);
    } finally {
      sent.mockRestore();
    }
  });

  it("the email is the admin's words, escaped, with the payment named", () => {
    const e = mailer.buildPayoutIssueEmail({
      name: 'Ali Raza', ref: 'M2026120412000012345', amountPkr: '30000.00', message: 'Add <b>your</b> number',
    });
    expect(e.subject).toBe('Cropsify — about your Rs 30,000 payment (M2026120412000012345)');
    expect(e.html).toContain('Hello Ali,');
    expect(e.html).toContain('Add &lt;b&gt;your&lt;/b&gt; number');
    expect(e.text).toContain('Add <b>your</b> number');
  });

  it('"not received" opens an issue the admin can close', async () => {
    await saveAccount(easypaisa());
    const assignmentId = await assignBackdated(5);
    const { transfer } = await startPaying(assignmentId);
    await landownerPays(transfer.id);
    await runJob();
    const nr = await as(manager).post(`/api/v1/payouts/transfers/${transfer.id}/not-received`,
      { note: 'Nothing in my Easypaisa yet' });
    expect(nr.status).toBe(200);
    expect(nr.body.data.transfer.status).toBe('disputed');
    expect((await as(manager).post(`/api/v1/payouts/transfers/${transfer.id}/not-received`, {})).status).toBe(409);

    const res = await as(admin).post(`/api/v1/admin/payouts/${transfer.id}/resolve`,
      { note: 'The network confirms delivery at 14:02 — reference SBX checked' });
    expect(res.status).toBe(200);
    expect(res.body.data.transfer.issue).toMatchObject({ open: false, resolution: 'confirmed_delivered' });
  });
});
