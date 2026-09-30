const { query, transaction } = require('../../config/database');

const ASSIGNMENT_COLUMNS = `id, parcel_id, manager_id, assigned_by, permission_level,
       max_expense_amount, can_create_tasks, is_active, assigned_at, revoked_at`;

// ---------------------------------------------------------------------------
// Profiles
// ---------------------------------------------------------------------------

async function getProfile(userId) {
  const { rows } = await query(
    `SELECT u.id, u.full_name, u.email, u.phone,
            mp.location, mp.years_experience, mp.specializations, mp.bio, mp.is_available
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
    `SELECT u.id, u.full_name, u.phone,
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
       AND ($1::text IS NULL OR u.full_name ILIKE '%' || $1 || '%')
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

async function assign({ parcelId, managerId, assignedBy, permissionLevel, maxExpenseAmount, canCreateTasks }) {
  const { rows } = await query(
    `INSERT INTO parcel_managers
       (parcel_id, manager_id, assigned_by, permission_level, max_expense_amount, can_create_tasks)
     VALUES ($1,$2,$3,COALESCE($4,'standard'),$5,COALESCE($6, TRUE))
     RETURNING ${ASSIGNMENT_COLUMNS}`,
    [parcelId, managerId, assignedBy, permissionLevel ?? null,
     maxExpenseAmount ?? null, canCreateTasks ?? null],
  );
  return rows[0];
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
            u.full_name, u.email, u.phone, mp.location, mp.years_experience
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
                                  permissionLevel, maxExpenseAmount, canCreateTasks, expiresAt }) {
  const { rows } = await query(
    `INSERT INTO manager_invitations
       (landowner_id, parcel_id, email, phone, token_hash,
        permission_level, max_expense_amount, can_create_tasks, expires_at)
     VALUES ($1,$2,$3,$4,$5,COALESCE($6,'standard'),$7,COALESCE($8, TRUE),$9)
     RETURNING id, landowner_id, parcel_id, email, phone, permission_level,
               max_expense_amount, can_create_tasks, expires_at, created_at`,
    [landownerId, parcelId, email ?? null, phone ?? null, tokenHash,
     permissionLevel ?? null, maxExpenseAmount ?? null, canCreateTasks ?? null, expiresAt],
  );
  return rows[0];
}

async function findInvitationByTokenHash(tokenHash) {
  const { rows } = await query(
    `SELECT * FROM manager_invitations WHERE token_hash = $1`, [tokenHash],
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
 */
async function acceptInvitation(invitation, managerId) {
  return transaction(async (client) => {
    const { rows: claimed } = await client.query(
      `UPDATE manager_invitations SET accepted_at = NOW(), accepted_by = $2
       WHERE id = $1 AND accepted_at IS NULL AND revoked_at IS NULL AND expires_at > NOW()
       RETURNING id`,
      [invitation.id, managerId],
    );
    // Lost the race, or it expired between the read and the write.
    if (!claimed[0]) return null;

    const { rows } = await client.query(
      `INSERT INTO parcel_managers
         (parcel_id, manager_id, assigned_by, permission_level, max_expense_amount, can_create_tasks)
       VALUES ($1,$2,$3,$4,$5,$6)
       ON CONFLICT (parcel_id, manager_id) WHERE is_active DO NOTHING
       RETURNING ${ASSIGNMENT_COLUMNS}`,
      [invitation.parcel_id, managerId, invitation.landowner_id, invitation.permission_level,
       invitation.max_expense_amount, invitation.can_create_tasks],
    );
    // DO NOTHING means they were already assigned — the invite is still consumed,
    // and the existing assignment is the right answer.
    return rows[0] || findAssignment(invitation.parcel_id, managerId);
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
    `SELECT id, manager_id, landowner_id, parcel_id, month, stars, note, created_at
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
  findAssignment, findAssignmentById, assign, updateAssignment, revokeAssignment,
  listAssignmentsForParcel, listParcelsForManager,
  createInvitation, findInvitationByTokenHash, findOpenInvitationsForEmail,
  listInvitations, revokeInvitation, acceptInvitation,
  upsertRating, listRatings, ratingSummary,
};
