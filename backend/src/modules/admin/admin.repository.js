const { query } = require('../../config/database');
const { cnicHash, withPlainCnic } = require('../../utils/pii.utils');

async function listUsers({ search = '', role = '', status = '', limit = 20, offset = 0 }) {
  const conditions = ['1=1'];
  const params = [];

  if (search) {
    params.push(`%${search}%`);
    const like = params.length;
    // CNIC is encrypted (NFR-S3), so it matches whole, through its lookup hash:
    // all 13 digits, with or without dashes. Name and email still match in part.
    params.push(cnicHash(search));
    conditions.push(`(u.full_name ILIKE $${like} OR u.email ILIKE $${like} OR u.cnic_hash = $${params.length})`);
  }
  if (role) {
    params.push(role);
    conditions.push(`u.role = $${params.length}`);
  }
  if (status === 'active')   conditions.push('u.is_active = TRUE');
  if (status === 'inactive') conditions.push('u.is_active = FALSE');
  if (status === 'unverified') conditions.push('u.is_verified = FALSE');

  const where = conditions.join(' AND ');

  const countRes = await query(`SELECT COUNT(*) FROM users u WHERE ${where}`, params);
  const total = parseInt(countRes.rows[0].count, 10);

  params.push(limit, offset);
  const { rows } = await query(
    `SELECT u.id, u.full_name, u.email, u.phone, u.cnic, u.role,
            u.is_verified, u.is_active, u.failed_attempts, u.locked_until, u.created_at,
            -- Billing & plan (billing/plans.js): only landowners have one.
            CASE WHEN u.role <> 'landowner' THEN NULL
                 WHEN s.granted_by_admin OR s.paid_until > NOW() THEN 'pro'
                 ELSE 'free' END AS plan,
            COALESCE(s.granted_by_admin, FALSE) AS pro_granted
     FROM users u
     LEFT JOIN subscriptions s ON s.user_id = u.id
     WHERE ${where}
     ORDER BY u.created_at DESC
     LIMIT $${params.length - 1} OFFSET $${params.length}`,
    params,
  );
  return { users: rows.map(withPlainCnic), total };
}

async function getUserById(id) {
  const { rows } = await query(
    `SELECT u.id, u.full_name, u.email, u.phone, u.cnic, u.role,
            u.is_verified, u.is_active, u.failed_attempts, u.locked_until, u.created_at,
            np.push_alerts, np.email_digest, np.sms_alerts,
            np.quiet_hours_start, np.quiet_hours_end,
            CASE WHEN u.role <> 'landowner' THEN NULL
                 WHEN s.granted_by_admin OR s.paid_until > NOW() THEN 'pro'
                 ELSE 'free' END AS plan,
            COALESCE(s.granted_by_admin, FALSE) AS pro_granted
     FROM users u
     LEFT JOIN subscriptions s ON s.user_id = u.id
     LEFT JOIN notification_preferences np ON np.user_id = u.id
     WHERE u.id = $1`,
    [id],
  );
  return withPlainCnic(rows[0]) || null;
}

async function setUserStatus(id, isActive, client = null) {
  const run = client ? client.query.bind(client) : query;
  const { rows } = await run(
    `UPDATE users SET is_active = $2, updated_at = NOW()
     WHERE id = $1
     RETURNING id, full_name, email, role, is_active, is_verified, created_at`,
    [id, isActive],
  );
  return rows[0] || null;
}

async function getStats() {
  const { rows } = await query(`
    SELECT
      COUNT(*)                                       AS total,
      COUNT(*) FILTER (WHERE is_active = TRUE)      AS active,
      COUNT(*) FILTER (WHERE is_active = FALSE)     AS inactive,
      COUNT(*) FILTER (WHERE is_verified = FALSE)   AS unverified,
      COUNT(*) FILTER (WHERE role = 'landowner')    AS landowners,
      COUNT(*) FILTER (WHERE role = 'manager')      AS managers,
      COUNT(*) FILTER (WHERE role = 'worker')       AS workers,
      COUNT(*) FILTER (WHERE role = 'admin')        AS admins,
      COUNT(*) FILTER (WHERE created_at >= NOW() - INTERVAL '7 days') AS new_this_week
    FROM users
  `);
  return rows[0];
}

module.exports = { listUsers, getUserById, setUserStatus, getStats };