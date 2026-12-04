const { query } = require('../../config/database');

/** Every action the table accepts — mirrors admin_audit_log_action_check (migrations 039, 045–048, 061, 062, 067). */
const ACTIONS = [
  'user.deactivate', 'user.activate', 'user.recovery', 'plan.grant', 'plan.revoke', 'salary_scale.publish',
  'moderation.dismiss', 'moderation.warn', 'moderation.hide', 'moderation.uphold', 'moderation.overturn',
  'setting.update', 'announcement.publish', 'announcement.end',
  'export.download', 'report_schedule.create', 'report_schedule.disable',
  'payout.retry', 'payout.manual', 'payout.resolve', 'payout.email',
];

/**
 * NFR-S5: the admin audit trail. Insert-only — the table's trigger refuses
 * UPDATE and DELETE, so there is deliberately nothing here that would try.
 *
 * `client` lets a caller write the entry inside its own transaction, so the
 * action and its record commit or fail together.
 */
async function insert(client, { adminId, adminEmail, action, targetType, targetId, reason, detail }) {
  const run = client ? client.query.bind(client) : query;
  const { rows } = await run(
    `INSERT INTO admin_audit_log
       (admin_id, admin_email, action, target_type, target_id, reason, detail)
     VALUES ($1,$2,$3,$4,$5,$6,$7)
     RETURNING id, admin_id, admin_email, action, target_type, target_id, reason, detail, created_at`,
    [adminId, adminEmail || null, action, targetType, targetId || null, reason || null,
      detail ? JSON.stringify(detail) : null],
  );
  return rows[0];
}

async function list({ action = '', targetId = '', limit = 50, offset = 0 }) {
  const conditions = ['1=1'];
  const params = [];
  if (action) {
    params.push(action);
    conditions.push(`a.action = $${params.length}`);
  }
  if (targetId) {
    params.push(targetId);
    conditions.push(`a.target_id = $${params.length}`);
  }
  const where = conditions.join(' AND ');

  const countRes = await query(`SELECT COUNT(*) FROM admin_audit_log a WHERE ${where}`, params);
  const total = parseInt(countRes.rows[0].count, 10);

  params.push(limit, offset);
  const { rows } = await query(
    `SELECT a.id, a.admin_id, a.admin_email, a.action, a.target_type, a.target_id,
            a.reason, a.detail, a.created_at,
            -- The target's current name, when it is a user who still exists.
            u.full_name AS target_name, u.email AS target_email
     FROM admin_audit_log a
     LEFT JOIN users u ON a.target_type = 'user' AND u.id = a.target_id
     WHERE ${where}
     ORDER BY a.created_at DESC, a.id DESC
     LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  return { entries: rows, total };
}

/** The reason behind a user's current status, for the user detail panel. */
async function latestStatusChange(userId) {
  const { rows } = await query(
    `SELECT action, reason, created_at, admin_email
     FROM admin_audit_log
     WHERE target_id = $1 AND action IN ('user.deactivate','user.activate')
     ORDER BY created_at DESC, id DESC
     LIMIT 1`,
    [userId],
  );
  return rows[0] || null;
}

module.exports = { ACTIONS, insert, list, latestStatusChange };
