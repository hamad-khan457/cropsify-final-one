/**
 * Managers: parcel assignment, permission levels, invitations, ratings.
 *
 * The access rules are the point. Everything built after this — tasks, expenses,
 * attendance, messages — asks parcel.access.js who may touch a parcel, so a hole
 * here is a hole in all of them.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');

// Invitations now wait for the email to be sent. Stand in for the mail server:
// a test run must not send real mail from the project's account.
const mailer = require('../src/utils/email.utils');
const sendInvite = jest.spyOn(mailer, 'sendManagerInviteEmail').mockResolvedValue();
const access = require('../src/modules/parcels/parcel.access');
const managerService = require('../src/modules/managers/manager.service');

let owner;        // landowner who owns the parcel
let stranger;     // a second landowner, with no relationship to it
let manager;      // assigned manager
let otherManager; // registered but unassigned
let parcelId;

const SQUARE = [
  { lat: 33.5990, lng: 72.9990 }, { lat: 33.5990, lng: 73.0010 },
  { lat: 33.6010, lng: 73.0010 }, { lat: 33.6010, lng: 72.9990 },
];

async function makeUser(role) {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ($1, $2, 'x', $3, TRUE) RETURNING id, role, email`,
    [`${role} test`, `mgr-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, email: u.email, role: u.role,
           token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

const as = (user) => ({
  get:   (p) => request(app).get(p).set('Authorization', `Bearer ${user.token}`),
  post:  (p, b) => request(app).post(p).set('Authorization', `Bearer ${user.token}`).send(b),
  patch: (p, b) => request(app).patch(p).set('Authorization', `Bearer ${user.token}`).send(b),
  del:   (p) => request(app).delete(p).set('Authorization', `Bearer ${user.token}`),
});

beforeAll(async () => {
  await pool.query('SELECT postgis_version()');
  owner = await makeUser('landowner');
  stranger = await makeUser('landowner');
  manager = await makeUser('manager');
  otherManager = await makeUser('manager');

  const res = await as(owner).post('/api/v1/parcels', { name: 'Access test plot', coordinates: SQUARE });
  parcelId = res.body.data.parcel.id;
});

afterAll(async () => {
  for (const u of [owner, stranger, manager, otherManager]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

beforeEach(async () => {
  await pool.query('DELETE FROM parcel_managers WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM manager_invitations WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM manager_ratings WHERE parcel_id = $1', [parcelId]);
  await pool.query('DELETE FROM budgets WHERE parcel_id = $1', [parcelId]);
});

const assign = (body = {}) =>
  as(owner).post('/api/v1/managers/assignments',
    { parcelId, managerId: manager.id, ...body });

describe('parcel.access — the rule every later module depends on', () => {
  it('gives the owner everything', async () => {
    const a = await access.assertParcelAccess(owner.id, parcelId, 'manage');
    expect(a.isOwner).toBe(true);
    expect(a.permissionLevel).toBe('owner');
    expect(a.can('write')).toBe(true);
  });

  it('treats a parcel the caller has no relationship to as not found', async () => {
    await expect(access.assertParcelAccess(stranger.id, parcelId, 'read'))
      .rejects.toMatchObject({ statusCode: 404 });
    // 404, not 403 — a 403 would confirm the parcel exists.
    await expect(access.assertParcelAccess(manager.id, parcelId, 'read'))
      .rejects.toMatchObject({ statusCode: 404 });
  });

  it('gives an assigned manager exactly what their level allows', async () => {
    await assign({ permissionLevel: 'view_only' });

    const a = await access.assertParcelAccess(manager.id, parcelId, 'read');
    expect(a.isOwner).toBe(false);
    expect(a.permissionLevel).toBe('view_only');

    // Visible, so refusing to write is a real permission answer, not a hidden row.
    await expect(access.assertParcelAccess(manager.id, parcelId, 'write'))
      .rejects.toMatchObject({ statusCode: 403 });
  });

  it('never lets a manager act as the owner, whatever their level', async () => {
    await assign({ permissionLevel: 'full' });
    await expect(access.assertParcelAccess(manager.id, parcelId, 'owner'))
      .rejects.toMatchObject({ statusCode: 403 });
  });

  it('cuts access off the moment an assignment is revoked', async () => {
    const created = await assign();
    await expect(access.assertParcelAccess(manager.id, parcelId, 'read')).resolves.toBeDefined();

    await as(owner).del(`/api/v1/managers/assignments/${created.body.data.assignment.id}`);

    await expect(access.assertParcelAccess(manager.id, parcelId, 'read'))
      .rejects.toMatchObject({ statusCode: 404 });
  });

  it('lists only the parcels a user can reach', async () => {
    expect(await access.accessibleParcelIds(owner.id)).toContain(parcelId);
    expect(await access.accessibleParcelIds(manager.id)).not.toContain(parcelId);

    await assign();
    expect(await access.accessibleParcelIds(manager.id)).toContain(parcelId);
    expect(await access.managersOfParcel(parcelId)).toEqual([manager.id]);
  });
});

describe('POST /managers/assignments', () => {
  it('assigns a manager, defaults the level, and notifies them', async () => {
    const res = await assign();
    expect(res.status).toBe(201);
    expect(res.body.data.assignment.permission_level).toBe('standard');
    expect(res.body.data.assignment.can_create_tasks).toBe(true);

    const feed = await as(manager).get('/api/v1/notifications');
    expect(feed.body.data.notifications[0].type).toBe('manager_assigned');
    expect(feed.body.data.notifications[0].entity_id).toBe(parcelId);
  });

  it('refuses to assign the same manager twice', async () => {
    await assign();
    const again = await assign();
    expect(again.status).toBe(409);
  });

  it('allows re-assignment after a revocation', async () => {
    const first = await assign();
    await as(owner).del(`/api/v1/managers/assignments/${first.body.data.assignment.id}`);
    // The unique index is partial on is_active, so a closed row must not block this.
    expect((await assign()).status).toBe(201);
  });

  it('will not let a stranger assign anyone to someone else’s parcel', async () => {
    const res = await as(stranger).post('/api/v1/managers/assignments',
      { parcelId, managerId: manager.id });
    expect(res.status).toBe(404);
  });

  it('will not let a manager assign another manager', async () => {
    await assign({ permissionLevel: 'full' });
    const res = await as(manager).post('/api/v1/managers/assignments',
      { parcelId, managerId: otherManager.id });
    // Blocked by role before it ever reaches the parcel check.
    expect(res.status).toBe(403);
  });

  it('rejects a user who is not a manager', async () => {
    const res = await as(owner).post('/api/v1/managers/assignments',
      { parcelId, managerId: stranger.id });
    expect(res.status).toBe(404);
  });

  it('validates the body', async () => {
    const res = await as(owner).post('/api/v1/managers/assignments',
      { parcelId, managerId: manager.id, permissionLevel: 'god_mode' });
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'permissionLevel')).toBeDefined();
  });
});

describe('one manager per parcel', () => {
  const activeOn = async (id = parcelId) => (await pool.query(
    'SELECT manager_id FROM parcel_managers WHERE parcel_id = $1 AND is_active', [id])).rows;
  const budgetsOf = async () => (await pool.query(
    'SELECT amount_pkr FROM budgets WHERE parcel_id = $1', [parcelId])).rows;

  it('refuses a second manager and names the one who holds the parcel', async () => {
    await assign();
    const res = await as(owner).post('/api/v1/managers/assignments',
      { parcelId, managerId: otherManager.id });
    expect(res.status).toBe(409);
    expect(res.body.code).toBe('PARCEL_HAS_MANAGER');
    expect(res.body.currentManager).toMatchObject({ id: manager.id, name: 'manager test' });
    expect(await activeOn()).toEqual([{ manager_id: manager.id }]);
  });

  it('replaces the manager in one step, closing the old access rather than deleting it', async () => {
    const first = await assign();
    const res = await as(owner).post('/api/v1/managers/assignments',
      { parcelId, managerId: otherManager.id, replace: true });
    expect(res.status).toBe(201);
    expect(res.body.data.replaced).toMatchObject({ manager_id: manager.id, is_active: false });
    expect(await activeOn()).toEqual([{ manager_id: otherManager.id }]);

    const { rows } = await pool.query(
      'SELECT is_active, revoked_at FROM parcel_managers WHERE id = $1', [first.body.data.assignment.id]);
    expect(rows[0].is_active).toBe(false);
    expect(rows[0].revoked_at).not.toBeNull();
    await expect(access.assertParcelAccess(manager.id, parcelId, 'read'))
      .rejects.toMatchObject({ statusCode: 404 });
  });

  it('a refused second manager leaves the parcel budget alone', async () => {
    await assign({ budgetPkr: 50000 });
    const res = await as(owner).post('/api/v1/managers/assignments',
      { parcelId, managerId: otherManager.id, budgetPkr: 1 });
    expect(res.status).toBe(409);
    expect(Number((await budgetsOf())[0].amount_pkr)).toBe(50000);
  });

  it('still lets one manager run several parcels', async () => {
    const second = await as(owner).post('/api/v1/parcels', { name: 'Second plot', coordinates: SQUARE });
    const secondId = second.body.data.parcel.id;
    try {
      expect((await assign()).status).toBe(201);
      expect((await as(owner).post('/api/v1/managers/assignments',
        { parcelId: secondId, managerId: manager.id })).status).toBe(201);
      const mine = await as(manager).get('/api/v1/managers/me/parcels');
      expect(mine.body.data.parcels.map((p) => p.id)).toEqual(expect.arrayContaining([parcelId, secondId]));
    } finally {
      await pool.query('DELETE FROM parcels WHERE id = $1', [secondId]);
    }
  });

  it('two assignments racing for a free parcel cannot both win', async () => {
    const results = await Promise.all([manager, otherManager].map((m) =>
      as(owner).post('/api/v1/managers/assignments', { parcelId, managerId: m.id })));
    expect(results.map((r) => r.status).sort()).toEqual([201, 409]);
    expect(await activeOn()).toHaveLength(1);
  });

  it('the database refuses a second live row even past the API', async () => {
    await assign();
    await expect(pool.query(
      'INSERT INTO parcel_managers (parcel_id, manager_id) VALUES ($1, $2)', [parcelId, otherManager.id],
    )).rejects.toMatchObject({ code: '23505' });
  });

  it('will not invite anyone to a parcel that has its manager', async () => {
    await assign();
    const res = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email: `nope-${Date.now()}@example.test` });
    expect(res.status).toBe(409);
    expect(res.body.code).toBe('PARCEL_HAS_MANAGER');
    const { rows } = await pool.query(
      'SELECT COUNT(*)::int AS n FROM manager_invitations WHERE parcel_id = $1', [parcelId]);
    expect(rows[0].n).toBe(0);
  });

  it("assigning a manager closes the parcel's open invitations", async () => {
    const invite = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email: `late-${Date.now()}@example.test` });
    await assign();
    const res = await as(otherManager).post('/api/v1/managers/invitations/accept',
      { token: invite.body.data.token });
    expect(res.status).toBe(422);
    expect(await activeOn()).toEqual([{ manager_id: manager.id }]);
  });

  it('an invitation overtaken by an assignment is refused, not consumed', async () => {
    const invite = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email: `race-${Date.now()}@example.test` });
    // Given away behind the API's back, as a racing request would.
    await pool.query('INSERT INTO parcel_managers (parcel_id, manager_id) VALUES ($1, $2)',
      [parcelId, manager.id]);
    const res = await as(otherManager).post('/api/v1/managers/invitations/accept',
      { token: invite.body.data.token });
    expect(res.status).toBe(409);
    expect(res.body.code).toBe('PARCEL_HAS_MANAGER');
    const { rows } = await pool.query('SELECT accepted_at FROM manager_invitations WHERE id = $1',
      [invite.body.data.invitation.id]);
    expect(rows[0].accepted_at).toBeNull();
  });
});

describe('PATCH /managers/assignments/:id', () => {
  it('changes the level and the spending ceiling', async () => {
    const created = await assign({ maxExpenseAmount: 5000 });
    const id = created.body.data.assignment.id;

    const res = await as(owner).patch(`/api/v1/managers/assignments/${id}`,
      { permissionLevel: 'full', maxExpenseAmount: 20000, canCreateTasks: false });

    expect(res.status).toBe(200);
    expect(res.body.data.assignment.permission_level).toBe('full');
    expect(Number(res.body.data.assignment.max_expense_amount)).toBe(20000);
    expect(res.body.data.assignment.can_create_tasks).toBe(false);

    const a = await access.assertParcelAccess(manager.id, parcelId, 'manage');
    expect(a.maxExpenseAmount).toBe(20000);
  });

  it('leaves the ceiling alone when the field is absent, and clears it on an explicit null', async () => {
    const created = await assign({ maxExpenseAmount: 5000 });
    const id = created.body.data.assignment.id;

    const untouched = await as(owner).patch(`/api/v1/managers/assignments/${id}`,
      { permissionLevel: 'view_only' });
    expect(Number(untouched.body.data.assignment.max_expense_amount)).toBe(5000);

    const cleared = await as(owner).patch(`/api/v1/managers/assignments/${id}`,
      { maxExpenseAmount: null });
    expect(cleared.body.data.assignment.max_expense_amount).toBeNull();
  });

  it('will not let another landowner edit it', async () => {
    const created = await assign();
    const res = await as(stranger).patch(
      `/api/v1/managers/assignments/${created.body.data.assignment.id}`,
      { permissionLevel: 'full' });
    expect(res.status).toBe(404);
  });
});

describe('invitations', () => {
  const inviteEmail = () => `invitee-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`;

  it('creates an invitation and returns the token exactly once', async () => {
    const res = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email: inviteEmail(), permissionLevel: 'full' });

    expect(res.status).toBe(201);
    expect(res.body.data.token).toMatch(/^[0-9a-f]{64}$/);

    // Only the hash is stored — a database leak must not yield a working link.
    const { rows } = await pool.query(
      'SELECT token_hash FROM manager_invitations WHERE id = $1', [res.body.data.invitation.id]);
    expect(rows[0].token_hash).not.toBe(res.body.data.token);
    expect(rows[0].token_hash).toHaveLength(64);
  });

  it('lets an invited manager redeem it, once', async () => {
    const invite = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email: inviteEmail(), permissionLevel: 'full' });
    const { token } = invite.body.data;

    const accepted = await as(otherManager).post('/api/v1/managers/invitations/accept', { token });
    expect(accepted.status).toBe(200);
    expect(accepted.body.data.assignment.permission_level).toBe('full');

    const a = await access.assertParcelAccess(otherManager.id, parcelId, 'manage');
    expect(a.permissionLevel).toBe('full');

    // Single use.
    const replay = await as(manager).post('/api/v1/managers/invitations/accept', { token });
    expect(replay.status).toBe(422);
  });

  it('refuses an expired invitation', async () => {
    const invite = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email: inviteEmail() });
    await pool.query(
      `UPDATE manager_invitations SET expires_at = NOW() - INTERVAL '1 day' WHERE id = $1`,
      [invite.body.data.invitation.id]);

    const res = await as(manager).post('/api/v1/managers/invitations/accept',
      { token: invite.body.data.token });
    expect(res.status).toBe(422);
    expect(res.body.message).toMatch(/no longer valid/i);
  });

  it('refuses a revoked invitation', async () => {
    const invite = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email: inviteEmail() });
    await as(owner).del(`/api/v1/managers/invitations/${invite.body.data.invitation.id}`);

    const res = await as(manager).post('/api/v1/managers/invitations/accept',
      { token: invite.body.data.token });
    expect(res.status).toBe(422);
  });

  it('refuses a token that was never issued', async () => {
    const res = await as(manager).post('/api/v1/managers/invitations/accept',
      { token: 'a'.repeat(64) });
    expect(res.status).toBe(404);
  });

  it('tells the landowner to assign directly when the invitee already has an account', async () => {
    const res = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email: manager.email });
    expect(res.status).toBe(409);
    expect(res.body.message).toMatch(/already on Cropsify/i);
    // The app branches on the code and searches the managers list for `contact`.
    expect(res.body.code).toBe('MANAGER_EXISTS');
    expect(res.body.contact).toBe(manager.email);
    const { rows } = await pool.query(
      'SELECT COUNT(*)::int AS n FROM manager_invitations WHERE lower(email) = lower($1)', [manager.email]);
    expect(rows[0].n).toBe(0);
  });

  it('recognises an existing manager by phone too', async () => {
    const phone = `03${String(Math.floor(Math.random() * 1e9)).padStart(9, '0')}`;
    await pool.query('UPDATE users SET phone = $2 WHERE id = $1', [otherManager.id, phone]);
    const res = await as(owner).post('/api/v1/managers/invitations', { parcelId, phone });
    expect(res.status).toBe(409);
    expect(res.body).toMatchObject({ code: 'MANAGER_EXISTS', contact: phone });
    await pool.query('UPDATE users SET phone = NULL WHERE id = $1', [otherManager.id]);
  });

  it('an existing account that is not a manager gets its own code and no contact', async () => {
    const res = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email: stranger.email });
    expect(res.status).toBe(409);
    expect(res.body.code).toBe('ACCOUNT_NOT_MANAGER');
    expect(res.body.contact).toBeUndefined();
  });

  it('the one search box also finds a manager by region or speciality', async () => {
    await pool.query(
      `INSERT INTO manager_profiles (user_id, location, specializations)
       VALUES ($1, 'Multan, Punjab', ARRAY['Wheat','Cotton'])
       ON CONFLICT (user_id) DO UPDATE SET location = EXCLUDED.location,
                                           specializations = EXCLUDED.specializations`,
      [manager.id],
    );
    const ids = async (q) => (await as(owner).get(`/api/v1/managers/search?q=${encodeURIComponent(q)}`))
      .body.data.managers.map((m) => m.id);
    expect(await ids('multan')).toContain(manager.id);   // region, any case
    expect(await ids('cott')).toContain(manager.id);     // speciality, partial
    expect(await ids('rice')).not.toContain(manager.id);
    await pool.query('DELETE FROM manager_profiles WHERE user_id = $1', [manager.id]);
  });

  it('the managers search finds a manager by exact email or phone, never by a fragment', async () => {
    const byEmail = await as(owner).get(`/api/v1/managers/search?q=${encodeURIComponent(manager.email.toUpperCase())}`);
    expect(byEmail.body.data.managers.map((m) => m.id)).toContain(manager.id);

    const fragment = await as(owner).get(`/api/v1/managers/search?q=${encodeURIComponent(manager.email.slice(0, 12))}`);
    expect(fragment.body.data.managers.map((m) => m.id)).not.toContain(manager.id);

    const phone = `03${String(Math.floor(Math.random() * 1e9)).padStart(9, '0')}`;
    await pool.query('UPDATE users SET phone = $2 WHERE id = $1', [manager.id, phone]);
    const byPhone = await as(owner).get(`/api/v1/managers/search?q=${phone}`);
    expect(byPhone.body.data.managers.map((m) => m.id)).toEqual([manager.id]);
    await pool.query('UPDATE users SET phone = NULL WHERE id = $1', [manager.id]);
  });

  it('needs an email or a phone number', async () => {
    const res = await as(owner).post('/api/v1/managers/invitations', { parcelId });
    expect(res.status).toBe(422);
  });

  it('links a manager to the parcel the moment they finish registering', async () => {
    // FR4.4: invited before they had an account, assigned as soon as they have one.
    // The auth flow calls this after promoting a pending registration to a user.
    const email = inviteEmail();
    await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email, permissionLevel: 'view_only' });

    const newcomer = await makeUser('manager');
    await pool.query('UPDATE users SET email = $2 WHERE id = $1', [newcomer.id, email]);

    const claimed = await managerService.claimInvitationsForNewManager(newcomer.id, email);
    expect(claimed).toHaveLength(1);

    const a = await access.assertParcelAccess(newcomer.id, parcelId, 'read');
    expect(a.permissionLevel).toBe('view_only');

    // Consumed, so a second registration on the same address grants nothing.
    expect(await managerService.claimInvitationsForNewManager(newcomer.id, email)).toHaveLength(0);

    await pool.query('DELETE FROM users WHERE id = $1', [newcomer.id]);
  });
});

describe('ratings and performance', () => {
  it('stores a monthly rating and replaces it rather than stacking', async () => {
    await assign();

    const first = await as(owner).post(`/api/v1/managers/${manager.id}/ratings`,
      { parcelId, stars: 4, note: 'Solid month', month: '2026-03-15' });
    expect(first.status).toBe(201);

    // Normalised to the first of the month. Asserted in SQL rather than through
    // `new Date(...)`: the pg driver parses a DATE to local midnight, so on a
    // UTC+5 machine 2026-03-01 reads back as the 28th of February in UTC.
    const { rows: stored } = await pool.query(
      `SELECT to_char(month, 'YYYY-MM-DD') AS month FROM manager_ratings WHERE id = $1`,
      [first.body.data.rating.id],
    );
    expect(stored[0].month).toBe('2026-03-01');

    await as(owner).post(`/api/v1/managers/${manager.id}/ratings`,
      { parcelId, stars: 5, month: '2026-03-28' });

    const ratings = await as(owner).get(`/api/v1/managers/${manager.id}/ratings?parcelId=${parcelId}`);
    expect(ratings.body.data.ratings).toHaveLength(1);
    expect(ratings.body.data.ratings[0].stars).toBe(5);
  });

  it('will not rate a manager who is not assigned to the parcel', async () => {
    const res = await as(owner).post(`/api/v1/managers/${manager.id}/ratings`,
      { parcelId, stars: 5 });
    expect(res.status).toBe(422);
  });

  it('rejects stars outside 1–5', async () => {
    await assign();
    const res = await as(owner).post(`/api/v1/managers/${manager.id}/ratings`,
      { parcelId, stars: 9 });
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'stars')).toBeDefined();
  });

  it('scores only what it can measure, and says which components those were', async () => {
    await assign();
    await as(owner).post(`/api/v1/managers/${manager.id}/ratings`, { parcelId, stars: 5 });

    const res = await as(owner).get(`/api/v1/managers/${manager.id}/performance?parcelId=${parcelId}`);
    expect(res.status).toBe(200);

    const d = res.body.data;
    // 5 stars is the top of the scale, so the one measurable component is 100.
    expect(d.score).toBe(100);
    expect(d.scoreBasis.measuredComponents).toEqual(['manualRating']);
    // Honest about its own coverage: 0.20 of the intended weighting.
    expect(d.scoreBasis.coverage).toBe(0.2);
    expect(d.components.taskCompletion.available).toBe(false);
    expect(d.components.expenseAccuracy.available).toBe(false);
  });

  it('returns a null score rather than a zero when nothing is measurable', async () => {
    await assign();
    const res = await as(owner).get(`/api/v1/managers/${manager.id}/performance?parcelId=${parcelId}`);
    // A manager nobody has rated is unscored, not failing.
    expect(res.body.data.score).toBeNull();
    expect(res.body.data.scoreBasis.measuredComponents).toEqual([]);
  });
});

describe('search and the manager’s own view', () => {
  it('finds managers by name, location and crop', async () => {
    await as(manager).request?.constructor; // no-op, keeps the helper shape obvious
    await request(app).put('/api/v1/managers/me/profile')
      .set('Authorization', `Bearer ${manager.token}`)
      .send({ location: 'Rawalpindi', yearsExperience: 8, specializations: ['Wheat', 'Maize'] });

    const byLocation = await as(owner).get('/api/v1/managers/search?location=Rawalpindi');
    expect(byLocation.status).toBe(200);
    expect(byLocation.body.data.managers.map((m) => m.id)).toContain(manager.id);

    const byCrop = await as(owner).get('/api/v1/managers/search?crop=wheat');
    expect(byCrop.body.data.managers.map((m) => m.id)).toContain(manager.id);

    const noMatch = await as(owner).get('/api/v1/managers/search?crop=sugarcane');
    expect(noMatch.body.data.managers.map((m) => m.id)).not.toContain(manager.id);
  });

  it('is closed to managers — the hiring surface is the landowner’s', async () => {
    expect((await as(manager).get('/api/v1/managers/search')).status).toBe(403);
  });

  it('shows a manager the parcels they were given, and nothing else', async () => {
    const before = await as(manager).get('/api/v1/managers/me/parcels');
    expect(before.body.data.parcels).toHaveLength(0);

    await assign({ permissionLevel: 'full', maxExpenseAmount: 9000 });

    const after = await as(manager).get('/api/v1/managers/me/parcels');
    expect(after.body.data.parcels).toHaveLength(1);
    expect(after.body.data.parcels[0].id).toBe(parcelId);
    expect(after.body.data.parcels[0].permission_level).toBe('full');
    expect(after.body.data.parcels[0].owner_name).toBeTruthy();
    // The boundary travels too: GET /parcels/:id is the owner's alone, and the
    // manager's satellite map draws the outline from this.
    expect(Array.isArray(after.body.data.parcels[0].coordinates)).toBe(true);

    // A different manager sees none of it.
    expect((await as(otherManager).get('/api/v1/managers/me/parcels')).body.data.parcels)
      .toHaveLength(0);
  });

  it('counts the manager’s parcels on the profile, as search does', async () => {
    await assign();
    const res = await as(owner).get(`/api/v1/managers/${manager.id}`);
    expect(res.status).toBe(200);
    // The app replaces the search row with this one; without the count the
    // profile read "0 parcels in all" for a manager running the caller's parcel.
    expect(res.body.data.manager.assigned_parcels).toBe(1);
  });

  it('requires a token', async () => {
    expect((await request(app).get('/api/v1/managers/search')).status).toBe(401);
  });
});

// ---------------------------------------------------------------------------
describe('the invitation email and the page it links to', () => {
  const { buildManagerInviteEmail } = require('../src/utils/email.utils');
  const finance = require('../src/modules/finance/finance.service');
  const inviteEmail = () => `page-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`;
  const previousUrl = process.env.PUBLIC_URL;

  beforeAll(async () => {
    process.env.PUBLIC_URL = 'http://192.168.1.20:5000/';
    // A name with markup in it: it must arrive as text, in the page and the email.
    await pool.query(`UPDATE users SET full_name = 'Rana <b>Akbar</b> & Sons' WHERE id = $1`, [owner.id]);
  });
  afterAll(() => {
    if (previousUrl === undefined) delete process.env.PUBLIC_URL;
    else process.env.PUBLIC_URL = previousUrl;
  });

  const invite = async (email = inviteEmail()) => {
    const res = await as(owner).post('/api/v1/managers/invitations', { parcelId, email });
    return { ...res.body.data, email };
  };

  it('the emailed link is this API\'s own page, at PUBLIC_URL', async () => {
    const { link, token } = await invite();
    expect(link).toBe(`http://192.168.1.20:5000/invite/${token}`);
  });

  it('the page names who invited them, to which parcel, and how to join', async () => {
    const { token, email } = await invite();
    const res = await request(app).get(`/invite/${token}`);
    expect(res.status).toBe(200);
    expect(res.headers['content-type']).toMatch(/text\/html/);
    expect(res.headers['cache-control']).toBe('no-store');
    expect(res.headers['referrer-policy']).toBe('no-referrer');
    expect(res.text).toContain('Manager invitation');
    expect(res.text).toContain('Manage <em>Access test plot</em> on Cropsify');
    expect(res.text).toContain(email);
    expect(res.text).toContain('How to accept');
    expect(res.text).toContain('Register as a Manager');
    // Escaped, never rendered as markup.
    expect(res.text).toContain('Rana &lt;b&gt;Akbar&lt;/b&gt; &amp; Sons');
    expect(res.text).not.toContain('<b>Akbar</b>');
  });

  it('a withdrawn, expired or used invitation says so', async () => {
    const revoked = await invite();
    await as(owner).del(`/api/v1/managers/invitations/${revoked.invitation.id}`);
    expect((await request(app).get(`/invite/${revoked.token}`)).text).toContain('Invitation withdrawn');

    const expired = await invite();
    await pool.query(`UPDATE manager_invitations SET expires_at = NOW() - INTERVAL '1 day' WHERE id = $1`,
      [expired.invitation.id]);
    expect((await request(app).get(`/invite/${expired.token}`)).text).toContain('Invitation expired');

    const used = await invite();
    await as(otherManager).post('/api/v1/managers/invitations/accept', { token: used.token });
    expect((await request(app).get(`/invite/${used.token}`)).text).toContain('Invitation accepted');
    await pool.query('DELETE FROM parcel_managers WHERE parcel_id = $1 AND manager_id = $2',
      [parcelId, otherManager.id]);
  });

  it('"Download the app" says coming soon until APP_DOWNLOAD_URL is set, then links there', async () => {
    const { token } = await invite();
    delete process.env.APP_DOWNLOAD_URL;
    const soon = (await request(app).get(`/invite/${token}`)).text;
    expect(soon).toContain('Coming soon on Google Play');
    expect(soon).not.toContain('<a class="cx-btn"');

    process.env.APP_DOWNLOAD_URL = 'https://play.google.com/store/apps/details?id=pk.cropsify';
    const live = (await request(app).get(`/invite/${token}`)).text;
    expect(live).toContain('<a class="cx-btn" href="https://play.google.com/store/apps/details?id=pk.cropsify">');
    expect(live).not.toContain('Coming soon');
    delete process.env.APP_DOWNLOAD_URL;
  });

  it('an unknown or malformed token is a 404 page, not an error', async () => {
    const unknown = await request(app).get(`/invite/${'ab'.repeat(32)}`);
    expect(unknown.status).toBe(404);
    expect(unknown.text).toContain('Link not valid');
    const junk = await request(app).get('/invite/not-a-token');
    expect(junk.status).toBe(404);
    expect(junk.text).toContain('Link not valid');
  });

  it('"sent" means the email was handed to the mail server, with the link and the names', async () => {
    sendInvite.mockClear();
    const { token, email } = await invite();
    expect(sendInvite).toHaveBeenCalledTimes(1);
    expect(sendInvite).toHaveBeenCalledWith(email, expect.objectContaining({
      link: `http://192.168.1.20:5000/invite/${token}`,
      inviterName: 'Rana <b>Akbar</b> & Sons',
      parcelName: 'Access test plot',
      validDays: 7,
    }));
  });

  it('when the email cannot be sent, the invitation is withdrawn and the landowner is told', async () => {
    sendInvite.mockRejectedValueOnce(new Error('535 authentication failed'));
    const email = inviteEmail();
    const res = await as(owner).post('/api/v1/managers/invitations', { parcelId, email });
    expect(res.status).toBe(502);
    expect(res.body.message).toBe('The invitation email could not be sent. Check the address and try again.');
    expect(res.body.data).toBeUndefined(); // no token, no link

    const { rows } = await pool.query(
      'SELECT revoked_at FROM manager_invitations WHERE lower(email) = lower($1)', [email]);
    expect(rows).toHaveLength(1);
    expect(rows[0].revoked_at).not.toBeNull();
  });

  it('the email is the short note: who, which parcel, how to accept, the real expiry, the link', () => {
    const mail = buildManagerInviteEmail({
      to: 'bilal@example.test', link: 'http://192.168.1.20:5000/invite/abc',
      inviterName: 'Rana <b>Akbar</b>', parcelName: 'North & South', validDays: managerService.INVITE_TTL_DAYS,
    });
    expect(mail.subject).toBe('Rana <b>Akbar</b> has invited you to manage North & South on Cropsify');
    expect(mail.html).toContain('You have been invited to Cropsify');
    expect(mail.html).toContain('View invitation');
    expect(mail.html).toContain('expires in <strong>7 days</strong>');
    expect(mail.html).not.toMatch(/48 hours/);
    expect(mail.html).toContain('href="http://192.168.1.20:5000/invite/abc"');
    expect(mail.html).toContain('bilal@example.test');
    expect(mail.html).toContain('Rana &lt;b&gt;Akbar&lt;/b&gt;');
    expect(mail.html).not.toContain('<b>Akbar</b>');
    expect(mail.text).toContain('register as a Manager using this email address (bilal@example.test)');
    expect(mail.text).toContain('Invitation: http://192.168.1.20:5000/invite/abc');
  });

  it('the page shows the parcel: its boundary, location, area, budget and a map link', async () => {
    await pool.query(`UPDATE parcels SET location = 'Alipur, Islamabad' WHERE id = $1`, [parcelId]);
    const res = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email: inviteEmail(), budgetPkr: 150000 });
    const page = (await request(app).get(`/invite/${res.body.data.token}`)).text;

    expect(page).toContain('<b>Cropsify</b>');
    expect(page).toContain('aria-label="Parcel boundary"');
    expect(page).toMatch(/<path d="M[\d. L]+ Z"/); // the drawn polygon
    expect(page).toContain('Alipur, Islamabad');
    expect(page).toMatch(/\d+(\.\d+)? acres/);
    expect(page).toContain('PKR 150,000');
    expect(page).toContain(finance.currentSeason());
    expect(page).toContain('https://www.google.com/maps?q=33.6');
    expect(page).toContain('Rana &lt;b&gt;Akbar&lt;/b&gt; &amp; Sons'); // landowner, escaped
  });

  it('a page for a parcel with no budget says so rather than showing a number', async () => {
    const { token } = await invite();
    expect((await request(app).get(`/invite/${token}`)).text).toContain('Not set yet');
  });

  it('registering as a manager with the invited address links them — what the page promises', async () => {
    const { email } = await invite();
    const newcomer = await pool.query(
      `INSERT INTO users (full_name, email, password_hash, role, is_verified)
       VALUES ('Invited manager', $1, 'x', 'manager', TRUE) RETURNING id`, [email],
    );
    const claimed = await managerService.claimInvitationsForNewManager(newcomer.rows[0].id, email);
    expect(claimed).toHaveLength(1);
    await expect(access.assertParcelAccess(newcomer.rows[0].id, parcelId, 'read')).resolves.toBeTruthy();
    await pool.query('DELETE FROM users WHERE id = $1', [newcomer.rows[0].id]);
  });
});

// ---------------------------------------------------------------------------
describe('the parcel budget set while handing a parcel to a manager', () => {
  const finance = require('../src/modules/finance/finance.service');
  const budgetsOf = async () => (await pool.query(
    'SELECT season, amount_pkr FROM budgets WHERE parcel_id = $1 AND is_active', [parcelId])).rows;

  it('names the season on the server, by the Pakistani cropping calendar', () => {
    expect(finance.currentSeason(new Date('2026-10-12T12:00:00Z'))).toBe('Rabi 2026-27');
    expect(finance.currentSeason(new Date('2027-02-01T12:00:00Z'))).toBe('Rabi 2026-27');
    expect(finance.currentSeason(new Date('2027-05-01T12:00:00Z'))).toBe('Kharif 2027');
    // 1 October in Karachi is still 30 September in UTC.
    expect(finance.currentSeason(new Date('2026-09-30T20:00:00Z'))).toBe('Rabi 2026-27');
  });

  it('assigning with a budget opens one for the season, and the next assignment changes it', async () => {
    const res = await assign({ budgetPkr: 120000 });
    expect(res.status).toBe(201);
    expect(Number(res.body.data.budget.amount_pkr)).toBe(120000);
    expect(res.body.data.budget.season).toBe(finance.currentSeason());

    const again = await as(owner).post('/api/v1/managers/assignments',
      { parcelId, managerId: otherManager.id, budgetPkr: 90000, replace: true });
    expect(again.status).toBe(201);
    const rows = await budgetsOf();
    expect(rows).toHaveLength(1);
    expect(Number(rows[0].amount_pkr)).toBe(90000);
  });

  it('a refused assignment leaves the budget alone', async () => {
    await assign({ budgetPkr: 50000 });
    const dup = await assign({ budgetPkr: 999 });
    expect(dup.status).toBe(409);
    expect(Number((await budgetsOf())[0].amount_pkr)).toBe(50000);
  });

  it('rejects a budget that is not a positive amount, on the field', async () => {
    const res = await assign({ budgetPkr: 0 });
    expect(res.status).toBe(422);
    expect(res.body.errors.map((e) => e.field)).toContain('budgetPkr');
  });

  it('inviting with a budget and a phone stores both and sets the budget', async () => {
    sendInvite.mockClear();
    const email = `budget-${Date.now()}@example.test`;
    const res = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email, phone: '03001234567', budgetPkr: 75000 });
    expect(res.status).toBe(201);
    expect(res.body.data.invitation.phone).toBe('03001234567');
    expect(Number(res.body.data.budget.amount_pkr)).toBe(75000);
    expect(sendInvite).toHaveBeenCalledTimes(1);
  });

  it('an invitation whose email fails does not touch the budget', async () => {
    sendInvite.mockRejectedValueOnce(new Error('535 authentication failed'));
    const res = await as(owner).post('/api/v1/managers/invitations',
      { parcelId, email: `nobudget-${Date.now()}@example.test`, budgetPkr: 75000 });
    expect(res.status).toBe(502);
    expect(await budgetsOf()).toHaveLength(0);
  });
});
