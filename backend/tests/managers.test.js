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

    // A different manager sees none of it.
    expect((await as(otherManager).get('/api/v1/managers/me/parcels')).body.data.parcels)
      .toHaveLength(0);
  });

  it('requires a token', async () => {
    expect((await request(app).get('/api/v1/managers/search')).status).toBe(401);
  });
});
