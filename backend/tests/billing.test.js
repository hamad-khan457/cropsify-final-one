/**
 * Billing & plan: Free limits enforced by the server, Pro bought one prepaid
 * month at a time through Safepay's hosted checkout.
 *
 * Safepay is stood in for (no network, no keys): the session it opens and its
 * answer about a tracker. What is checked for real is everything the server
 * decides — the price, which payment a return or webhook belongs to, that only
 * Safepay's answer makes anyone Pro, and that a payment counts once.
 */
const crypto = require('crypto');
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const safepay = require('../src/modules/billing/safepay.provider');
const repo = require('../src/modules/billing/billing.repository');
const notifications = require('../src/modules/notifications/notification.service');
const mailer = require('../src/utils/email.utils');
const { runBillingRenewals } = require('../src/jobs/billing.jobs');

jest.spyOn(mailer, 'sendManagerInviteEmail').mockResolvedValue();

const WEBHOOK_SECRET = 'test_webhook_shared_secret';
const DAY = 24 * 60 * 60 * 1000;
const users = [];
let owner; let manager1; let manager2; let worker; let mgrRole;
let trackerSeq = 0;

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

/** What the provider hands back for Safepay's answer about a tracker. */
const outcome = (status, over = {}) => ({
  status, code: { paid: 'TRACKER_ENDED', pending: 'TRACKER_STARTED', failed: 'TRACKER_CANCELLED', unknown: null }[status],
  message: status === 'failed' ? 'The payment was cancelled' : null, ...over,
});

const daysFromNow = (iso) => (new Date(iso) - Date.now()) / DAY;

/** Safepay opening a session: a fresh tracker each time (the column is unique). */
function stubCheckout() {
  return safepay.createCheckout.mockImplementation(async ({ txnRefNo }) => {
    trackerSeq += 1;
    const tracker = `track_billtest_${Date.now()}_${trackerSeq}`;
    return { tracker, checkoutUrl: `https://sandbox.api.getsafepay.com/embedded/?tracker=${tracker}&order_id=${txnRefNo}` };
  });
}

async function startCheckout() {
  const res = await as(owner).post('/api/v1/billing/checkout');
  expect(res.status).toBe(201);
  const { rows } = await pool.query('SELECT provider_ref FROM payments WHERE txn_ref_no = $1', [res.body.data.txnRefNo]);
  return { ...res.body.data, tracker: rows[0].provider_ref };
}

function signedWebhook(event, secret = WEBHOOK_SECRET) {
  const payload = JSON.stringify(event);
  const sig = crypto.createHmac('sha512', secret).update(payload).digest('hex');
  return request(app).post('/api/v1/billing/safepay/webhook')
    .set('Content-Type', 'application/json').set('X-SFPY-SIGNATURE', sig).send(payload);
}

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

let savedDefault; let savedPublicUrl;
beforeEach(async () => {
  savedDefault = process.env.BILLING_DEFAULT_PLAN;
  savedPublicUrl = process.env.PUBLIC_URL;
  delete process.env.BILLING_DEFAULT_PLAN; // the real default: Free
  process.env.SAFEPAY_API_KEY = 'sec_test_key';
  process.env.SAFEPAY_SECRET_KEY = 'test_secret';
  process.env.SAFEPAY_WEBHOOK_SECRET = WEBHOOK_SECRET;
  process.env.PUBLIC_URL = 'http://192.168.1.20:5000';
  jest.restoreAllMocks();
  jest.spyOn(mailer, 'sendManagerInviteEmail').mockResolvedValue();
  // Nothing in here may reach the real Safepay.
  jest.spyOn(safepay, 'createCheckout').mockRejectedValue(new Error('createCheckout not stubbed'));
  jest.spyOn(safepay, 'inquire').mockRejectedValue(new Error('inquire not stubbed'));
  await pool.query('DELETE FROM payments WHERE user_id = $1', [owner.id]);
  await pool.query('DELETE FROM subscriptions WHERE user_id = $1', [owner.id]);
  await pool.query('DELETE FROM manager_invitations WHERE landowner_id = $1', [owner.id]);
  await pool.query('DELETE FROM parcels WHERE owner_id = $1', [owner.id]);
});

afterEach(() => {
  if (savedDefault === undefined) delete process.env.BILLING_DEFAULT_PLAN;
  else process.env.BILLING_DEFAULT_PLAN = savedDefault;
  delete process.env.SAFEPAY_API_KEY;
  delete process.env.SAFEPAY_SECRET_KEY;
  delete process.env.SAFEPAY_WEBHOOK_SECRET;
  if (savedPublicUrl === undefined) delete process.env.PUBLIC_URL;
  else process.env.PUBLIC_URL = savedPublicUrl;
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
      plan: 'free', planName: 'Cropsify Free', source: null, paidUntil: null,
      pendingPayment: null, usage: { parcels: 1, managers: 0 }, paymentsEnabled: true, canPay: true,
    }));
    expect(res.body.data.limits).toEqual({ parcels: 2, managers: null, satellite: true });
    expect(res.body.data.pro).toEqual(expect.objectContaining({ pricePkr: 4500, interval: 'month', periodDays: 30 }));
  });
});

describe('Reading Safepay’s answers', () => {
  it('only an ended tracker for the right amount is paid', () => {
    const ended = { data: { tracker: { token: 'track_x', state: 'TRACKER_ENDED', purchase_totals: { quote_amount: 450000 } } } };
    expect(safepay.reportOutcome(ended, 450000).status).toBe('paid');
    // The reporter's other shape: the tracker straight under data.
    expect(safepay.reportOutcome({ data: { state: 'TRACKER_ENDED', purchase_totals: { quote_amount: 450000 } } }, 450000).status)
      .toBe('paid');
    // Paid, but not what we asked for: never Pro, left for someone to look at.
    expect(safepay.reportOutcome(ended, 100).status).toBe('pending');
  });

  it('reads the amount as the sandbox reporter really sends it: { currency, amount } in paisa', () => {
    const report = (quote) => ({ data: { tracker: { token: 'track_x', state: 'TRACKER_ENDED',
      purchase_totals: { quote_amount: quote } } } });
    expect(safepay.reportOutcome(report({ currency: 'PKR', amount: 450000 }), 450000).status).toBe('paid');
    expect(safepay.reportOutcome(report({ currency: 'PKR', amount: 4500 }), 450000))
      .toEqual(expect.objectContaining({ status: 'pending', code: 'AMOUNT_MISMATCH' }));
    expect(safepay.reportOutcome(report({ currency: 'USD', amount: 450000 }), 450000).code).toBe('AMOUNT_MISMATCH');
  });

  it('cancelled or expired is failed; started is pending', () => {
    const at = (state) => safepay.reportOutcome({ data: { tracker: { state } } }, 450000);
    expect(at('TRACKER_CANCELLED')).toEqual(expect.objectContaining({ status: 'failed' }));
    expect(at('TRACKER_EXPIRED').status).toBe('failed');
    expect(at('TRACKER_STARTED').status).toBe('pending');
    expect(at('TRACKER_ENROLLED').status).toBe('pending');
  });

  it('a webhook is Safepay’s only with the shared secret’s HMAC-SHA512', () => {
    const body = { type: 'payment.succeeded', data: { tracker: { token: 'track_x' } } };
    const raw = Buffer.from(JSON.stringify(body));
    const overRaw = crypto.createHmac('sha512', WEBHOOK_SECRET).update(raw).digest('hex');
    const overData = crypto.createHmac('sha512', WEBHOOK_SECRET).update(JSON.stringify(body.data)).digest('hex');
    expect(safepay.verifyWebhook(raw, body, overRaw)).toBe(true);
    expect(safepay.verifyWebhook(raw, body, overData)).toBe(true);
    expect(safepay.verifyWebhook(raw, body, overRaw.replace(/^./, (c) => (c === 'a' ? 'b' : 'a')))).toBe(false);
    expect(safepay.verifyWebhook(raw, body, overRaw, '')).toBe(false); // no secret configured
  });
});

describe('Paying for Pro through Safepay', () => {
  it('opens a checkout at the server’s price and remembers Safepay’s tracker', async () => {
    const create = stubCheckout();
    const res = await as(owner).post('/api/v1/billing/checkout', { amount: 1 }); // ignored
    expect(res.status).toBe(201);
    expect(res.body.data.checkoutUrl).toMatch(/^https:\/\/sandbox\.api\.getsafepay\.com\/embedded\//);
    expect(res.body.data.amountPkr).toBe(4500);
    expect(res.body.data.billing).toEqual(expect.objectContaining({ plan: 'free' }));
    expect(res.body.data.billing.pendingPayment).toEqual(expect.objectContaining({ amountPkr: 4500 }));

    const args = create.mock.calls[0][0];
    expect(args.amountPkr).toBe(4500);
    expect(args.txnRefNo).toMatch(/^T\d{19}$/);
    expect(args.redirectUrl).toBe(`http://192.168.1.20:5000/api/v1/billing/safepay/return/${args.txnRefNo}`);
    expect(args.cancelUrl).toBe(`http://192.168.1.20:5000/api/v1/billing/safepay/cancel/${args.txnRefNo}`);
    const { rows } = await pool.query('SELECT status, provider_ref FROM payments WHERE txn_ref_no = $1', [args.txnRefNo]);
    expect(rows[0]).toEqual({ status: 'pending', provider_ref: expect.stringMatching(/^track_billtest_/) });
  });

  it('pending until Safepay says paid — the app’s word is never enough', async () => {
    stubCheckout();
    const notify = jest.spyOn(notifications, 'notify');
    const { tracker } = await startCheckout();

    safepay.inquire.mockResolvedValue(outcome('pending'));
    expect((await as(owner).post('/api/v1/billing/refresh')).body.data.billing.plan).toBe('free');

    safepay.inquire.mockResolvedValue(outcome('paid'));
    const paid = await as(owner).post('/api/v1/billing/refresh');
    expect(paid.body.data.payment.status).toBe('paid');
    expect(paid.body.data.billing).toEqual(expect.objectContaining({ plan: 'pro', source: 'paid', pendingPayment: null }));
    expect(daysFromNow(paid.body.data.billing.paidUntil)).toBeCloseTo(30, 0);
    expect(safepay.inquire).toHaveBeenLastCalledWith(tracker, 450000);
    expect(notify).toHaveBeenCalledWith(owner.id, 'billing_activated', expect.any(Object));

    const again = await as(owner).post('/api/v1/billing/refresh');
    expect(again.body.data.payment).toBeNull();
    for (const i of [1, 2, 3]) expect((await addParcel(owner, i)).status).toBe(201);
  });

  it('the return page asks Safepay, and ignores a tracker that is not this payment’s', async () => {
    stubCheckout();
    const { txnRefNo, tracker } = await startCheckout();

    const foreign = await request(app).get(`/api/v1/billing/safepay/return/${txnRefNo}?tracker=track_someone_else`);
    expect(foreign.status).toBe(200);
    expect(foreign.text).toMatch(/Payment not found/);
    expect(safepay.inquire).not.toHaveBeenCalled();

    safepay.inquire.mockResolvedValue(outcome('paid'));
    const back = await request(app).get(`/api/v1/billing/safepay/return/${txnRefNo}?tracker=${tracker}`);
    expect(back.status).toBe(200);
    expect(back.headers['content-type']).toMatch(/html/);
    expect(back.text).toMatch(/You’re on Cropsify Pro/);
    expect((await as(owner).get('/api/v1/billing')).body.data.plan).toBe('pro');

    expect((await request(app).get('/api/v1/billing/safepay/return/TNOSUCHPAYMENT')).text).toMatch(/Payment not found/);
  });

  it('cancelling closes the payment — unless Safepay says it was paid after all', async () => {
    stubCheckout();
    const first = await startCheckout();
    safepay.inquire.mockResolvedValue(outcome('pending'));
    const cancel = await request(app).get(`/api/v1/billing/safepay/cancel/${first.txnRefNo}`);
    expect(cancel.text).toMatch(/did not go through/);
    const { rows } = await pool.query('SELECT status FROM payments WHERE txn_ref_no = $1', [first.txnRefNo]);
    expect(rows[0].status).toBe('failed');

    const second = await startCheckout();
    safepay.inquire.mockResolvedValue(outcome('paid'));
    const late = await request(app).get(`/api/v1/billing/safepay/cancel/${second.txnRefNo}`);
    expect(late.text).toMatch(/You’re on Cropsify Pro/);
  });

  it('a webhook needs Safepay’s signature, and even then Safepay is asked', async () => {
    stubCheckout();
    const { tracker } = await startCheckout();
    const event = { type: 'payment.succeeded', data: { tracker: { token: tracker } } };

    expect((await signedWebhook(event, 'not_the_secret')).status).toBe(400);
    expect(safepay.inquire).not.toHaveBeenCalled();

    // Signed, but Safepay says not yet: nothing changes.
    safepay.inquire.mockResolvedValue(outcome('pending'));
    expect((await signedWebhook(event)).status).toBe(200);
    expect((await as(owner).get('/api/v1/billing')).body.data.plan).toBe('free');

    safepay.inquire.mockResolvedValue(outcome('paid'));
    const res = await signedWebhook(event);
    expect(res.body.data).toEqual(expect.objectContaining({ status: 'paid' }));
    expect((await as(owner).get('/api/v1/billing')).body.data.plan).toBe('pro');
    expect((await signedWebhook(event)).body.data).toEqual({ already: 'paid' });
  });

  it('a payment settled twice moves Pro on once', async () => {
    await repo.createPayment({ userId: owner.id, txnRefNo: 'TBILLTEST000000001', amountPkr: 4500 });
    expect(await repo.settlePayment('TBILLTEST000000001', outcome('paid'), 30)).toBeTruthy();
    expect(await repo.settlePayment('TBILLTEST000000001', outcome('paid'), 30)).toBeNull();
    expect(daysFromNow((await repo.find(owner.id)).paid_until)).toBeCloseTo(30, 0);
  });

  it('no payment while a paid month is running — not even with a day left', async () => {
    await pool.query(
      `INSERT INTO subscriptions (user_id, plan, paid_until) VALUES ($1, 'pro', NOW() + INTERVAL '1 day')`, [owner.id],
    );
    stubCheckout();
    expect((await as(owner).get('/api/v1/billing')).body.data.canPay).toBe(false);
    const res = await as(owner).post('/api/v1/billing/checkout');
    expect(res.status).toBe(409);
    expect(res.body.message).toMatch(/already active until .* once it ends/);
    expect(safepay.createCheckout).not.toHaveBeenCalled();

    // Once it has ended, paying is open again.
    await pool.query("UPDATE subscriptions SET paid_until = NOW() - INTERVAL '1 minute' WHERE user_id = $1", [owner.id]);
    expect((await as(owner).get('/api/v1/billing')).body.data.canPay).toBe(true);
    await startCheckout();
  });

  it('a checkout paid but not yet confirmed is asked about before another one opens', async () => {
    stubCheckout();
    await startCheckout();
    // The app still shows Free and Upgrade; Safepay says the first one went through.
    safepay.inquire.mockResolvedValue(outcome('paid'));
    const second = await as(owner).post('/api/v1/billing/checkout');
    expect(second.status).toBe(409);
    expect(safepay.createCheckout).toHaveBeenCalledTimes(1);
    const billing = (await as(owner).get('/api/v1/billing')).body.data;
    expect(billing).toEqual(expect.objectContaining({ plan: 'pro', source: 'paid', canPay: false }));
    expect(daysFromNow(billing.paidUntil)).toBeCloseTo(30, 0);
  });

  it('Check payment finds the paid checkout even when it is not the newest', async () => {
    stubCheckout();
    const older = await startCheckout();
    safepay.inquire.mockResolvedValue(outcome('pending'));
    const newer = await startCheckout();
    safepay.inquire.mockImplementation(async (tracker) => outcome(tracker === older.tracker ? 'paid' : 'pending'));

    const res = await as(owner).post('/api/v1/billing/refresh');
    expect(res.body.data.payment).toEqual(expect.objectContaining({ txnRefNo: older.txnRefNo, status: 'paid' }));
    expect(res.body.data.billing.plan).toBe('pro');
    expect(res.body.data.billing.pendingPayment).toEqual(expect.objectContaining({ txnRefNo: newer.txnRefNo }));
  });

  it('says payments are not set up without Safepay keys, and says so when Safepay is down', async () => {
    const down = await as(owner).post('/api/v1/billing/checkout');
    expect(down.status).toBe(502);
    expect(down.body.message).toMatch(/Safepay is not answering/);
    const { rows } = await pool.query('SELECT status FROM payments WHERE user_id = $1', [owner.id]);
    expect(rows).toEqual([{ status: 'failed' }]);

    delete process.env.SAFEPAY_SECRET_KEY;
    const res = await as(owner).post('/api/v1/billing/checkout');
    expect(res.status).toBe(503);
    expect(res.body.message).toMatch(/not set up/);
    expect((await as(owner).get('/api/v1/billing')).body.data)
      .toEqual(expect.objectContaining({ paymentsEnabled: false, canPay: false }));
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
  const stalePayment = (ref) => pool.query(
    `INSERT INTO payments (user_id, txn_ref_no, provider_ref, amount_pkr, created_at)
     VALUES ($1, $2, $3, 4500, NOW() - INTERVAL '5 minutes')`, [owner.id, ref, `track_${ref}`],
  );

  it('settles a checkout the landowner never came back from', async () => {
    await stalePayment('TBILLTEST000000002');
    safepay.inquire.mockResolvedValue(outcome('paid'));
    const out = await runBillingRenewals({ userIds: [owner.id] });
    expect(out.payments).toEqual({ checked: 1, paid: 1, failed: 0 });
    expect((await as(owner).get('/api/v1/billing')).body.data.plan).toBe('pro');
  });

  it('tells the landowner when a payment it settled later failed', async () => {
    await stalePayment('TBILLTEST000000003');
    safepay.inquire.mockResolvedValue(outcome('failed'));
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
    expect((await as(worker).post('/api/v1/billing/checkout')).status).toBe(403);
  });

  it('an admin can grant Pro without payment, and take it back', async () => {
    const admin = await makeUser('admin');
    const on = await as(admin).put(`/api/v1/admin/users/${owner.id}/plan`, { pro: true });
    expect(on.status).toBe(200);
    expect(on.body.data.billing).toEqual(expect.objectContaining({ plan: 'pro', source: 'admin', canPay: false }));
    for (const i of [1, 2, 3]) expect((await addParcel(owner, i)).status).toBe(201);
    expect((await as(owner).post('/api/v1/billing/checkout')).status).toBe(409);

    const list = await as(admin).get(`/api/v1/admin/users?search=${encodeURIComponent(owner.email)}`);
    expect(list.body.data.users[0]).toEqual(expect.objectContaining({ plan: 'pro', pro_granted: true }));

    await as(admin).put(`/api/v1/admin/users/${owner.id}/plan`, { pro: false });
    expect((await as(owner).get('/api/v1/billing')).body.data.plan).toBe('free');
    expect((await as(admin).put(`/api/v1/admin/users/${worker.id}/plan`, { pro: true })).status).toBe(422);
  });
});
