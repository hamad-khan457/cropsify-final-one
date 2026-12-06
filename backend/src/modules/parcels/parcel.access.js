/**
 * Who may touch a parcel, and to what extent.
 *
 * Every module that hangs off a parcel — tasks, expenses, attendance, messages,
 * weather, satellite — asks this instead of writing its own check. One place to
 * read, one place to get right, and NFR-S4 (role isolation enforced at the API)
 * holds by construction rather than by everyone remembering.
 *
 * Two people can reach a parcel: the landowner who owns it, and a manager with a
 * live row in parcel_managers. A worker reaches tasks, never the parcel itself.
 *
 * Anything the caller may not see is 404, never 403. A 403 confirms the parcel
 * exists and belongs to someone, which is more than a stranger should learn.
 */
const { query } = require('../../config/database');

/** What each permission level allows. Ordered: each level includes the ones before it. */
const CAPABILITIES = {
  view_only: ['read'],
  standard:  ['read', 'write'],
  full:      ['read', 'write', 'manage'],
};

function notFound() {
  return Object.assign(new Error('Parcel not found'), { statusCode: 404 });
}

/**
 * Resolve the caller's relationship to a parcel.
 *
 * @returns {Promise<null|{
 *   parcelId: string, ownerId: string, isOwner: boolean,
 *   permissionLevel: 'owner'|'view_only'|'standard'|'full',
 *   maxExpenseAmount: number|null, canCreateTasks: boolean,
 *   can: (capability: string) => boolean
 * }>} null when the parcel does not exist or the caller has no relationship to it
 */
async function resolveAccess(userId, parcelId) {
  const { rows } = await query(
    `SELECT p.owner_id,
            pm.permission_level,
            pm.max_expense_amount,
            pm.can_create_tasks
     FROM parcels p
     LEFT JOIN parcel_managers pm
       ON pm.parcel_id = p.id AND pm.manager_id = $2 AND pm.is_active
     WHERE p.id = $1 AND p.is_active`,
    [parcelId, userId],
  );

  const row = rows[0];
  if (!row) return null;

  if (row.owner_id === userId) {
    return {
      parcelId,
      ownerId: row.owner_id,
      isOwner: true,
      permissionLevel: 'owner',
      // The owner is not bound by a manager's spending ceiling.
      maxExpenseAmount: null,
      canCreateTasks: true,
      can: () => true,
    };
  }

  // No assignment row means no relationship — indistinguishable from "no parcel".
  if (!row.permission_level) return null;

  const allowed = CAPABILITIES[row.permission_level] || [];
  return {
    parcelId,
    ownerId: row.owner_id,
    isOwner: false,
    permissionLevel: row.permission_level,
    maxExpenseAmount: row.max_expense_amount === null ? null : Number(row.max_expense_amount),
    canCreateTasks: row.can_create_tasks,
    can: (capability) => allowed.includes(capability),
  };
}

/**
 * Resolve access and throw unless the caller has `capability`.
 *
 * Callers get the access context back, so a route that needs the manager's
 * expense ceiling or task permission does not go to the database a second time.
 *
 * @param {'read'|'write'|'manage'|'owner'} capability
 *        'owner' is the strictest: only the landowner, used for things a manager
 *        must never do — approving their own expense, assigning another manager.
 */
async function assertParcelAccess(userId, parcelId, capability = 'read') {
  const access = await resolveAccess(userId, parcelId);
  if (!access) throw notFound();

  if (capability === 'owner') {
    if (!access.isOwner) {
      throw Object.assign(new Error('Only the landowner can do that'), { statusCode: 403 });
    }
    return access;
  }

  if (!access.can(capability)) {
    // The caller can see the parcel, so hiding it would be theatre — this is a
    // genuine permission-level refusal and says so.
    throw Object.assign(
      new Error(`Your access to this parcel is ${access.permissionLevel.replace('_', ' ')}`),
      { statusCode: 403 },
    );
  }
  return access;
}

/** Parcel ids a user can read, for list endpoints that span parcels. */
async function accessibleParcelIds(userId) {
  const { rows } = await query(
    `SELECT p.id
     FROM parcels p
     WHERE p.is_active AND (
       p.owner_id = $1
       OR EXISTS (SELECT 1 FROM parcel_managers pm
                  WHERE pm.parcel_id = p.id AND pm.manager_id = $1 AND pm.is_active)
     )`,
    [userId],
  );
  return rows.map((r) => r.id);
}

/** Name and location of every parcel a user can read — the assistant checks a named land against them. */
async function accessibleParcelNames(userId) {
  const { rows } = await query(
    `SELECT p.id, p.name, p.location
     FROM parcels p
     WHERE p.is_active AND (
       p.owner_id = $1
       OR EXISTS (SELECT 1 FROM parcel_managers pm
                  WHERE pm.parcel_id = p.id AND pm.manager_id = $1 AND pm.is_active)
     )
     ORDER BY p.name`,
    [userId],
  );
  return rows;
}

/** Parcel ids a user owns — for reports only the landowner may take away. */
async function ownedParcelIds(userId) {
  const { rows } = await query(
    'SELECT id FROM parcels WHERE owner_id = $1 AND is_active',
    [userId],
  );
  return rows.map((r) => r.id);
}

/** Active managers on a parcel — who to notify when something happens to it. */
async function managersOfParcel(parcelId) {
  const { rows } = await query(
    `SELECT manager_id FROM parcel_managers WHERE parcel_id = $1 AND is_active`,
    [parcelId],
  );
  return rows.map((r) => r.manager_id);
}

module.exports = {
  resolveAccess,
  assertParcelAccess,
  accessibleParcelIds,
  accessibleParcelNames,
  ownedParcelIds,
  managersOfParcel,
  CAPABILITIES,
};
