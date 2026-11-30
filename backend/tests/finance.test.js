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
const { pdfText } = require('./helpers/pdf-text');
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

  it('ends the CSV with a summary per parcel and category that adds up to the log (M7 FE-6)', async () => {
    const a = await submit({ amountPkr: 1000 });
    await as(owner).post(`/api/v1/finance/expenses/${a.body.data.expense.id}/approve`, { confirm: true });
    await submit({ amountPkr: 250.5 });
    await submit({ category: 'seed', amountPkr: 400 });

    const res = await as(owner).get(`/api/v1/finance/export?parcelId=${parcelId}`);
    const [log, summary] = res.text.split('\n\n');
    expect(log.split('\n').length).toBe(4);              // header + three expenses
    const lines = summary.split('\n');
    expect(lines[0]).toBe('Summary by parcel and category');
    expect(lines[1]).toBe('Parcel,Category,Expenses,Approved (PKR),Pending (PKR),Rejected (PKR)');
    const rows = lines.slice(2).map((l) => l.split(','));
    const byCategory = Object.fromEntries(rows.map((r) => [r[1], r]));
    const category = a.body.data.expense.category;
    expect(byCategory[category].slice(2)).toEqual(['2', '1000', '250.5', '0']);
    expect(byCategory.seed.slice(2)).toEqual(['1', '0', '400', '0']);
    expect(byCategory['All categories'].slice(2)).toEqual(['3', '1000', '650.5', '0']);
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

describe('vendor pricing history (FR7.5)', () => {
  it('lists approved purchases from one vendor, grouped by category', async () => {
    const v = await as(owner).post('/api/v1/finance/vendors', { name: 'Chaudhry Seeds' });
    const vendorId = v.body.data.vendor.id;

    for (const amountPkr of [12000, 15000]) {
      const e = await submit({ vendorId, amountPkr, description: `${DESCRIPTION} ${amountPkr}` });
      await as(owner).post(`/api/v1/finance/expenses/${e.body.data.expense.id}/approve`, {});
    }
    // Pending is not a purchase.
    await submit({ vendorId, amountPkr: 99000, description: `${DESCRIPTION} pending` });

    const res = await as(owner).get(`/api/v1/finance/vendors/${vendorId}/expenses`);
    expect(res.status).toBe(200);
    expect(res.body.data.vendor.name).toBe('Chaudhry Seeds');
    expect(res.body.data.purchases.map((p) => p.amount_pkr).sort()).toEqual([12000, 15000]);

    const fert = res.body.data.byCategory.find((c) => c.category === 'fertiliser');
    expect(fert).toMatchObject({ count: 2, totalPkr: 27000, avgPkr: 13500, minPkr: 12000, maxPkr: 15000 });

    // The manager picks from this list, so they may see what it cost on their parcel.
    expect((await as(manager).get(`/api/v1/finance/vendors/${vendorId}/expenses`)).status).toBe(200);
  });

  it('hides another landowner’s vendor', async () => {
    const v = await as(owner).post('/api/v1/finance/vendors', { name: 'Private supplier' });
    const res = await as(stranger).get(`/api/v1/finance/vendors/${v.body.data.vendor.id}/expenses`);
    expect(res.status).toBe(404);
  });
});

describe('emailed export (FR7.5)', () => {
  const mailer = require('../src/utils/email.utils');
  let sent;
  beforeEach(() => { sent = jest.spyOn(mailer, 'sendFinanceReportEmail').mockResolvedValue(); });
  afterEach(() => sent.mockRestore());

  const emailExport = (user, qs) => as(user).post(`/api/v1/finance/export/email?${qs}`, {});

  /** Sum the CSV's Amount column per Status. Descriptions here contain no commas. */
  function csvTotals(csv) {
    const totals = { approved: 0, pending: 0, rejected: 0 };
    // The transaction log only: the categorised summary follows a blank line.
    const log = csv.split('\n\n')[0];
    const lines = log.split('\n').slice(1).filter(Boolean);
    for (const line of lines) {
      const cells = line.split(',');
      totals[cells[5]] += Number(cells[3]);
    }
    return { ...totals, rows: lines.length };
  }

  it('refuses a manager on the parcel, and sends nothing', async () => {
    await submit();
    expect((await emailExport(manager, `parcelId=${parcelId}`)).status).toBe(403);
    // Without a parcel it covers the caller's own parcels, and a manager owns none.
    expect((await emailExport(manager, '')).status).toBe(403);
    expect(sent).not.toHaveBeenCalled();
  });

  it('hides the parcel from a stranger', async () => {
    expect((await emailExport(stranger, `parcelId=${parcelId}`)).status).toBe(404);
  });

  it('mails the CSV to the landowner’s verified address', async () => {
    await submit();
    const res = await emailExport(owner, `parcelId=${parcelId}`);
    expect(res.status).toBe(200);
    expect(res.body.data.count).toBe(1);

    expect(sent).toHaveBeenCalledTimes(1);
    const [to, details] = sent.mock.calls[0];
    const { rows } = await pool.query('SELECT email FROM users WHERE id = $1', [owner.id]);
    expect(to).toBe(rows[0].email);
    expect(details.scope).toBe('Finance plot');
    expect(details.attachment.content.split('\n')[0]).toMatch(/^Submitted,Parcel,Category/);
    expect(details.receipts).toHaveLength(1);
  });

  it('refuses an address that was never verified', async () => {
    await pool.query('UPDATE users SET is_verified = FALSE WHERE id = $1', [owner.id]);
    try {
      expect((await emailExport(owner, `parcelId=${parcelId}`)).status).toBe(422);
      expect(sent).not.toHaveBeenCalled();
    } finally {
      await pool.query('UPDATE users SET is_verified = TRUE WHERE id = $1', [owner.id]);
    }
  });

  it('leaves out rows outside the date range', async () => {
    const old = await submit({ amountPkr: 1111, description: `${DESCRIPTION} last year` });
    await pool.query("UPDATE expenses SET submitted_at = '2025-01-15T08:00:00Z' WHERE id = $1",
                     [old.body.data.expense.id]);
    await submit({ amountPkr: 2222, description: `${DESCRIPTION} this week` });

    const from = new Date(Date.now() - 86400000).toISOString();
    const res = await emailExport(owner, `parcelId=${parcelId}&from=${encodeURIComponent(from)}`);
    expect(res.body.data.count).toBe(1);

    const csv = sent.mock.calls[0][1].attachment.content;
    expect(csv).toContain('2222');
    expect(csv).not.toContain('1111');
  });

  it('totals exactly what GET /finance/summary shows for the same filters', async () => {
    const season = 'Rabi 2026-27';
    await as(owner).post('/api/v1/finance/budgets', { parcelId, season, amountPkr: 500000 });
    await as(owner).post('/api/v1/finance/budgets', { parcelId, season: 'Kharif 2026', amountPkr: 500000 });

    const approve = (e) => as(owner).post(
      `/api/v1/finance/expenses/${e.body.data.expense.id}/approve`, { confirm: true });
    await approve(await submit({ season, amountPkr: 30000.5, description: `${DESCRIPTION} one` }));
    await approve(await submit({ season, category: 'labour', amountPkr: 12000, description: `${DESCRIPTION} two` }));
    await submit({ season, category: 'seed', amountPkr: 4500, description: `${DESCRIPTION} three` });
    const rejected = await submit({ season, category: 'transport', amountPkr: 800, description: `${DESCRIPTION} four` });
    await as(owner).post(`/api/v1/finance/expenses/${rejected.body.data.expense.id}/reject`,
      { reason: 'Not our truck' });
    // Another season: in neither the summary nor the report.
    await approve(await submit({ season: 'Kharif 2026', amountPkr: 70000, description: `${DESCRIPTION} five` }));

    const qs = `parcelId=${parcelId}&season=${encodeURIComponent(season)}`;
    const summary = (await as(owner).get(`/api/v1/finance/summary?${qs}`)).body.data;
    const res = await emailExport(owner, qs);
    expect(res.status).toBe(200);

    const totals = csvTotals(sent.mock.calls[0][1].attachment.content);
    expect(totals.rows).toBe(4);
    expect(totals.approved).toBeCloseTo(summary.approvedPkr, 2);
    expect(totals.pending).toBeCloseTo(summary.pendingPkr, 2);
    expect(totals.rejected).toBeCloseTo(summary.rejectedPkr, 2);
    expect(res.body.data.approvedPkr).toBe(summary.approvedPkr);

    // The download and the email are the same rows.
    const download = await as(owner).get(`/api/v1/finance/export?${qs}`);
    expect(csvTotals(download.text)).toEqual(totals);
  });

  it('mails receipt links that open without a token, and nothing else', async () => {
    await submit();
    await emailExport(owner, `parcelId=${parcelId}`);
    const { url } = sent.mock.calls[0][1].receipts[0];
    const path = url.slice(url.indexOf('/api/v1/'));

    const file = await request(app).get(path);
    expect(file.status).toBe(200);
    expect(file.headers['content-type']).toMatch(/image\/jpeg/);

    const token = path.split('/').pop();
    expect((await request(app).get(`${path}x`)).status).toBe(404);
    // A mailed link is not a session.
    expect((await request(app).get('/api/v1/finance/summary')
      .set('Authorization', `Bearer ${token}`)).status).toBe(401);
    // Nor is a session a mailed link.
    expect((await request(app).get(`/api/v1/finance/receipts/${owner.token}`)).status).toBe(404);
  });

  it('downloads the same rows as a PDF, with the summary’s totals', async () => {
    const season = 'Rabi 2026-27';
    await as(owner).post('/api/v1/finance/budgets', { parcelId, season, amountPkr: 500000 });
    const e = await submit({ season, amountPkr: 30000.5, description: `${DESCRIPTION} one` });
    await as(owner).post(`/api/v1/finance/expenses/${e.body.data.expense.id}/approve`, { confirm: true });
    await submit({ season, category: 'seed', amountPkr: 4500, description: `${DESCRIPTION} two` });

    const qs = `parcelId=${parcelId}&season=${encodeURIComponent(season)}`;
    const res = await as(owner).get(`/api/v1/finance/export?${qs}&format=pdf`).responseType('blob');
    expect(res.status).toBe(200);
    expect(res.headers['content-type']).toMatch(/application\/pdf/);
    expect(res.headers['content-disposition']).toMatch(/\.pdf"/);

    // pdfkit compresses the pages, so the text is read back rather than searched for in the bytes.
    expect(Buffer.from(res.body).toString('latin1').startsWith('%PDF-')).toBe(true);
    const pdf = pdfText(Buffer.from(res.body));
    expect(pdf).toContain('expense report: Finance plot');
    expect(pdf).toContain('30000.50');
    expect(pdf).toContain('4500.00');
    expect(pdf).toContain('Summary by parcel and category');
    expect(pdf).toContain('All categories');
    // The header totals are the summary's figures for the same filters.
    const summary = (await as(owner).get(`/api/v1/finance/summary?${qs}`)).body.data;
    expect(pdf).toContain(`Approved PKR ${summary.approvedPkr.toLocaleString('en-PK', { maximumFractionDigits: 2 })}`);
  });

  it('mails a PDF when asked, and refuses a format it cannot make', async () => {
    await submit();
    const res = await emailExport(owner, `parcelId=${parcelId}&format=pdf`);
    expect(res.status).toBe(200);
    expect(res.body.data.format).toBe('pdf');

    const { attachment } = sent.mock.calls[0][1];
    expect(attachment.contentType).toBe('application/pdf');
    expect(attachment.filename).toMatch(/\.pdf$/);
    expect(attachment.content.toString('latin1').startsWith('%PDF-')).toBe(true);

    expect((await emailExport(owner, `parcelId=${parcelId}&format=docx`)).status).toBe(422);
    expect((await as(owner).get(`/api/v1/finance/export?format=docx`)).status).toBe(422);
  });

  it('builds a report email that escapes what users typed', () => {
    const { html, text } = mailer.buildFinanceReportEmail({
      name: 'Ali <b>Khan</b>', scope: 'Plot <script>', season: 'Rabi 2026-27', count: 2,
      approvedPkr: 30000, pendingPkr: 4500, rejectedPkr: 0, receipts: [],
    });
    expect(html).not.toContain('<script>');
    expect(html).toContain('PKR 30,000');
    expect(text).toContain('Season Rabi 2026-27');
  });
});

describe('profit and loss per crop cycle (M7 FE-4)', () => {
  let planId; let recId;
  const day = (offset) => { const d = new Date(); d.setUTCDate(d.getUTCDate() + offset); return d.toISOString().slice(0, 10); };

  beforeAll(async () => {
    const rec = await pool.query(
      `INSERT INTO crop_recommendations (user_id, parcel_id, request, result)
       VALUES ($1, $2, '{}'::jsonb, $3::jsonb) RETURNING id`,
      [owner.id, parcelId, JSON.stringify({ recommendations: [{ crop_id: 'wheat',
        economics: { parcel: { area_acres: 1.1, input_cost_pkr: 300000, gross_revenue_pkr: 526775, profit_pkr: 226775 } } }] })]);
    recId = rec.rows[0].id;
    const plan = await pool.query(
      `INSERT INTO seasonal_plans (parcel_id, recommendation_id, crop_id, crop_name, season, sowing_date,
                                   harvest_date, area_acres, status)
       VALUES ($1, $2, 'wheat', 'Wheat', 'rabi', $3, $4, 1.1, 'completed') RETURNING id`,
      [parcelId, recId, day(-60), day(-5)]);
    planId = plan.rows[0].id;
  });
  afterAll(async () => {
    await pool.query('DELETE FROM seasonal_plans WHERE id = $1', [planId]);
    await pool.query('DELETE FROM crop_recommendations WHERE id = $1', [recId]);
  });

  const cycle = async (u = owner) => {
    const res = await as(u).get(`/api/v1/finance/crop-cycles?parcelId=${parcelId}`);
    expect(res.status).toBe(200);
    return { body: res.body.data, c: res.body.data.cycles.find((x) => x.plan_id === planId) };
  };

  it('shows the projection until a sale is recorded, with costs from the cycle window', async () => {
    const e = await submit({ amountPkr: 1234, category: 'seed' });
    await as(owner).post(`/api/v1/finance/expenses/${e.body.data.expense.id}/approve`, { confirm: true });

    const { body, c } = await cycle();
    expect(c.revenue).toEqual({ basis: 'projected', amountPkr: 526775 });
    expect(c.cost_by_category).toEqual(expect.arrayContaining([expect.objectContaining({ category: 'seed' })]));
    expect(c.profit_pkr).toBe(526775 - c.cost_pkr);
    expect(c.cost_window).toEqual({ from: day(-90), to: day(10) });
    expect(body.comparison.find((p) => p.parcel_id === parcelId).cost_per_acre_pkr).not.toBeNull();
  });

  it('a recorded sale replaces the projection with what was actually earned', async () => {
    const sale = await as(manager).post(`/api/v1/finance/crop-cycles/${planId}/sales`,
      { quantity40kg: 100, pricePkrPer40kg: 4000, buyer: 'Okara mandi', soldOn: day(-1), amountPkr: 1 });
    expect(sale.status).toBe(201);
    expect(Number(sale.body.data.sale.amount_pkr)).toBe(400000);      // computed; the client's 1 ignored

    const { c } = await cycle();
    expect(c.revenue).toEqual({ basis: 'actual', amountPkr: 400000 });
    expect(c.sales).toHaveLength(1);
    expect(c.profit_per_acre_pkr).toBe(Math.round((400000 - c.cost_pkr) / 1.1));

    const del = (u) => request(app).delete(`/api/v1/finance/sales/${c.sales[0].id}`).set('Authorization', `Bearer ${u.token}`);
    expect((await del(stranger)).status).toBe(404);
    expect((await del(owner)).status).toBe(200);
    expect((await cycle()).c.revenue.basis).toBe('projected');
  });

  it('refuses a future sale, and a stranger cannot record or see one', async () => {
    const future = await as(owner).post(`/api/v1/finance/crop-cycles/${planId}/sales`,
      { quantity40kg: 1, pricePkrPer40kg: 1, soldOn: day(3) });
    expect(future.status).toBe(422);
    expect(future.body.errors[0].field).toBe('soldOn');
    expect((await as(stranger).post(`/api/v1/finance/crop-cycles/${planId}/sales`,
      { quantity40kg: 1, pricePkrPer40kg: 1, soldOn: day(-1) })).status).toBe(404);
    const theirs = await as(stranger).get('/api/v1/finance/crop-cycles');
    expect(theirs.body.data.cycles.some((x) => x.plan_id === planId)).toBe(false);
  });
});

describe('vendor performance (M7 FE-5)', () => {
  it('rates delivery from the managers\' answers and reports rejected bills', async () => {
    const v = await as(owner).post('/api/v1/finance/vendors', { name: `Perf vendor ${Date.now()}` });
    const vendorId = v.body.data.vendor.id;
    await submit({ vendorId, deliveredOnTime: true, amountPkr: 1001 });
    await submit({ vendorId, deliveredOnTime: false, amountPkr: 2002 });
    const third = await submit({ vendorId, amountPkr: 3003 });             // not answered
    await as(owner).post(`/api/v1/finance/expenses/${third.body.data.expense.id}/reject`,
      { reason: 'Wrong bill attached here' });
    // An answer without a vendor is not kept.
    const loose = await submit({ deliveredOnTime: true, amountPkr: 4004 });
    expect(loose.body.data.expense.delivered_on_time).toBeNull();

    const res = await as(owner).get(`/api/v1/finance/vendors/${vendorId}/expenses`);
    expect(res.body.data.performance).toMatchObject({
      expenses: 3, deliveryAnswered: 2, onTimePct: 50, rejectedPct: 33 });
  });
});
