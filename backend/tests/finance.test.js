/**
 * Expenses, budgets and vendors.
 *
 * This is real money, so the rules under test are the ones a client must not be
 * able to talk its way around: a receipt is mandatory, the submission time comes
 * from the server, a manager cannot exceed the ceiling their landowner set, and
 * a manager cannot approve their own claim.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

let owner; let manager; let stranger;
let parcelId; let assignmentId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(32, 1)]);
const DESCRIPTION = 'Two bags of DAP and three of urea for the Rabi sowing on the east block';

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1,$2,'x',$3,TRUE) RETURNING id, role, email`,
    [`${role} f`, `fin-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, role: u.role, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (u) => ({
  get:   (p) => request(app).get(p).set('Authorization', `Bearer ${u.token}`),
  post:  (p, b) => request(app).post(p).set('Authorization', `Bearer ${u.token}`).send(b),
  patch: (p, b) => request(app).patch(p).set('Authorization', `Bearer ${u.token}`).send(b),
  del:   (p) => request(app).delete(p).set('Authorization', `Bearer ${u.token}`),
});

async function uploadReceipt(user) {
  const res = await request(app).post('/api/v1/attachments')
    .set('Authorization', `Bearer ${user.token}`)
    .field('kind', 'expense_receipt')
    .attach('file', JPEG, { filename: 'receipt.jpg', contentType: 'image/jpeg' });
  return res.body.data.attachment.id;
}

async function submit(body = {}, user = manager) {
  const receiptAttachmentId = body.receiptAttachmentId !== undefined
    ? body.receiptAttachmentId
    : await uploadReceipt(user);
  return as(user).post('/api/v1/finance/expenses', {
    parcelId, category: 'fertiliser', amountPkr: 8400,
    description: DESCRIPTION, receiptAttachmentId, ...body,
  });
}

beforeAll(async () => {
  await pool.query('SELECT postgis_version()');
  owner = await makeUser('landowner');
  stranger = await makeUser('landowner');
  manager = await makeUser('manager');

  const p = await as(owner).post('/api/v1/parcels', { name: 'Finance plot', coordinates: SQUARE });
  parcelId = p.body.data.parcel.id;

  const a = await as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: manager.id });
  assignmentId = a.body.data.assignment.id;
});

afterAll(async () => {
  for (const u of [owner, stranger, manager]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  await pool.query('DELETE FROM expenses WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM budgets WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM vendors WHERE owner_id = $1', [owner.id]);
  await as(owner).patch(`/api/v1/managers/assignments/${assignmentId}`, { maxExpenseAmount: null });
});

describe('submitting an expense', () => {
  it('records the claim and tells the landowner', async () => {
    const res = await submit();
    expect(res.status).toBe(201);
    expect(res.body.data.expense.status).toBe('pending');
    expect(Number(res.body.data.expense.amount_pkr)).toBe(8400);

    const feed = await as(owner).get('/api/v1/notifications?unreadOnly=true');
    expect(feed.body.data.notifications.some((n) => n.type === 'expense_submitted')).toBe(true);
  });

  it('refuses a claim with no receipt', async () => {
    const res = await submit({ receiptAttachmentId: undefined });
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'receiptAttachmentId')).toBeDefined();

    const { rows } = await pool.query('SELECT COUNT(*)::int c FROM expenses WHERE parcel_id = $1',
                                      [parcelId]);
    expect(rows[0].c).toBe(0);
  });

  it('refuses a file that was not uploaded as a receipt', async () => {
    const proof = await request(app).post('/api/v1/attachments')
      .set('Authorization', `Bearer ${manager.token}`)
      .field('kind', 'task_proof')
      .attach('file', JPEG, { filename: 'p.jpg', contentType: 'image/jpeg' });

    const res = await submit({ receiptAttachmentId: proof.body.data.attachment.id });
    expect(res.status).toBe(422);
  });

  it('refuses a receipt somebody else uploaded', async () => {
    const res = await submit({ receiptAttachmentId: await uploadReceipt(owner) });
    expect(res.status).toBe(404);
  });

  it('stamps the submission time itself and ignores anything the client sends', async () => {
    const before = Date.now();
    const res = await submit({ submittedAt: '2020-01-01T00:00:00.000Z' });
    expect(res.status).toBe(201);

    // FR7.14 / ER22: a device clock is settable by hand, so it is never the record.
    const stamped = new Date(res.body.data.expense.submitted_at).getTime();
    expect(stamped).toBeGreaterThanOrEqual(before - 1000);
    expect(new Date(res.body.data.expense.submitted_at).getUTCFullYear()).toBeGreaterThan(2020);
  });

  it('requires a description long enough to match against a receipt', async () => {
    const res = await submit({ description: 'fertiliser' });
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'description')).toBeDefined();
  });

  it('enforces the ceiling the landowner set on that manager', async () => {
    await as(owner).patch(`/api/v1/managers/assignments/${assignmentId}`,
      { maxExpenseAmount: 5000 });

    const over = await submit({ amountPkr: 8400 });
    expect(over.status).toBe(422);
    expect(over.body.errors[0].field).toBe('amountPkr');
    expect(over.body.message).toMatch(/approval limit/i);

    const under = await submit({ amountPkr: 4000 });
    expect(under.status).toBe(201);
  });

  it('does not bind the landowner to a manager’s ceiling', async () => {
    await as(owner).patch(`/api/v1/managers/assignments/${assignmentId}`,
      { maxExpenseAmount: 1000 });
    const res = await submit({ amountPkr: 50000 }, owner);
    expect(res.status).toBe(201);
  });

  it('hides the parcel from a stranger', async () => {
    const res = await submit({}, stranger);
    expect(res.status).toBe(404);
  });
});

describe('duplicate detection', () => {
  it('flags a matching recent claim without blocking it', async () => {
    const first = await submit();
    const second = await submit();

    // ER23: a real second delivery is not fraud — flag it, let it through.
    expect(second.status).toBe(201);
    expect(second.body.data.expense.is_possible_duplicate).toBe(true);
    expect(second.body.data.expense.duplicate_of).toBe(first.body.data.expense.id);
    expect(second.body.data.possibleDuplicate).not.toBeNull();
  });

  it('does not flag a different amount or category', async () => {
    await submit({ amountPkr: 8400 });
    const other = await submit({ amountPkr: 8401 });
    expect(other.body.data.expense.is_possible_duplicate).toBe(false);

    const otherCategory = await submit({ amountPkr: 8400, category: 'labour' });
    expect(otherCategory.body.data.expense.is_possible_duplicate).toBe(false);
  });

  it('ignores a rejected claim when probing for duplicates', async () => {
    const first = await submit();
    await as(owner).post(`/api/v1/finance/expenses/${first.body.data.expense.id}/reject`,
      { reason: 'Wrong parcel' });

    const second = await submit();
    expect(second.body.data.expense.is_possible_duplicate).toBe(false);
  });
});

describe('review', () => {
  it('lets the landowner open the receipt they are judging, and nobody outside the parcel', async () => {
    const receipt = await uploadReceipt(manager);
    await submit({ receiptAttachmentId: receipt });

    const file = await as(owner).get(`/api/v1/attachments/${receipt}/file`);
    expect(file.status).toBe(200);
    expect(file.headers['content-type']).toMatch(/image\/jpeg/);
    expect((await as(stranger).get(`/api/v1/attachments/${receipt}/file`)).status).toBe(404);
  });

  it('approves and tells the manager', async () => {
    const e = await submit();
    const res = await as(owner).post(`/api/v1/finance/expenses/${e.body.data.expense.id}/approve`,
      { note: 'Receipt checks out' });

    expect(res.status).toBe(200);
    expect(res.body.data.expense.status).toBe('approved');
    expect(res.body.data.expense.reviewed_at).not.toBeNull();

    const feed = await as(manager).get('/api/v1/notifications?unreadOnly=true');
    expect(feed.body.data.notifications.some((n) => n.type === 'expense_approved')).toBe(true);
  });

  it('will not let a manager approve their own claim', async () => {
    const e = await submit();
    const res = await as(manager).post(`/api/v1/finance/expenses/${e.body.data.expense.id}/approve`, {});
    expect(res.status).toBe(403);
  });

  it('requires a reason to reject', async () => {
    const e = await submit();
    const id = e.body.data.expense.id;

    expect((await as(owner).post(`/api/v1/finance/expenses/${id}/reject`, {})).status).toBe(422);

    const rejected = await as(owner).post(`/api/v1/finance/expenses/${id}/reject`,
      { reason: 'No receipt for the second bag' });
    expect(rejected.status).toBe(200);
    expect(rejected.body.data.expense.review_note).toMatch(/second bag/);
  });

  it('refuses to review the same claim twice', async () => {
    const e = await submit();
    const id = e.body.data.expense.id;
    await as(owner).post(`/api/v1/finance/expenses/${id}/approve`, {});

    const again = await as(owner).post(`/api/v1/finance/expenses/${id}/reject`, { reason: 'changed my mind' });
    expect(again.status).toBe(422);
    expect(again.body.message).toMatch(/already been approved/i);
  });
});

describe('budgets', () => {
  const setBudget = (body = {}) =>
    as(owner).post('/api/v1/finance/budgets',
      { parcelId, season: 'Rabi 2026-27', amountPkr: 100000, ...body });

  it('allocates a budget and derives utilisation from approved expenses only', async () => {
    expect((await setBudget()).status).toBe(201);

    const e = await submit({ amountPkr: 30000 });
    let budgets = await as(owner).get(`/api/v1/finance/budgets?parcelId=${parcelId}`);
    // Pending money is projected, not spent.
    expect(budgets.body.data.budgets[0].spent_pkr).toBe(0);
    expect(budgets.body.data.budgets[0].pending_pkr).toBe(30000);
    expect(budgets.body.data.budgets[0].projected_pct).toBe(30);

    await as(owner).post(`/api/v1/finance/expenses/${e.body.data.expense.id}/approve`, {});

    budgets = await as(owner).get(`/api/v1/finance/budgets?parcelId=${parcelId}`);
    expect(budgets.body.data.budgets[0].spent_pkr).toBe(30000);
    expect(budgets.body.data.budgets[0].remaining_pkr).toBe(70000);
    expect(budgets.body.data.budgets[0].utilisation_pct).toBe(30);
  });

  it('will not let a manager allocate money', async () => {
    const res = await as(manager).post('/api/v1/finance/budgets',
      { parcelId, season: 'Rabi 2026-27', amountPkr: 100000 });
    expect(res.status).toBe(403);
  });

  it('refuses a second live budget for the same season', async () => {
    await setBudget();
    const again = await setBudget();
    expect(again.status).toBe(409);
  });

  it('demands confirmation on the approval that crosses the threshold', async () => {
    await setBudget({ amountPkr: 100000, alertThresholdPct: 80 });

    const small = await submit({ amountPkr: 50000 });
    const ok = await as(owner).post(
      `/api/v1/finance/expenses/${small.body.data.expense.id}/approve`, {});
    expect(ok.status).toBe(200);

    // 50k + 40k = 90% of the budget, past the 80% threshold.
    const big = await submit({ amountPkr: 40000, description: `${DESCRIPTION} second load` });
    const blocked = await as(owner).post(
      `/api/v1/finance/expenses/${big.body.data.expense.id}/approve`, {});

    expect(blocked.status).toBe(409);
    expect(blocked.body.code).toBe('BUDGET_THRESHOLD');
    expect(blocked.body.afterPct).toBe(90);

    // Unchanged until the landowner actually confirms.
    const stillPending = await as(owner).get(
      `/api/v1/finance/expenses/${big.body.data.expense.id}`);
    expect(stillPending.body.data.expense.status).toBe('pending');

    const confirmed = await as(owner).post(
      `/api/v1/finance/expenses/${big.body.data.expense.id}/approve`, { confirm: true });
    expect(confirmed.status).toBe(200);

    const feed = await as(owner).get('/api/v1/notifications?unreadOnly=true');
    expect(feed.body.data.notifications.some((n) => n.type === 'budget_threshold')).toBe(true);
  });

  it('does not re-warn once the budget is already over its threshold', async () => {
    await setBudget({ amountPkr: 100000, alertThresholdPct: 80 });
    const first = await submit({ amountPkr: 90000 });
    await as(owner).post(`/api/v1/finance/expenses/${first.body.data.expense.id}/approve`,
      { confirm: true });

    // Already past the line, so the next approval is not a crossing.
    const second = await submit({ amountPkr: 1000, description: `${DESCRIPTION} extra` });
    const res = await as(owner).post(
      `/api/v1/finance/expenses/${second.body.data.expense.id}/approve`, {});
    expect(res.status).toBe(200);
  });

  it('approves without fuss when no budget is set', async () => {
    const e = await submit({ amountPkr: 999999 });
    const res = await as(owner).post(
      `/api/v1/finance/expenses/${e.body.data.expense.id}/approve`, {});
    expect(res.status).toBe(200);
  });
});

describe('vendors', () => {
  it('records a vendor and its approved purchase history', async () => {
    const v = await as(owner).post('/api/v1/finance/vendors',
      { name: 'Khan Agri Store', phone: '03001234567', paymentTerms: '30 days' });
    expect(v.status).toBe(201);
    const vendorId = v.body.data.vendor.id;

    // A manager picks from the landowner's list rather than keeping their own.
    const managerView = await as(manager).get('/api/v1/finance/vendors');
    expect(managerView.body.data.vendors.map((x) => x.id)).toContain(vendorId);

    const e = await submit({ vendorId, amountPkr: 12000 });
    expect(e.status).toBe(201);

    let list = await as(owner).get('/api/v1/finance/vendors');
    // Pending is not a purchase.
    expect(Number(list.body.data.vendors[0].total_spent)).toBe(0);

    await as(owner).post(`/api/v1/finance/expenses/${e.body.data.expense.id}/approve`, {});
    list = await as(owner).get('/api/v1/finance/vendors');
    expect(Number(list.body.data.vendors[0].total_spent)).toBe(12000);
    expect(list.body.data.vendors[0].purchase_count).toBe(1);
  });

  it('refuses a vendor from someone else’s list', async () => {
    const theirs = await as(stranger).post('/api/v1/finance/vendors', { name: 'Not yours' });
    const res = await submit({ vendorId: theirs.body.data.vendor.id });
    expect(res.status).toBe(422);
  });
});

describe('summary and export', () => {
  it('breaks spend down by category with percentages that add up', async () => {
    await as(owner).post('/api/v1/finance/budgets',
      { parcelId, season: 'Rabi 2026-27', amountPkr: 100000 });

    for (const [category, amountPkr] of [['fertiliser', 30000], ['labour', 20000]]) {
      const e = await submit({ category, amountPkr, description: `${DESCRIPTION} ${category}` });
      await as(owner).post(`/api/v1/finance/expenses/${e.body.data.expense.id}/approve`,
        { confirm: true });
    }
    await submit({ category: 'seed', amountPkr: 5000, description: `${DESCRIPTION} seed` });

    const res = await as(owner).get(`/api/v1/finance/summary?parcelId=${parcelId}`);
    expect(res.status).toBe(200);
    expect(res.body.data.approvedPkr).toBe(50000);
    expect(res.body.data.pendingPkr).toBe(5000);
    expect(res.body.data.allocatedPkr).toBe(100000);
    expect(res.body.data.remainingPkr).toBe(50000);

    const byCategory = res.body.data.byCategory;
    expect(byCategory.find((c) => c.category === 'fertiliser').pct).toBe(60);
    expect(byCategory.find((c) => c.category === 'labour').pct).toBe(40);
    // Pending money is not in the breakdown of what was spent.
    expect(byCategory.find((c) => c.category === 'seed')).toBeUndefined();
  });

  it('exports CSV and quotes a description containing a comma', async () => {
    await submit({ description: 'Urea, DAP and potash for the east block, delivered Tuesday' });

    const res = await as(owner).get(`/api/v1/finance/export?parcelId=${parcelId}`);
    expect(res.status).toBe(200);
    expect(res.headers['content-type']).toMatch(/text\/csv/);
    expect(res.text.split('\n')[0]).toMatch(/^Submitted,Parcel,Category/);
    // A bare comma inside a field would shift every column after it.
    expect(res.text).toContain('"Urea, DAP and potash for the east block, delivered Tuesday"');
  });

  it('shows a stranger nothing rather than someone else’s money', async () => {
    await submit();
    const res = await as(stranger).get('/api/v1/finance/summary');
    expect(res.body.data.approvedPkr).toBe(0);
    expect(res.body.data.pendingPkr).toBe(0);

    expect((await as(stranger).get(`/api/v1/finance/summary?parcelId=${parcelId}`)).status).toBe(404);
  });

  it('requires a token', async () => {
    expect((await request(app).get('/api/v1/finance/summary')).status).toBe(401);
  });
});
