const { query, transaction } = require('../../config/database');

const SUB_COLS = `user_id, plan, paid_until, granted_by_admin,
                  reminded_for, expired_notified_for, created_at, updated_at`;
const PAY_COLS = `id, user_id, txn_ref_no, provider_ref, amount_pkr, status, response_code, response_message,
                  paid_until_after, created_at, completed_at`;

async function find(userId) {
  const { rows } = await query(`SELECT ${SUB_COLS} FROM subscriptions WHERE user_id = $1`, [userId]);
  return rows[0] || null;
}

async function setGrant(userId, granted) {
  const { rows } = await query(
    `INSERT INTO subscriptions (user_id, granted_by_admin)
     VALUES ($1, $2)
     ON CONFLICT (user_id) DO UPDATE SET granted_by_admin = EXCLUDED.granted_by_admin, updated_at = NOW()
     RETURNING ${SUB_COLS}`,
    [userId, granted],
  );
  return rows[0];
}

// ── Payments ─────────────────────────────────────────────────────────────────

async function createPayment({ userId, txnRefNo, amountPkr }) {
  const { rows } = await query(
    `INSERT INTO payments (user_id, txn_ref_no, amount_pkr)
     VALUES ($1, $2, $3)
     RETURNING ${PAY_COLS}`,
    [userId, txnRefNo, amountPkr],
  );
  return rows[0];
}

/** Safepay's tracker for the payment, once it has given one. */
async function setProviderRef(txnRefNo, providerRef) {
  const { rows } = await query(
    `UPDATE payments SET provider_ref = $2 WHERE txn_ref_no = $1 RETURNING ${PAY_COLS}`,
    [txnRefNo, providerRef],
  );
  return rows[0] || null;
}

async function findPayment(txnRefNo) {
  const { rows } = await query(`SELECT ${PAY_COLS} FROM payments WHERE txn_ref_no = $1`, [txnRefNo]);
  return rows[0] || null;
}

async function findByProviderRef(providerRef) {
  const { rows } = await query(`SELECT ${PAY_COLS} FROM payments WHERE provider_ref = $1`, [providerRef]);
  return rows[0] || null;
}

/** The newest payment still waiting for Safepay's answer. */
async function latestPending(userId) {
  const { rows } = await query(
    `SELECT ${PAY_COLS} FROM payments
      WHERE user_id = $1 AND status = 'pending'
      ORDER BY created_at DESC LIMIT 1`,
    [userId],
  );
  return rows[0] || null;
}

/** Pending payments at least `seconds` old — for the job to ask Safepay about. */
async function stalePending(seconds, userIds = null) {
  const { rows } = await query(
    `SELECT ${PAY_COLS} FROM payments
      WHERE status = 'pending' AND created_at <= NOW() - make_interval(secs => $1)
        AND ($2::uuid[] IS NULL OR user_id = ANY($2))
      ORDER BY created_at
      LIMIT 100`,
    [seconds, userIds],
  );
  return rows;
}

/**
 * Record Safepay's answer for a payment.
 *
 * 'paid' turns a pending row paid and moves Pro on by `days` — from the current
 * end date if Pro is still running, from now if not — in one transaction. The
 * row only changes while it is pending, so a payment settled twice (the app's
 * refresh racing the job) moves Pro once. Returns the subscription row when
 * this call is the one that settled it as paid, otherwise null.
 */
async function settlePayment(txnRefNo, result, days) {
  return transaction(async (client) => {
    if (result.status === 'paid') {
      const paid = await client.query(
        `UPDATE payments
            SET status = 'paid', response_code = $2, response_message = $3, completed_at = NOW()
          WHERE txn_ref_no = $1 AND status = 'pending'
          RETURNING user_id`,
        [txnRefNo, result.code, result.message],
      );
      if (!paid.rows[0]) return null;
      const userId = paid.rows[0].user_id;
      const sub = await client.query(
        `INSERT INTO subscriptions (user_id, plan, paid_until)
         VALUES ($1, 'pro', NOW() + make_interval(days => $2))
         ON CONFLICT (user_id) DO UPDATE SET
           plan       = 'pro',
           paid_until = GREATEST(COALESCE(subscriptions.paid_until, NOW()), NOW()) + make_interval(days => $2),
           updated_at = NOW()
         RETURNING ${SUB_COLS}`,
        [userId, days],
      );
      await client.query(
        'UPDATE payments SET paid_until_after = $2 WHERE txn_ref_no = $1',
        [txnRefNo, sub.rows[0].paid_until],
      );
      return sub.rows[0];
    }

    if (result.status === 'failed') {
      await client.query(
        `UPDATE payments
            SET status = 'failed', response_code = $2, response_message = $3, completed_at = NOW()
          WHERE txn_ref_no = $1 AND status = 'pending'`,
        [txnRefNo, result.code, result.message],
      );
      return null;
    }

    // Still pending: keep Safepay's latest word for the record.
    await client.query(
      `UPDATE payments
          SET response_code = COALESCE($2, response_code), response_message = COALESCE($3, response_message)
        WHERE txn_ref_no = $1 AND status = 'pending'`,
      [txnRefNo, result.code, result.message],
    );
    return null;
  });
}

// ── Renewal reminders ────────────────────────────────────────────────────────
//
// Each claims its rows in the same statement that finds them (reminded_for is
// set to the end date it was sent for), so two overlapping job runs cannot both
// notify, and a renewal — a new end date — earns a fresh reminder.

/** Paid Pro ending within `days`, not yet reminded for this end date. */
async function claimExpiring(days, userIds = null) {
  const { rows } = await query(
    `UPDATE subscriptions SET reminded_for = paid_until
      WHERE NOT granted_by_admin
        AND paid_until > NOW() AND paid_until <= NOW() + make_interval(days => $1)
        AND reminded_for IS DISTINCT FROM paid_until
        AND ($2::uuid[] IS NULL OR user_id = ANY($2))
      RETURNING user_id, paid_until`,
    [days, userIds],
  );
  return rows;
}

/** Paid Pro that ended in the last week, not yet told. Older lapses stay quiet. */
async function claimExpired(userIds = null) {
  const { rows } = await query(
    `UPDATE subscriptions SET expired_notified_for = paid_until
      WHERE NOT granted_by_admin
        AND paid_until <= NOW() AND paid_until > NOW() - INTERVAL '7 days'
        AND expired_notified_for IS DISTINCT FROM paid_until
        AND ($1::uuid[] IS NULL OR user_id = ANY($1))
      RETURNING user_id, paid_until`,
    [userIds],
  );
  return rows;
}

// ── Limits ───────────────────────────────────────────────────────────────────

/**
 * What the owner is using against their limits. A manager counts once however
 * many parcels they hold; an invitation still waiting to be accepted counts too,
 * since accepting it adds a manager without asking the plan again.
 */
async function usage(ownerId) {
  const { rows } = await query(
    `SELECT
       (SELECT COUNT(*)::int FROM parcels WHERE owner_id = $1 AND is_active) AS parcels,
       (SELECT COUNT(DISTINCT pm.manager_id)::int
          FROM parcel_managers pm JOIN parcels p ON p.id = pm.parcel_id
         WHERE p.owner_id = $1 AND p.is_active AND pm.is_active) AS managers,
       (SELECT COUNT(*)::int FROM manager_invitations
         WHERE landowner_id = $1 AND accepted_at IS NULL AND revoked_at IS NULL
           AND expires_at > NOW()) AS pending_invites`,
    [ownerId],
  );
  const r = rows[0];
  return { parcels: r.parcels, managers: r.managers + r.pending_invites };
}

/** Whether this manager already works on one of the owner's parcels. */
async function managesForOwner(ownerId, managerId) {
  const { rows } = await query(
    `SELECT 1 FROM parcel_managers pm JOIN parcels p ON p.id = pm.parcel_id
      WHERE p.owner_id = $1 AND p.is_active AND pm.is_active AND pm.manager_id = $2 LIMIT 1`,
    [ownerId, managerId],
  );
  return rows.length > 0;
}

async function findUser(userId) {
  const { rows } = await query(
    'SELECT id, full_name, email, role, is_active FROM users WHERE id = $1',
    [userId],
  );
  return rows[0] || null;
}

module.exports = {
  find,
  setGrant,
  createPayment,
  setProviderRef,
  findPayment,
  findByProviderRef,
  latestPending,
  stalePending,
  settlePayment,
  claimExpiring,
  claimExpired,
  usage,
  managesForOwner,
  findUser,
};
