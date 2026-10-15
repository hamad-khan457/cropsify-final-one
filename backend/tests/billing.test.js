/**
 * Billing & plan: Free limits enforced by the server, Pro bought one prepaid
 * month at a time through JazzCash's Mobile Wallet API.
 *
 * JazzCash is stood in for (no network, no credentials), except the secure
 * hash, which is computed and checked for real — an altered answer must never
 * read as "paid".
 */
const crypto = require('crypto');
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const provider = require('../src/modules/billing/jazzcash.provider');
const repo = require('../src/modules/billing/billing.repository');
const notifications = require('../src/modules/notifications/notification.service');
const mailer = require('../src/utils/email.utils');
const { runBillingRenewals } = require('../src/jobs/billing.jobs');

jest.spyOn(mailer, 'sendManagerInviteEmail').mockResolvedValue();

const SALT = 'test_integrity_salt';
const DAY = 24 * 60 * 60 * 1000;
const WALLET = { mobileNumber: '03001234567', cnicLast6: '345678' };
const users = [];
let owner; let manager1; let manager2; let worker; let mgrRole;

const SQUARE = (i) => [
  { lat: 33.70 + i * 0.01, lng: 73.00 }, { lat: 33.70 + i * 0.01, lng: 73.002 },
  { lat: 33.702 + i * 0.01, lng: 73.002 }, { lat: 33.702 + i * 0.01, lng: 73.00 },
];

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1, $2, 'x', $3, TRUE) RETURNING id, role, email`,
    [`Billing ${role}`, `bill-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  users.push(u.id);
  return { ...u, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get: (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  put: (p, b) => request(app).put(p).set('Authorization', `Bearer ${u.token}`).send(b),
});

const addParcel = (u, i) => as(u).post('/api/v1/parcels', { name: `Bill plot ${i}`, coordinates: SQUARE(i) });

/** What the provider hands back for a JazzCash answer. */
const outcome = (status, over = {}) => ({
  status, code: { paid: '000', pending: '157', failed: '999', unknown: null }[status],
  message: null, retrievalRef: 'R123', ...over,
});

const daysFromNow = (iso) => (new Date(iso) - Date.now()) / DAY;

beforeAll(async () => {
  owner = await makeUser('landowner');
  manager1 = await makeUser('manager');
  manager2 = await makeUser('manager');
  worker = await makeUser('worker');
  mgrRole = manager1;
});

afterAll(async () => {
  await pool.query('DELETE FROM users WHERE id = ANY($1)', [users]);
  await pool.end();
});

let savedDefault;
beforeEach(async () => {
  savedDefault = process.env.BILLING_DEFAULT_PLAN;
  delete process.env.BILLING_DEFAULT_PLAN; // the real default: Free
  process.env.JAZZCASH_MERCHANT_ID = 'MC_TEST';
  process.env.JAZZCASH_PASSWORD = 'pw_test';
  process.env.JAZZCASH_INTEGRITY_SALT = SALT;
  jest.restoreAllMocks();
  jest.spyOn(mailer, 'sendManagerInviteEmail').mockResolvedValue();
  // Nothing in here may reach the real JazzCash.
  jest.spyOn(provider, 'chargeWallet').mockRejectedValue(new Error('chargeWallet not stubbed'));
  jest.spyOn(provider, 'inquire').mockRejectedValue(new Error('inquire not stubbed'));
  await pool.query('DELETE FROM payments WHERE user_id = $1', [owner.id]);
  await pool.query('DELETE FROM subscriptions WHERE user_id = $1', [owner.id]);
  await pool.query('DELETE FROM manager_invitations WHERE landowner_id = $1', [owner.id]);
  await pool.query('DELETE FROM parcels WHERE owner_id = $1', [owner.id]);
});

afterEach(() => {
  if (savedDefault === undefined) delete process.env.BILLING_DEFAULT_PLAN;
  else process.env.BILLING_DEFAULT_PLAN = savedDefault;
  delete process.env.JAZZCASH_MERCHANT_ID;
  delete process.env.JAZZCASH_PASSWORD;
  delete process.env.JAZZCASH_INTEGRITY_SALT;
});

describe('Free plan limits, counted by the server', () => {
  it('allows two parcels and refuses a third with 402 PLAN_LIMIT', async () => {
    expect((await addParcel(owner, 1)).status).toBe(201);
    expect((await addParcel(owner, 2)).status).toBe(201);

    const third = await addParcel(owner, 3);
    expect(third.status).toBe(402);
    expect(third.body).toEqual(expect.objectContaining({ code: 'PLAN_LIMIT', limit: 'parcels', plan: 'free', max: 2 }));
    const { rows } = await pool.query('SELECT COUNT(*)::int c FROM parcels WHERE owner_id = $1', [owner.id]);
    expect(rows[0].c).toBe(2);
  });

  it('limits nothing but parcels: a second and third manager are fine on Free', async () => {
    const p1 = (await addParcel(owner, 1)).body.data.parcel.id;
    const p2 = (await addParcel(owner, 2)).body.data.parcel.id;

    expect((await as(owner).post('/api/v1/managers/assignments', { parcelId: p1, managerId: manager1.id })).status).toBe(201);
    expect((await as(owner).post('/api/v1/managers/assignments', { parcelId: p2, managerId: manager2.id })).status).toBe(201);
    // A third manager means freeing a parcel first: one manager per parcel.
    const held = await as(owner).get(`/api/v1/managers/assignments?parcelId=${p1}`);
    await request(app).delete(`/api/v1/managers/assignments/${held.body.data.assignments[0].id}`)
      .set('Authorization', `Bearer ${owner.token}`);
    const invite = await as(owner).post('/api/v1/managers/invitations', { parcelId: p1, email: `new-${Date.now()}@example.test` });
    expect(invite.status).not.toBe(402);
  });

  it('includes satellite health on Free', async () => {
    const p1 = (await addParcel(owner, 1)).body.data.parcel.id;
    const res = await as(owner).get(`/api/v1/satellite/parcels/${p1}`);
    expect(res.status).toBe(200);
  });

  it('shows the plan, limits and usage', async () => {
    await addParcel(owner, 1);
    const res = await as(owner).get('/api/v1/billing');
    expect(res.status).toBe(200);
    expect(res.body.data).toEqual(expect.objectContaining({
      plan: 'free', planName: 'Cropsify Free', source: null, paidUntil: null, wallet: null,
      pendingPayment: null, usage: { parcels: 1, managers: 0 }, paymentsEnabled: true, canPay: true,
    }));
    expect(res.body.data.limits).toEqual({ parcels: 2, managers: null, satellite: true });
    expect(res.body.data.pro).toEqual(expect.objectContaining({ pricePkr: 4500, interval: 'month', periodDays: 30 }));
  });
});

describe('JazzCash secure hash', () => {
  beforeEach(() => { process.env.JAZZCASH_INTEGRITY_SALT = SALT; });

  it('is HMAC-SHA256 over the salt and the non-empty pp_ values in key order', () => {
    const fields = { pp_TxnRefNo: 'T1', pp_Amount: '450000', pp_Empty: '', ppmpf_1: '', other: 'ignored' };
    // Keys sorted: pp_Amount, pp_Empty (skipped, empty), pp_TxnRefNo, ppmpf_1 (skipped, empty).
    const expected = crypto.createHmac('sha256', SALT).update(`${SALT}&450000&T1`).digest('hex').toUpperCase();
    expect(provider.sign(fields)).toBe(expected);
  });

  it('a signed 000 is paid; an altered or unsigned 000 is not', () => {
    const answer = { pp_ResponseCode: '000', pp_ResponseMessage: 'Thank you', pp_TxnRefNo: 'T1', pp_Amount: '450000' };
    const signed = { ...answer, pp_SecureHash: provider.sign(answer) };
    expect(provider.walletOutcome(signed).status).toBe('paid');

    const altered = { ...signed, pp_Amount: '100' };
    expect(provider.verify(altered)).toBe(false);
    expect(provider.walletOutcome(altered).status).toBe('pending');
    expect(provider.walletOutcome(answer).status).toBe('pending');
  });

  it('a decline is failed with JazzCash’s message; 157 is pending', () => {
    const decline = { pp_ResponseCode: '999', pp_ResponseMessage: 'Insufficient balance', pp_TxnRefNo: 'T1' };
    expect(provider.walletOutcome({ ...decline, pp_SecureHash: provider.sign(decline) }))
      .toEqual(expect.objectContaining({ status: 'failed', message: 'Insufficient balance' }));
    const waiting = { pp_ResponseCode: '157', pp_TxnRefNo: 'T1' };
    expect(provider.walletOutcome({ ...waiting, pp_SecureHash: provider.sign(waiting) }).status).toBe('pending');
  });

  it('masks the wallet number for storage', () => {
    expect(provider.maskWallet('03001234567')).toBe('0300•••4567');
  });
});

describe('Paying for Pro with JazzCash', () => {
  it('a paid wallet charge makes the landowner Pro for 30 days, at the server’s price', async () => {
    const charge = provider.chargeWallet.mockResolvedValue(outcome('paid', { message: 'Thank you' }));
    const notify = jest.spyOn(notifications, 'notify');

    // amount from the app is ignored: the price is plans.js's.
    const res = await as(owner).post('/api/v1/billing/pay', { ...WALLET, amount: 1 });
    expect(res.status).toBe(200);
    expect(res.body.data.payment).toEqual(expect.objectContaining({ status: 'paid', amountPkr: 4500 }));
    expect(res.body.data.billing).toEqual(expect.objectContaining({
      plan: 'pro', source: 'jazzcash', wallet: '0300•••4567', pendingPayment: null,
    }));
    expect(daysFromNow(res.body.data.billing.paidUntil)).toBeCloseTo(30, 0);
    expect(charge).toHaveBeenCalledWith(expect.objectContaining({
      amountPkr: 4500, mobileNumber: '03001234567', cnicLast6: '345678',
    }));
    expect(charge.mock.calls[0][0].txnRefNo).toMatch(/^T\d{19}$/);
    expect(notify).toHaveBeenCalledWith(owner.id, 'billing_activated', expect.any(Object));

    // Neither the CNIC nor the full number is stored.
    const { rows } = await pool.query(
      'SELECT status, amount_pkr, wallet_label, response_code FROM payments WHERE user_id = $1', [owner.id],
    );
    expect(rows).toEqual([{ status: 'paid', amount_pkr: 4500, wallet_label: '0300•••4567', response_code: '000' }]);

    for (const i of [1, 2, 3]) expect((await addParcel(owner, i)).status).toBe(201);
  });

  it('pending until JazzCash says otherwise — the app’s word is never enough', async () => {
    provider.chargeWallet.mockResolvedValue(outcome('pending'));
    const res = await as(owner).post('/api/v1/billing/pay', WALLET);
    expect(res.body.data.payment.status).toBe('pending');
    expect(res.body.data.billing).toEqual(expect.objectContaining({ plan: 'free' }));
    expect(res.body.data.billing.pendingPayment).toEqual(expect.objectContaining({ amountPkr: 4500 }));

    provider.inquire.mockResolvedValue(outcome('pending'));
    expect((await as(owner).post('/api/v1/billing/refresh')).body.data.billing.plan).toBe('free');

    provider.inquire.mockResolvedValue(outcome('paid'));
    const paid = await as(owner).post('/api/v1/billing/refresh');
    expect(paid.body.data.payment.status).toBe('paid');
    expect(paid.body.data.billing).toEqual(expect.objectContaining({ plan: 'pro', source: 'jazzcash' }));

    // Nothing pending any more: refresh is just the plan.
    const again = await as(owner).post('/api/v1/billing/refresh');
    expect(again.body.data.payment).toBeNull();
    expect(provider.inquire).toHaveBeenCalledTimes(2);
  });

  it('a declined payment leaves the landowner on Free with JazzCash’s reason', async () => {
    provider.chargeWallet.mockResolvedValue(outcome('failed', { message: 'Insufficient balance' }));
    const res = await as(owner).post('/api/v1/billing/pay', WALLET);
    expect(res.status).toBe(200);
    expect(res.body.data.payment).toEqual(expect.objectContaining({ status: 'failed', message: 'Insufficient balance' }));
    expect(res.body.data.billing.plan).toBe('free');
    const { rows } = await pool.query('SELECT status FROM payments WHERE user_id = $1', [owner.id]);
    expect(rows).toEqual([{ status: 'failed' }]);
  });

  it('refuses a second payment while the first may still be approved', async () => {
    provider.chargeWallet.mockResolvedValue(outcome('pending'));
    provider.inquire.mockResolvedValue(outcome('pending'));
    await as(owner).post('/api/v1/billing/pay', WALLET);
    const again = await as(owner).post('/api/v1/billing/pay', WALLET);
    expect(again.status).toBe(409);
    expect(again.body.code).toBe('PAYMENT_PENDING');
    expect(provider.chargeWallet).toHaveBeenCalledTimes(1);
  });

  it('a payment settled twice moves Pro on once', async () => {
    await repo.createPayment({ userId: owner.id, txnRefNo: 'TBILLTEST000000001', amountPkr: 4500, walletLabel: null });
    expect(await repo.settlePayment('TBILLTEST000000001', outcome('paid'), 30)).toBeTruthy();
    expect(await repo.settlePayment('TBILLTEST000000001', outcome('paid'), 30)).toBeNull();
    const sub = await repo.find(owner.id);
    expect(daysFromNow(sub.paid_until)).toBeCloseTo(30, 0);
  });

  it('renewing while on Pro adds the month after the current end date — once', async () => {
    await pool.query(
      `INSERT INTO subscriptions (user_id, plan, paid_until) VALUES ($1, 'pro', NOW() + INTERVAL '2 days')`, [owner.id],
    );
    provider.chargeWallet.mockResolvedValue(outcome('paid'));
    const res = await as(owner).post('/api/v1/billing/pay', WALLET);
    expect(daysFromNow(res.body.data.billing.paidUntil)).toBeCloseTo(32, 0);
    expect(res.body.data.billing.canPay).toBe(false);

    // A whole month is already paid ahead: no quiet second month.
    const again = await as(owner).post('/api/v1/billing/pay', WALLET);
    expect(again.status).toBe(409);
    expect(provider.chargeWallet).toHaveBeenCalledTimes(1);
  });

  it('checks the wallet number and CNIC digits field by field', async () => {
    const bad = await as(owner).post('/api/v1/billing/pay', { mobileNumber: '12345', cnicLast6: 'abc' });
    expect(bad.status).toBe(422);
    expect(bad.body.errors.map((e) => e.field).sort()).toEqual(['cnicLast6', 'mobileNumber']);

    provider.chargeWallet.mockResolvedValue(outcome('failed'));
    const spaced = await as(owner).post('/api/v1/billing/pay', { mobileNumber: '+92 300 1234567', cnicLast6: '345678' });
    expect(spaced.status).toBe(200);
    expect(provider.chargeWallet.mock.calls[0][0].mobileNumber).toBe('03001234567');
  });

  it('says payments are not set up when the JazzCash credentials are missing', async () => {
    delete process.env.JAZZCASH_INTEGRITY_SALT;
    const res = await as(owner).post('/api/v1/billing/pay', WALLET);
    expect(res.status).toBe(503);
    expect(res.body.message).toMatch(/not set up/);
    const billing = (await as(owner).get('/api/v1/billing')).body.data;
    expect(billing).toEqual(expect.objectContaining({ paymentsEnabled: false, canPay: false }));
  });

  it('a lapsed plan blocks new parcels but deletes nothing', async () => {
    await pool.query(
      `INSERT INTO subscriptions (user_id, plan, paid_until) VALUES ($1, 'pro', NOW() + INTERVAL '5 days')`, [owner.id],
    );
    for (const i of [1, 2, 3]) expect((await addParcel(owner, i)).status).toBe(201);
    await pool.query("UPDATE subscriptions SET paid_until = NOW() - INTERVAL '1 hour' WHERE user_id = $1", [owner.id]);

    expect((await addParcel(owner, 4)).status).toBe(402);
    const parcels = await as(owner).get('/api/v1/parcels');
    expect(parcels.body.data.parcels).toHaveLength(3);
  });
});

describe('billing_renewals job', () => {
  it('settles a payment the app stopped waiting for', async () => {
    await pool.query(
      `INSERT INTO payments (user_id, txn_ref_no, amount_pkr, created_at)
       VALUES ($1, 'TBILLTEST000000002', 4500, NOW() - INTERVAL '5 minutes')`, [owner.id],
    );
    provider.inquire.mockResolvedValue(outcome('paid'));
    const out = await runBillingRenewals({ userIds: [owner.id] });
    expect(out.payments).toEqual({ checked: 1, paid: 1, failed: 0 });
    expect((await as(owner).get('/api/v1/billing')).body.data.plan).toBe('pro');
  });

  it('tells the landowner when a payment it settled later failed', async () => {
    await pool.query(
      `INSERT INTO payments (user_id, txn_ref_no, amount_pkr, created_at)
       VALUES ($1, 'TBILLTEST000000003', 4500, NOW() - INTERVAL '5 minutes')`, [owner.id],
    );
    provider.inquire.mockResolvedValue(outcome('failed', { message: 'Rejected by customer' }));
    const notify = jest.spyOn(notifications, 'notify');
    await runBillingRenewals({ userIds: [owner.id] });
    expect(notify).toHaveBeenCalledWith(owner.id, 'billing_payment_failed', expect.any(Object));
  });

  it('reminds before Pro ends and says when it has ended — once each', async () => {
    const notify = jest.spyOn(notifications, 'notify');
    await pool.query(
      `INSERT INTO subscriptions (user_id, plan, paid_until) VALUES ($1, 'pro', NOW() + INTERVAL '2 days')`, [owner.id],
    );
    expect((await runBillingRenewals({ userIds: [owner.id] })).reminded).toBe(1);
    expect((await runBillingRenewals({ userIds: [owner.id] })).reminded).toBe(0);

    await pool.query("UPDATE subscriptions SET paid_until = NOW() - INTERVAL '1 hour' WHERE user_id = $1", [owner.id]);
    expect((await runBillingRenewals({ userIds: [owner.id] })).ended).toBe(1);
    expect((await runBillingRenewals({ userIds: [owner.id] })).ended).toBe(0);

    const types = notify.mock.calls.map((c) => c[1]);
    expect(types.filter((t) => t === 'billing_expiring')).toHaveLength(1);
    expect(types.filter((t) => t === 'billing_expired')).toHaveLength(1);
  });
});

describe('who has a plan', () => {
  it('managers and workers have no billing', async () => {
    expect((await as(mgrRole).get('/api/v1/billing')).status).toBe(403);
    expect((await as(worker).post('/api/v1/billing/pay', WALLET)).status).toBe(403);
  });

  it('an admin can grant Pro without payment, and take it back', async () => {
    const admin = await makeUser('admin');
    const on = await as(admin).put(`/api/v1/admin/users/${owner.id}/plan`, { pro: true });
    expect(on.status).toBe(200);
    expect(on.body.data.billing).toEqual(expect.objectContaining({ plan: 'pro', source: 'admin', canPay: false }));
    for (const i of [1, 2, 3]) expect((await addParcel(owner, i)).status).toBe(201);
    expect((await as(owner).post('/api/v1/billing/pay', WALLET)).status).toBe(409);

    const list = await as(admin).get(`/api/v1/admin/users?search=${encodeURIComponent(owner.email)}`);
    expect(list.body.data.users[0]).toEqual(expect.objectContaining({ plan: 'pro', pro_granted: true }));

    await as(admin).put(`/api/v1/admin/users/${owner.id}/plan`, { pro: false });
    expect((await as(owner).get('/api/v1/billing')).body.data.plan).toBe('free');
    expect((await as(admin).put(`/api/v1/admin/users/${worker.id}/plan`, { pro: true })).status).toBe(422);
  });
});
