/**
 * Manager salary: the admin's area-band scale, the landowner's adjustments,
 * earned / paid / owed, payments, and "pay before you remove".
 *
 * Earned is computed from dates, so the tests backdate assignments in SQL rather
 * than wait. Scales published here are deleted afterwards — the test database is
 * the dev database, and a stray scale would set real managers' salaries.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const payRepo = require('../src/modules/managers/manager.pay.repository');
const pay = require('../src/modules/managers/manager.pay.service');
const mailer = require('../src/utils/email.utils');

// An invitation is only "sent" once the mail server takes it. Stood in for, as in
// managers.test.js: otherwise every run mails example.test through the real SMTP
// account in .env and waits on it, up to this test's own time limit.
const sendInvite = jest.spyOn(mailer, 'sendManagerInviteEmail').mockResolvedValue();

// ~10 acres near Islamabad.
const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];
const BANDS = [
  { min_acres: 0, max_acres: 5, monthly_salary_pkr: 20000 },
  { min_acres: 5, max_acres: 50, monthly_salary_pkr: 31000 },
  { min_acres: 50, max_acres: null, monthly_salary_pkr: 60000 },
];

let owner; let manager; let otherManager; let stranger; let admin;
let parcelId; let areaAcres;
const scaleIds = [];

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1, $2, 'x', $3, TRUE) RETURNING id, role, email, full_name`,
    [`${role} pay`, `pay-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { ...u, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (user) => ({
  get:  (p) => request(app).get(p).set('Authorization', `Bearer ${user.token}`),
  post: (p, b) => request(app).post(p).set('Authorization', `Bearer ${user.token}`).send(b),
  put:  (p, b) => request(app).put(p).set('Authorization', `Bearer ${user.token}`).send(b),
  del:  (p) => request(app).delete(p).set('Authorization', `Bearer ${user.token}`),
});

async function publish(bands = BANDS, note = 'pay test scale') {
  const res = await as(admin).post('/api/v1/admin/manager-salary-scale', { bands, note });
  if (res.body.data?.scale) scaleIds.push(res.body.data.scale.id);
  return res;
}

async function assign(body = {}, who = manager) {
  const res = await as(owner).post('/api/v1/managers/assignments',
    { parcelId, managerId: who.id, ...body });
  return res;
}

/** Move an assignment and its salary history `days` back, as if it began then. */
async function backdate(assignmentId, days) {
  await pool.query(
    `UPDATE parcel_managers SET assigned_at = assigned_at - make_interval(days => $2) WHERE id = $1`,
    [assignmentId, days]);
  await pool.query(
    `UPDATE manager_salary_rates SET effective_from = effective_from - $2::int WHERE assignment_id = $1`,
    [assignmentId, days]);
}

/** What `days` completed days at `monthly` earn, by the same rule as the server. */
function expectedEarned(monthly, days) {
  const today = new Date(`${pay.karachiToday()}T00:00:00Z`);
  let total = 0;
  for (let i = 1; i <= days; i += 1) {
    const d = new Date(today);
    d.setUTCDate(d.getUTCDate() - i);
    const inMonth = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).getUTCDate();
    total += monthly / inMonth;
  }
  return total;
}

const payOf = async (assignmentId, who = owner) =>
  (await as(who).get(`/api/v1/managers/assignments/${assignmentId}/pay`));

beforeAll(async () => {
  [owner, manager, otherManager, stranger, admin] = await Promise.all(
    ['landowner', 'manager', 'manager', 'landowner', 'admin'].map(makeUser));
  const res = await as(owner).post('/api/v1/parcels', { name: 'Pay test plot', coordinates: SQUARE });
  parcelId = res.body.data.parcel.id;
  areaAcres = Number(res.body.data.parcel.area_acres);
});

beforeEach(async () => {
  await pool.query('DELETE FROM parcel_managers WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM manager_invitations WHERE parcel_id = $1', [parcelId]);
});

afterAll(async () => {
  if (scaleIds.length) await pool.query('DELETE FROM manager_salary_scales WHERE id = ANY($1)', [scaleIds]);
  for (const u of [owner, manager, otherManager, stranger, admin]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

describe('the admin salary scale', () => {
  it('only an admin can publish, and the bands must cover every area without gaps', async () => {
    expect((await as(owner).post('/api/v1/admin/manager-salary-scale', { bands: BANDS, note: 'x y z' })).status)
      .toBe(403);
    const gap = await publish([
      { min_acres: 0, max_acres: 5, monthly_salary_pkr: 20000 },
      { min_acres: 6, max_acres: null, monthly_salary_pkr: 30000 },
    ]);
    expect(gap.status).toBe(422);
    expect(gap.body.errors[0].field).toBe('bands');
    const closed = await publish([{ min_acres: 0, max_acres: 5, monthly_salary_pkr: 20000 }]);
    expect(closed.status).toBe(422);
  });

  it('gives a new manager the band for the parcel\'s measured area', async () => {
    expect((await publish()).status).toBe(201);
    expect(areaAcres).toBeGreaterThan(5);
    expect(areaAcres).toBeLessThan(50);

    const a = (await assign()).body.data.assignment;
    const body = (await payOf(a.id)).body.data;
    expect(body.salary).toMatchObject({ monthlyPkr: 31000, basis: 'scale' });
    expect(Number(body.rates[0].area_acres)).toBeCloseTo(areaAcres, 3);
  });

  it('suggests the band before assigning', async () => {
    await publish();
    const res = await as(owner).get(`/api/v1/managers/salary-suggestion?parcelId=${parcelId}`);
    expect(res.status).toBe(200);
    expect(res.body.data).toMatchObject({ monthlySalaryPkr: 31000 });
    expect((await as(stranger).get(`/api/v1/managers/salary-suggestion?parcelId=${parcelId}`)).status).toBe(404);
  });

  it('a new scale moves salaries that follow the scale, and leaves hand-set ones alone', async () => {
    await publish();
    const onScale = (await assign()).body.data.assignment;
    await publish(BANDS.map((b) => ({ ...b, monthly_salary_pkr: b.monthly_salary_pkr + 4000 })), 'raise');
    expect((await payOf(onScale.id)).body.data.salary.monthlyPkr).toBe(35000);

    await as(owner).put(`/api/v1/managers/assignments/${onScale.id}/salary`,
      { monthlySalaryPkr: 50000, reason: 'Runs the tubewell as well' });
    await as(manager).post(`/api/v1/managers/assignments/${onScale.id}/salary-proposal/accept`);
    await publish(BANDS, 'back down');
    expect((await payOf(onScale.id)).body.data.salary).toMatchObject({ monthlyPkr: 50000, basis: 'landowner' });
  });
});

describe('what is earned', () => {
  it('pro-rates by day across a month boundary and a mid-month salary change', async () => {
    const a = (await assign({ monthlySalaryPkr: 31000 })).body.data.assignment;
    // 20 Aug (Pakistan time) to 10 Sep: 12 August days and 9 September days.
    await pool.query(
      `UPDATE parcel_managers SET assigned_at = '2026-08-20T05:00:00Z', revoked_at = '2026-09-10T05:00:00Z',
         is_active = FALSE WHERE id = $1`, [a.id]);
    await pool.query(`UPDATE manager_salary_rates SET effective_from = '2026-08-20' WHERE assignment_id = $1`, [a.id]);
    await pool.query(
      `INSERT INTO manager_salary_rates (assignment_id, monthly_salary_pkr, basis, effective_from, reason)
       VALUES ($1, 30000, 'landowner', '2026-09-01', 'new month, new salary')`, [a.id]);

    const months = await payRepo.earnedByMonth(a.id);
    expect(months.map((m) => [m.month, m.days, Number(m.earned_pkr)])).toEqual([
      ['2026-08', 12, 12000],   // 12/31 of 31,000
      ['2026-09', 9, 9000],     // 9/30 of 30,000
    ]);
  });

  it('counts only completed days, so a same-day removal owes nothing', async () => {
    const a = (await assign({ monthlySalaryPkr: 30000 })).body.data.assignment;
    expect((await payOf(a.id)).body.data.owedPkr).toBe(0);
    expect((await as(owner).del(`/api/v1/managers/assignments/${a.id}`)).status).toBe(200);
  });

  it('starts with no salary when there is neither a stated one nor a scale band', async () => {
    const { rows } = await pool.query('SELECT COUNT(*)::int AS n FROM manager_salary_scales');
    const a = (await assign()).body.data.assignment;
    const body = (await payOf(a.id)).body.data;
    if (rows[0].n === 0) expect(body.salary).toBeNull();
    expect(body.owedPkr).toBe(0);
  });
});

describe('salary changes', () => {
  const salaryUrl = (id) => `/api/v1/managers/assignments/${id}/salary`;
  const proposalUrl = (id, action = '') => `/api/v1/managers/assignments/${id}/salary-proposal${action}`;

  it('need a reason, wait for the manager, and apply from the day they accept', async () => {
    const a = (await assign({ monthlySalaryPkr: 30000 })).body.data.assignment;
    const noReason = await as(owner).put(salaryUrl(a.id), { monthlySalaryPkr: 40000 });
    expect(noReason.status).toBe(422);
    expect(noReason.body.errors[0].field).toBe('reason');

    const res = await as(owner).put(salaryUrl(a.id), { monthlySalaryPkr: 40000, reason: 'Second crop this season' });
    expect(res.status).toBe(202);
    expect(res.body.data.proposal).toMatchObject({ monthlyPkr: 40000, status: 'pending' });

    // Nothing changes yet; both sides see the offer.
    const before = (await payOf(a.id)).body.data;
    expect(before.salary.monthlyPkr).toBe(30000);
    expect(before.salaryProposal).toMatchObject({ monthlyPkr: 40000, reason: 'Second crop this season' });
    const mine = (await as(manager).get('/api/v1/managers/me/pay')).body.data.assignments.find((x) => x.assignment.id === a.id);
    expect(mine.salaryProposal.monthlyPkr).toBe(40000);
    const feed = await as(manager).get('/api/v1/notifications');
    expect(feed.body.data.notifications[0].type).toBe('salary_change_proposed');

    const accepted = await as(manager).post(proposalUrl(a.id, '/accept'));
    expect(accepted.status).toBe(200);
    expect(accepted.body.data.rate.effective_from.slice(0, 10)).toBe(pay.karachiToday());

    const after = (await payOf(a.id)).body.data;
    expect(after.salary).toMatchObject({ monthlyPkr: 40000, basis: 'landowner', reason: 'Second crop this season' });
    expect(after.salaryProposal).toBeNull();
    expect(after.lastSalaryProposal.status).toBe('accepted');
    const ownerFeed = await as(owner).get('/api/v1/notifications');
    expect(ownerFeed.body.data.notifications[0].type).toBe('salary_change_accepted');
  });

  it('a declined change leaves the salary alone and tells the landowner why', async () => {
    const a = (await assign({ monthlySalaryPkr: 30000 })).body.data.assignment;
    await as(owner).put(salaryUrl(a.id), { monthlySalaryPkr: 20000, reason: 'Smaller crop this year' });
    const res = await as(manager).post(proposalUrl(a.id, '/decline'), { note: 'Same work as before' });
    expect(res.status).toBe(200);

    const after = (await payOf(a.id)).body.data;
    expect(after.salary.monthlyPkr).toBe(30000);
    expect(after.lastSalaryProposal).toMatchObject({ status: 'declined', responseNote: 'Same work as before' });
    const ownerFeed = await as(owner).get('/api/v1/notifications');
    expect(ownerFeed.body.data.notifications[0].type).toBe('salary_change_declined');
    // Answered once: there is nothing left to accept.
    expect((await as(manager).post(proposalUrl(a.id, '/accept'))).status).toBe(404);
  });

  it('a new proposal replaces a pending one, and the landowner may withdraw it', async () => {
    const a = (await assign({ monthlySalaryPkr: 30000 })).body.data.assignment;
    await as(owner).put(salaryUrl(a.id), { monthlySalaryPkr: 35000, reason: 'First offer' });
    await as(owner).put(salaryUrl(a.id), { monthlySalaryPkr: 38000, reason: 'Better offer' });
    expect((await payOf(a.id)).body.data.salaryProposal.monthlyPkr).toBe(38000);

    expect((await as(owner).del(proposalUrl(a.id))).status).toBe(200);
    expect((await payOf(a.id)).body.data.salaryProposal).toBeNull();
    expect((await as(manager).post(proposalUrl(a.id, '/accept'))).status).toBe(404);
    expect((await as(owner).del(proposalUrl(a.id))).status).toBe(404);
  });

  it('refuses a "change" to the salary already in force', async () => {
    const a = (await assign({ monthlySalaryPkr: 30000 })).body.data.assignment;
    const res = await as(owner).put(salaryUrl(a.id), { monthlySalaryPkr: 30000, reason: 'No change really' });
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('monthlySalaryPkr');
  });

  it('is proposed only by the landowner and answered only by the manager', async () => {
    const a = (await assign({ monthlySalaryPkr: 30000 })).body.data.assignment;
    expect((await as(manager).put(salaryUrl(a.id), { monthlySalaryPkr: 90000, reason: 'I deserve more' })).status)
      .toBe(403);
    await as(owner).put(salaryUrl(a.id), { monthlySalaryPkr: 32000, reason: 'Small raise' });
    expect((await as(owner).post(proposalUrl(a.id, '/accept'))).status).toBe(403);
    expect((await as(stranger).post(proposalUrl(a.id, '/accept'))).status).toBe(403);
    expect((await as(otherManager).post(proposalUrl(a.id, '/accept'))).status).toBe(404);
    expect((await as(manager).del(proposalUrl(a.id))).status).toBe(403);
  });
});

describe('payments', () => {
  let a;
  beforeEach(async () => {
    a = (await assign({ monthlySalaryPkr: 30000 })).body.data.assignment;
    await backdate(a.id, 10);
  });

  it('owed is what 10 completed days earned, computed by the server', async () => {
    const body = (await payOf(a.id)).body.data;
    expect(body.earnedPkr).toBeCloseTo(expectedEarned(30000, 10), 1);
    expect(body.owedPkr).toBeCloseTo(body.earnedPkr, 2);
  });

  it('cannot exceed what is owed, and reduce it when recorded', async () => {
    const { owedPkr } = (await payOf(a.id)).body.data;
    const tooMuch = await as(owner).post(`/api/v1/managers/assignments/${a.id}/payments`,
      { amountPkr: owedPkr + 1000, method: 'cash' });
    expect(tooMuch.status).toBe(422);
    expect(tooMuch.body.errors[0].field).toBe('amountPkr');

    const paid = await as(owner).post(`/api/v1/managers/assignments/${a.id}/payments`,
      { amountPkr: 5000, method: 'bank', note: 'first week' });
    expect(paid.status).toBe(201);
    const after = (await payOf(a.id)).body.data;
    expect(after.paidPkr).toBe(5000);
    expect(after.owedPkr).toBeCloseTo(owedPkr - 5000, 2);
  });

  it('ignores any earned or owed figure the client sends', async () => {
    const res = await as(owner).post(`/api/v1/managers/assignments/${a.id}/payments`,
      { amountPkr: 1000, method: 'cash', earnedPkr: 999999, owedPkr: 999999 });
    expect(res.status).toBe(201);
    expect((await payOf(a.id)).body.data.earnedPkr).toBeCloseTo(expectedEarned(30000, 10), 1);
  });

  it('cannot be dated in the future', async () => {
    const res = await as(owner).post(`/api/v1/managers/assignments/${a.id}/payments`,
      { amountPkr: 1000, method: 'cash', paidOn: '2099-01-01' });
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('paidOn');
  });

  it('a voided payment stops counting but stays on record', async () => {
    const p = (await as(owner).post(`/api/v1/managers/assignments/${a.id}/payments`,
      { amountPkr: 2000, method: 'cash' })).body.data.payment;
    const voided = await as(owner).post(`/api/v1/managers/assignments/${a.id}/payments/${p.id}/void`,
      { reason: 'Entered twice' });
    expect(voided.status).toBe(200);
    const body = (await payOf(a.id)).body.data;
    expect(body.paidPkr).toBe(0);
    expect(body.payments[0]).toMatchObject({ id: p.id, void_reason: 'Entered twice' });
  });

  it('the manager sees their own pay; nobody else does', async () => {
    expect((await payOf(a.id, manager)).status).toBe(200);
    expect((await payOf(a.id, otherManager)).status).toBe(404);
    expect((await payOf(a.id, stranger)).status).toBe(404);
    expect((await as(manager).post(`/api/v1/managers/assignments/${a.id}/payments`,
      { amountPkr: 100, method: 'cash' })).status).toBe(403);

    const mine = await as(manager).get('/api/v1/managers/me/pay');
    expect(mine.status).toBe(200);
    expect(mine.body.data.assignments.map((x) => x.assignment.id)).toContain(a.id);
  });
});

describe('pay before you remove', () => {
  let a;
  beforeEach(async () => {
    a = (await assign({ monthlySalaryPkr: 30000 })).body.data.assignment;
    await backdate(a.id, 5);
  });

  it('refuses to remove a manager who is owed salary', async () => {
    const res = await as(owner).del(`/api/v1/managers/assignments/${a.id}`);
    expect(res.status).toBe(409);
    expect(res.body.code).toBe('UNPAID_SALARY');
    expect(res.body.owedPkr).toBeGreaterThan(0);
    const { rows } = await pool.query('SELECT is_active FROM parcel_managers WHERE id = $1', [a.id]);
    expect(rows[0].is_active).toBe(true);
  });

  it('refuses to replace a manager who is owed salary', async () => {
    const res = await assign({ replace: true }, otherManager);
    expect(res.status).toBe(409);
    expect(res.body.code).toBe('UNPAID_SALARY');
    const { rows } = await pool.query(
      'SELECT manager_id FROM parcel_managers WHERE parcel_id = $1 AND is_active', [parcelId]);
    expect(rows).toEqual([{ manager_id: manager.id }]);
  });

  it('settle pays exactly what is owed and removes them in one step', async () => {
    const { owedPkr } = (await payOf(a.id)).body.data;
    const res = await as(owner).post(`/api/v1/managers/assignments/${a.id}/settle`, { method: 'cash' });
    expect(res.status).toBe(200);
    expect(Number(res.body.data.payment.amount_pkr)).toBeCloseTo(owedPkr, 2);
    expect(res.body.data.payment.is_settlement).toBe(true);
    expect(res.body.data.assignment.is_active).toBe(false);

    const after = (await payOf(a.id)).body.data;
    expect(after.owedPkr).toBe(0);
    const feed = await as(manager).get('/api/v1/notifications');
    expect(feed.body.data.notifications.map((n) => n.type))
      .toEqual(expect.arrayContaining(['salary_paid', 'manager_unassigned']));

    // Once settled, the parcel can go to someone else.
    expect((await assign({}, otherManager)).status).toBe(201);
  });

  it('after paying in full, an ordinary removal works', async () => {
    const { owedPkr } = (await payOf(a.id)).body.data;
    await as(owner).post(`/api/v1/managers/assignments/${a.id}/payments`, { amountPkr: owedPkr, method: 'cash' });
    expect((await as(owner).del(`/api/v1/managers/assignments/${a.id}`)).status).toBe(200);
  });
});

describe('invitations carry the offered salary', () => {
  it('applies it when the invitation is accepted', async () => {
    const invite = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email: `pay-invite-${Date.now()}@example.test`, monthlySalaryPkr: 27000 });
    expect(invite.status).toBe(201);
    expect(sendInvite).toHaveBeenCalledWith(expect.stringMatching(/^pay-invite-.*@example\.test$/), expect.any(Object));
    const accepted = await as(otherManager).post('/api/v1/managers/invitations/accept',
      { token: invite.body.data.token });
    expect(accepted.status).toBe(200);
    const body = (await payOf(accepted.body.data.assignment.id)).body.data;
    expect(body.salary).toMatchObject({ monthlyPkr: 27000, basis: 'landowner' });
  });
});
