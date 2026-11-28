const { query, transaction } = require('../../config/database');

const ASSIGNMENT_COLUMNS = `id, parcel_id, manager_id, assigned_by, permission_level,
       max_expense_amount, can_create_tasks, is_active, assigned_at, revoked_at`;

// ---------------------------------------------------------------------------
// Profiles
// ---------------------------------------------------------------------------

async function getProfile(userId) {
  const { rows } = await query(
    // assigned_parcels as in search(): the app replaces the search row with
    // this one, and a missing count read as "0 parcels in all".
    `SELECT u.id, u.full_name, u.email, u.phone, u.qualification, u.photo_id,
            mp.location, mp.years_experience, mp.specializations, mp.bio, mp.is_available,
            (SELECT COUNT(*)::int FROM parcel_managers pm
              WHERE pm.manager_id = u.id AND pm.is_active) AS assigned_parcels
     FROM users u
     LEFT JOIN manager_profiles mp ON mp.user_id = u.id
     WHERE u.id = $1 AND u.role = 'manager' AND u.is_active`,
    [userId],
  );
  return rows[0] || null;
}

async function upsertProfile(userId, { location, yearsExperience, specializations, bio, isAvailable }) {
  const { rows } = await query(
    `INSERT INTO manager_profiles (user_id, location, years_experience, specializations, bio, is_available)
     VALUES ($1,$2,$3,COALESCE($4::text[], '{}'),$5,COALESCE($6, TRUE))
     ON CONFLICT (user_id) DO UPDATE SET
       location         = COALESCE(EXCLUDED.location,         manager_profiles.location),
       years_experience = COALESCE(EXCLUDED.years_experience, manager_profiles.years_experience),
       specializations  = COALESCE($4::text[],                manager_profiles.specializations),
       bio              = COALESCE(EXCLUDED.bio,              manager_profiles.bio),
       is_available     = COALESCE($6,                        manager_profiles.is_available),
       updated_at       = NOW()
     RETURNING user_id, location, years_experience, specializations, bio, is_available`,
    [userId, location ?? null, yearsExperience ?? null, specializations ?? null, bio ?? null,
     isAvailable ?? null],
  );
  return rows[0];
}

/**
 * Managers a landowner could hire (FR4.1, FR4.2).
 *
 * The rating and parcel counts are correlated subqueries rather than joins with a
 * GROUP BY: there are two independent aggregates over different tables, and
 * joining both would multiply the rows before counting them.
 */
async function search({ q, location, crop, minRating, limit = 20, offset = 0 }) {
  const { rows } = await query(
    `SELECT u.id, u.full_name, u.phone, u.qualification, u.photo_id,
            mp.location, mp.years_experience, mp.specializations, mp.bio, mp.is_available,
            (SELECT ROUND(AVG(stars)::numeric, 1) FROM manager_ratings r WHERE r.manager_id = u.id)
              AS avg_rating,
            (SELECT COUNT(*)::int FROM manager_ratings r WHERE r.manager_id = u.id)
              AS rating_count,
            (SELECT COUNT(*)::int FROM parcel_managers pm
              WHERE pm.manager_id = u.id AND pm.is_active) AS assigned_parcels
     FROM users u
     LEFT JOIN manager_profiles mp ON mp.user_id = u.id
     WHERE u.role = 'manager' AND u.is_active AND u.is_verified
       -- One search box: name, region and speciality by substring; email and
       -- phone only when typed in full, so a few letters cannot be used to list
       -- other people's addresses.
       AND ($1::text IS NULL
            OR u.full_name ILIKE '%' || $1 || '%'
            OR mp.location ILIKE '%' || $1 || '%'
            OR EXISTS (SELECT 1 FROM unnest(COALESCE(mp.specializations, '{}')) s
                       WHERE s ILIKE '%' || $1 || '%')
            OR lower(u.email) = lower($1) OR u.phone = $1)
       AND ($2::text IS NULL OR mp.location  ILIKE '%' || $2 || '%')
       AND ($3::text IS NULL OR EXISTS (
             SELECT 1 FROM unnest(COALESCE(mp.specializations, '{}')) s
             WHERE s ILIKE '%' || $3 || '%'))
       AND ($4::numeric IS NULL OR COALESCE(
             (SELECT AVG(stars) FROM manager_ratings r WHERE r.manager_id = u.id), 0) >= $4)
     ORDER BY mp.is_available DESC NULLS LAST, avg_rating DESC NULLS LAST, u.full_name
     LIMIT $5 OFFSET $6`,
    [q ?? null, location ?? null, crop ?? null, minRating ?? null, limit, offset],
  );
  return rows;
}

// ---------------------------------------------------------------------------
// Assignments
// ---------------------------------------------------------------------------

async function findAssignment(parcelId, managerId) {
  const { rows } = await query(
    `SELECT ${ASSIGNMENT_COLUMNS} FROM parcel_managers
     WHERE parcel_id = $1 AND manager_id = $2 AND is_active`,
    [parcelId, managerId],
  );
  return rows[0] || null;
}

async function findAssignmentById(id) {
  const { rows } = await query(
    `SELECT ${ASSIGNMENT_COLUMNS} FROM parcel_managers WHERE id = $1`, [id],
  );
  return rows[0] || null;
}

/** The parcel's one live assignment, with the manager's name, or null. */
async function findActiveForParcel(parcelId, client = { query }) {
  const { rows } = await client.query(
    `SELECT pm.${ASSIGNMENT_COLUMNS.split(', ').join(', pm.')}, u.full_name AS manager_name
     FROM parcel_managers pm
     JOIN users u ON u.id = pm.manager_id
     WHERE pm.parcel_id = $1 AND pm.is_active`,
    [parcelId],
  );
  return rows[0] || null;
}

/**
 * Lock the parcel and read its manager. Every write that gives a parcel a
 * manager goes through this first, so two racing requests cannot both find the
 * parcel free; idx_parcel_managers_one_per_parcel is the backstop.
 */
async function lockParcelManager(client, parcelId) {
  await client.query('SELECT id FROM parcels WHERE id = $1 FOR UPDATE', [parcelId]);
  return findActiveForParcel(parcelId, client);
}

/** Invitations for a parcel that now has its manager can no longer be redeemed. */
async function closeOpenInvitations(client, parcelId) {
  await client.query(
    `UPDATE manager_invitations SET revoked_at = NOW()
     WHERE parcel_id = $1 AND accepted_at IS NULL AND revoked_at IS NULL`,
    [parcelId],
  );
}

/**
 * Give the parcel its manager, in one transaction.
 *
 * Resolves `{ assignment, replaced }`, or `{ held }` without writing anything
 * when the parcel already has a manager and `replace` was not asked for (or it
 * is this same manager). `replaced` is the closed assignment of the manager this
 * one took over from.
 *
 * Two hooks run inside the transaction, so a refusal rolls everything back:
 * `beforeReplace(client, held)` may throw to stop a replacement (an unpaid
 * salary), and `onCreated(client, assignment)` sets up what a new assignment
 * needs (its salary).
 */
async function assign({ parcelId, managerId, assignedBy, permissionLevel, maxExpenseAmount,
                        canCreateTasks, replace = false, beforeReplace, onCreated }) {
  return transaction(async (client) => {
    const held = await lockParcelManager(client, parcelId);
    if (held && (held.manager_id === managerId || !replace)) return { held };

    let replaced = null;
    if (held) {
      if (beforeReplace) await beforeReplace(client, held);
      const { rows } = await client.query(
        `UPDATE parcel_managers SET is_active = FALSE, revoked_at = NOW()
         WHERE id = $1 RETURNING ${ASSIGNMENT_COLUMNS}`,
        [held.id],
      );
      replaced = { ...rows[0], manager_name: held.manager_name };
    }

    const { rows } = await client.query(
      `INSERT INTO parcel_managers
         (parcel_id, manager_id, assigned_by, permission_level, max_expense_amount, can_create_tasks)
       VALUES ($1,$2,$3,COALESCE($4,'standard'),$5,COALESCE($6, TRUE))
       RETURNING ${ASSIGNMENT_COLUMNS}`,
      [parcelId, managerId, assignedBy, permissionLevel ?? null,
       maxExpenseAmount ?? null, canCreateTasks ?? null],
    );
    if (onCreated) await onCreated(client, rows[0]);
    await closeOpenInvitations(client, parcelId);
    return { assignment: rows[0], replaced };
  });
}

async function updateAssignment(id, { permissionLevel, maxExpenseAmount, canCreateTasks }) {
  const { rows } = await query(
    `UPDATE parcel_managers SET
       permission_level   = COALESCE($2, permission_level),
       -- A ceiling is cleared by sending null explicitly, which COALESCE cannot
       -- express, so a separate flag says "the caller meant to change this".
       max_expense_amount = CASE WHEN $4 THEN $3 ELSE max_expense_amount END,
       can_create_tasks   = COALESCE($5, can_create_tasks)
     WHERE id = $1 AND is_active
     RETURNING ${ASSIGNMENT_COLUMNS}`,
    [id, permissionLevel ?? null, maxExpenseAmount ?? null,
     maxExpenseAmount !== undefined, canCreateTasks ?? null],
  );
  return rows[0] || null;
}

/** Soft close: who was responsible when a task was approved must stay answerable. */
async function revokeAssignment(id) {
  const { rows } = await query(
    `UPDATE parcel_managers SET is_active = FALSE, revoked_at = NOW()
     WHERE id = $1 AND is_active
     RETURNING ${ASSIGNMENT_COLUMNS}`,
    [id],
  );
  return rows[0] || null;
}

async function listAssignmentsForParcel(parcelId) {
  const { rows } = await query(
    `SELECT pm.${ASSIGNMENT_COLUMNS.split(', ').join(', pm.')},
            u.full_name, u.email, u.phone, u.qualification, u.photo_id,
            mp.location, mp.years_experience
     FROM parcel_managers pm
     JOIN users u ON u.id = pm.manager_id
     LEFT JOIN manager_profiles mp ON mp.user_id = u.id
     WHERE pm.parcel_id = $1 AND pm.is_active
     ORDER BY pm.assigned_at DESC`,
    [parcelId],
  );
  return rows;
}

/** The manager's own view: parcels they have been given. */
async function listParcelsForManager(managerId) {
  const { rows } = await query(
    `SELECT p.id, p.name, p.location, p.area_acres, p.soil_type, p.active_crop, p.ndvi_score,
            p.coordinates,
            pm.permission_level, pm.max_expense_amount, pm.can_create_tasks, pm.assigned_at,
            o.full_name AS owner_name
     FROM parcel_managers pm
     JOIN parcels p ON p.id = pm.parcel_id AND p.is_active
     JOIN users o   ON o.id = p.owner_id
     WHERE pm.manager_id = $1 AND pm.is_active
     ORDER BY pm.assigned_at DESC`,
    [managerId],
  );
  return rows;
}

// ---------------------------------------------------------------------------
// Invitations
// ---------------------------------------------------------------------------

async function createInvitation({ landownerId, parcelId, email, phone, tokenHash,
                                  permissionLevel, maxExpenseAmount, canCreateTasks, expiresAt,
                                  monthlySalaryPkr }) {
  const { rows } = await query(
    `INSERT INTO manager_invitations
       (landowner_id, parcel_id, email, phone, token_hash,
        permission_level, max_expense_amount, can_create_tasks, expires_at, monthly_salary_pkr)
     VALUES ($1,$2,$3,$4,$5,COALESCE($6,'standard'),$7,COALESCE($8, TRUE),$9,$10)
     RETURNING id, landowner_id, parcel_id, email, phone, permission_level,
               max_expense_amount, can_create_tasks, expires_at, monthly_salary_pkr, created_at`,
    [landownerId, parcelId, email ?? null, phone ?? null, tokenHash,
     permissionLevel ?? null, maxExpenseAmount ?? null, canCreateTasks ?? null, expiresAt,
     monthlySalaryPkr ?? null],
  );
  return rows[0];
}

async function findInvitationByTokenHash(tokenHash) {
  const { rows } = await query(
    `SELECT * FROM manager_invitations WHERE token_hash = $1`, [tokenHash],
  );
  return rows[0] || null;
}

/**
 * An active account already using this email or phone, and which of the two
 * matched. Email wins when both are given and both match.
 */
async function findAccountByContact({ email, phone }) {
  if (!email && !phone) return null;
  const { rows } = await query(
    `SELECT id, role,
            CASE WHEN $1::text IS NOT NULL AND lower(email) = lower($1) THEN 'email' ELSE 'phone' END
              AS matched
     FROM users
     WHERE is_active
       AND (($1::text IS NOT NULL AND lower(email) = lower($1))
            OR ($2::text IS NOT NULL AND phone = $2))
     ORDER BY (lower(email) = lower($1)) DESC NULLS LAST
     LIMIT 1`,
    [email || null, phone || null],
  );
  return rows[0] || null;
}

/** Who is inviting, and to which parcel — the names the invitation email shows. */
async function inviteContext(landownerId, parcelId) {
  const { rows } = await query(
    `SELECT u.full_name AS landowner_name, p.name AS parcel_name
     FROM users u, parcels p WHERE u.id = $1 AND p.id = $2`,
    [landownerId, parcelId],
  );
  return rows[0] || null;
}

/**
 * What the public invitation page may show to whoever holds the link: the
 * names, the invited address and the invitation's state. Nothing else — the
 * page needs no login, so the token is the only credential.
 */
async function invitationPreview(tokenHash) {
  const { rows } = await query(
    `SELECT i.email, i.expires_at, i.accepted_at, i.revoked_at, i.parcel_id,
            u.full_name AS landowner_name, p.name AS parcel_name,
            p.location AS parcel_location, p.area_acres,
            ST_AsGeoJSON(p.boundary, 6) AS boundary_geojson,
            ST_Y(ST_Centroid(p.boundary)) AS centroid_lat,
            ST_X(ST_Centroid(p.boundary)) AS centroid_lng
     FROM manager_invitations i
     JOIN users u   ON u.id = i.landowner_id
     JOIN parcels p ON p.id = i.parcel_id
     WHERE i.token_hash = $1`,
    [tokenHash],
  );
  return rows[0] || null;
}

/** Live invitations sent to an address — used when that person finishes registering. */
async function findOpenInvitationsForEmail(email) {
  const { rows } = await query(
    `SELECT * FROM manager_invitations
     WHERE lower(email) = lower($1)
       AND accepted_at IS NULL AND revoked_at IS NULL AND expires_at > NOW()`,
    [email],
  );
  return rows;
}

async function listInvitations(landownerId) {
  const { rows } = await query(
    `SELECT i.id, i.parcel_id, i.email, i.phone, i.permission_level, i.expires_at,
            i.accepted_at, i.revoked_at, i.created_at, p.name AS parcel_name
     FROM manager_invitations i
     JOIN parcels p ON p.id = i.parcel_id
     WHERE i.landowner_id = $1
     ORDER BY i.created_at DESC`,
    [landownerId],
  );
  return rows;
}

async function revokeInvitation(id, landownerId) {
  const { rows } = await query(
    `UPDATE manager_invitations SET revoked_at = NOW()
     WHERE id = $1 AND landowner_id = $2 AND accepted_at IS NULL AND revoked_at IS NULL
     RETURNING id`,
    [id, landownerId],
  );
  return rows[0] || null;
}

/**
 * Accept an invitation and create the assignment in one transaction. Either the
 * manager gets access and the invite is closed, or neither happens — a consumed
 * invite that granted nothing would leave the manager permanently locked out.
 *
 * Resolves `{ assignment }`; `{ held }` without consuming the invitation when the
 * parcel has meanwhile been given to another manager; null when the invitation
 * was already used, revoked or expired.
 */
async function acceptInvitation(invitation, managerId, { onCreated } = {}) {
  return transaction(async (client) => {
    const held = await lockParcelManager(client, invitation.parcel_id);
    if (held && held.manager_id !== managerId) return { held };

    const { rows: claimed } = await client.query(
      `UPDATE manager_invitations SET accepted_at = NOW(), accepted_by = $2
       WHERE id = $1 AND accepted_at IS NULL AND revoked_at IS NULL AND expires_at > NOW()
       RETURNING id`,
      [invitation.id, managerId],
    );
    // Lost the race, or it expired between the read and the write.
    if (!claimed[0]) return null;
    // Already this parcel's manager: the invite is consumed, and the existing
    // assignment is the right answer.
    if (held) return { assignment: held };

    const { rows } = await client.query(
      `INSERT INTO parcel_managers
         (parcel_id, manager_id, assigned_by, permission_level, max_expense_amount, can_create_tasks)
       VALUES ($1,$2,$3,$4,$5,$6)
       RETURNING ${ASSIGNMENT_COLUMNS}`,
      [invitation.parcel_id, managerId, invitation.landowner_id, invitation.permission_level,
       invitation.max_expense_amount, invitation.can_create_tasks],
    );
    if (onCreated) await onCreated(client, rows[0]);
    // Anyone else invited to this parcel has missed it.
    await closeOpenInvitations(client, invitation.parcel_id);
    return { assignment: rows[0] };
  });
}

// ---------------------------------------------------------------------------
// Ratings
// ---------------------------------------------------------------------------

async function upsertRating({ managerId, landownerId, parcelId, month, stars, note }) {
  const { rows } = await query(
    `INSERT INTO manager_ratings (manager_id, landowner_id, parcel_id, month, stars, note)
     VALUES ($1,$2,$3,date_trunc('month', $4::date),$5,$6)
     ON CONFLICT (manager_id, landowner_id, parcel_id, month)
       DO UPDATE SET stars = EXCLUDED.stars, note = EXCLUDED.note, updated_at = NOW()
     RETURNING id, manager_id, landowner_id, parcel_id, month, stars, note, created_at, updated_at`,
    [managerId, landownerId, parcelId, month, stars, note ?? null],
  );
  return rows[0];
}

async function listRatings(managerId, { parcelId } = {}) {
  const { rows } = await query(
    // The stars stand; a note a moderator hid is withheld (FE-2).
    `SELECT id, manager_id, landowner_id, parcel_id, month, stars,
            CASE WHEN hidden_at IS NULL THEN note END AS note, hidden_at, created_at
     FROM manager_ratings
     WHERE manager_id = $1 AND ($2::uuid IS NULL OR parcel_id = $2)
     ORDER BY month DESC`,
    [managerId, parcelId ?? null],
  );
  return rows;
}

async function ratingSummary(managerId, { parcelId } = {}) {
  const { rows } = await query(
    `SELECT ROUND(AVG(stars)::numeric, 2) AS avg_stars, COUNT(*)::int AS count
     FROM manager_ratings
     WHERE manager_id = $1 AND ($2::uuid IS NULL OR parcel_id = $2)`,
    [managerId, parcelId ?? null],
  );
  return { avgStars: rows[0].avg_stars === null ? null : Number(rows[0].avg_stars),
           count: rows[0].count };
}

module.exports = {
  getProfile, upsertProfile, search,
  findAssignment, findAssignmentById, findActiveForParcel, assign, updateAssignment, revokeAssignment,
  listAssignmentsForParcel, listParcelsForManager,
  createInvitation, findInvitationByTokenHash, findOpenInvitationsForEmail,
  inviteContext, invitationPreview, findAccountByContact,
  listInvitations, revokeInvitation, acceptInvitation,
  upsertRating, listRatings, ratingSummary,
};
