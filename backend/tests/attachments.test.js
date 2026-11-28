/**
 * Attachments: upload, read back, access scoping, and the checks that stop a
 * client dictating what it just stored.
 *
 * Uploads go to a temporary directory for the duration of the run (UPLOADS_DIR is
 * set in tests/setup.js), so nothing here touches the real uploads volume.
 */
const fs = require('fs');
const path = require('path');
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const storage = require('../src/modules/attachments/attachment.storage');

let owner;
let other;

// Smallest byte sequences that are genuinely recognisable as each type.
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(64, 1)]);
const PNG = Buffer.concat([
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(64, 2),
]);
const PDF = Buffer.concat([Buffer.from('%PDF-1.7\n'), Buffer.alloc(64, 3)]);

async function makeUser(role = 'landowner') {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ('Attachment Test', $1, 'x', $2, TRUE)
     RETURNING id, role, email`,
    [`attach-${role}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}@example.test`, role],
  );
  const u = rows[0];
  return { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
}

/** POST a file as multipart, the way the app will. */
function post(buffer, { name = 'photo.jpg', type = 'image/jpeg', kind = 'task_proof', fields = {} } = {},
              user = owner) {
  const req = request(app).post('/api/v1/attachments')
    .set('Authorization', `Bearer ${user.token}`)
    .field('kind', kind);
  for (const [k, v] of Object.entries(fields)) req.field(k, String(v));
  return req.attach('file', buffer, { filename: name, contentType: type });
}

beforeAll(async () => {
  await pool.query('SELECT 1');
  owner = await makeUser('landowner');
  other = await makeUser('manager');
});

afterAll(async () => {
  for (const u of [owner, other]) {
    if (u?.id) await pool.query('DELETE FROM users WHERE id = $1', [u.id]);
  }
  await pool.end();
});

describe('POST /api/v1/attachments', () => {
  it('stores a JPEG, writes the bytes, and records the size the server measured', async () => {
    const res = await post(JPEG, { fields: { lat: 33.6, lng: 73.0 } });
    expect(res.status).toBe(201);

    const a = res.body.data.attachment;
    expect(a.mime_type).toBe('image/jpeg');
    expect(a.size_bytes).toBe(JPEG.length);
    expect(a.kind).toBe('task_proof');
    // storage_path is internal — a client has no use for it and it names the disk layout.
    expect(a).not.toHaveProperty('storage_path');

    const { rows } = await pool.query('SELECT storage_path FROM attachments WHERE id = $1', [a.id]);
    expect(fs.existsSync(path.join(storage.UPLOADS_ROOT, rows[0].storage_path))).toBe(true);
  });

  it('accepts PNG and PDF too', async () => {
    expect((await post(PNG, { name: 'x.png', type: 'image/png' })).status).toBe(201);
    expect((await post(PDF, {
      name: 'receipt.pdf', type: 'application/pdf', kind: 'expense_receipt',
    })).status).toBe(201);
  });

  it('decides the type from the bytes, not the headers', async () => {
    // An executable dressed up as a JPEG in both its filename and Content-Type.
    const res = await post(Buffer.from('MZ\x90\x00 this is not an image'), {
      name: 'innocent.jpg', type: 'image/jpeg',
    });
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('file');
    expect(res.body.message).toMatch(/not supported/i);
  });

  it('rejects a real file whose declared type is wrong', async () => {
    const res = await post(PNG, { name: 'x.png', type: 'image/jpeg' });
    expect(res.status).toBe(422);
    expect(res.body.message).toMatch(/image\/png.*sent as image\/jpeg/i);
  });

  it('rejects a file over the 10MB limit with a field error, not a 500', async () => {
    const tooBig = Buffer.concat([JPEG, Buffer.alloc(storage.MAX_BYTES + 1024, 7)]);
    const res = await post(tooBig);
    expect(res.status).toBe(422);
    expect(res.body.errors[0].field).toBe('file');
    expect(res.body.message).toMatch(/too large/i);
  });

  it('requires a file and a valid kind', async () => {
    const noFile = await request(app).post('/api/v1/attachments')
      .set('Authorization', `Bearer ${owner.token}`).field('kind', 'task_proof');
    expect(noFile.status).toBe(422);

    const badKind = await post(JPEG, { kind: 'something_else' });
    expect(badKind.status).toBe(422);
    expect(badKind.body.errors.find((e) => e.field === 'kind')).toBeDefined();
  });

  it('rejects out-of-range coordinates', async () => {
    const res = await post(JPEG, { fields: { lat: 991, lng: 73.0 } });
    expect(res.status).toBe(422);
    expect(res.body.errors.find((e) => e.field === 'lat')).toBeDefined();
  });

  it('keeps the device’s claimed position apart from the server’s receipt time', async () => {
    const claimed = '2020-01-01T00:00:00.000Z'; // deliberately years in the past
    const res = await post(JPEG, { fields: { lat: 33.6, lng: 73.0, capturedAt: claimed } });
    expect(res.status).toBe(201);

    const a = res.body.data.attachment;
    expect(Number(a.client_lat)).toBeCloseTo(33.6, 5);
    expect(new Date(a.client_captured_at).toISOString()).toBe(claimed);
    // created_at is the server's own clock and must not have been backdated by it.
    expect(new Date(a.created_at).getUTCFullYear()).toBeGreaterThan(2020);
  });

  it('stores the claimed position as a point with the right axis order', async () => {
    const res = await post(JPEG, { fields: { lat: 33.6, lng: 73.0 } });
    const { rows } = await pool.query(
      `SELECT ST_X(client_point) AS lon, ST_Y(client_point) AS lat, ST_SRID(client_point) AS srid
       FROM attachments WHERE id = $1`,
      [res.body.data.attachment.id],
    );
    // ST_MakePoint(lng, lat) — swapped, this lands in the Indian Ocean.
    expect(rows[0].lon).toBeCloseTo(73.0, 5);
    expect(rows[0].lat).toBeCloseTo(33.6, 5);
    expect(rows[0].srid).toBe(4326);
  });

  it('does not build the stored path from the client’s filename', async () => {
    const res = await post(JPEG, { name: '../../../etc/passwd.jpg' });
    expect(res.status).toBe(201);

    const { rows } = await pool.query(
      'SELECT storage_path, original_name FROM attachments WHERE id = $1',
      [res.body.data.attachment.id],
    );
    // The path is generated, not derived: a random id under kind/year/month.
    expect(rows[0].storage_path).not.toContain('..');
    expect(rows[0].storage_path).toMatch(/^task_proof\/\d{4}\/\d{2}\/[0-9a-f-]{36}\.jpg$/);
    // The display name is reduced to a bare filename. (Multipart encoders strip
    // the directory themselves, so this is belt and braces for a hand-built
    // request that does not.)
    expect(rows[0].original_name).toBe('passwd.jpg');
    expect(rows[0].original_name).not.toContain('/');
  });

  it('requires a token', async () => {
    const res = await request(app).post('/api/v1/attachments')
      .field('kind', 'task_proof').attach('file', JPEG, 'x.jpg');
    expect(res.status).toBe(401);
  });
});

describe('reading and deleting', () => {
  let created;

  beforeEach(async () => {
    created = (await post(JPEG)).body.data.attachment;
  });

  it('returns metadata and streams the bytes back', async () => {
    const meta = await request(app).get(`/api/v1/attachments/${created.id}`)
      .set('Authorization', `Bearer ${owner.token}`);
    expect(meta.status).toBe(200);
    expect(meta.body.data.attachment.id).toBe(created.id);

    const file = await request(app).get(`/api/v1/attachments/${created.id}/file`)
      .set('Authorization', `Bearer ${owner.token}`);
    expect(file.status).toBe(200);
    expect(file.headers['content-type']).toMatch(/image\/jpeg/);
    expect(Buffer.compare(file.body, JPEG)).toBe(0);
  });

  it('gives another user 404, for both metadata and bytes', async () => {
    for (const url of [`/api/v1/attachments/${created.id}`, `/api/v1/attachments/${created.id}/file`]) {
      const res = await request(app).get(url).set('Authorization', `Bearer ${other.token}`);
      expect(res.status).toBe(404);
    }
  });

  it('rejects a malformed id with 422 rather than a database error', async () => {
    const res = await request(app).get('/api/v1/attachments/not-a-uuid')
      .set('Authorization', `Bearer ${owner.token}`);
    expect(res.status).toBe(422);
  });

  it('deletes the row and the file, and will not delete someone else’s', async () => {
    const { rows } = await pool.query('SELECT storage_path FROM attachments WHERE id = $1', [created.id]);
    const onDisk = path.join(storage.UPLOADS_ROOT, rows[0].storage_path);

    const forbidden = await request(app).delete(`/api/v1/attachments/${created.id}`)
      .set('Authorization', `Bearer ${other.token}`);
    expect(forbidden.status).toBe(404);
    expect(fs.existsSync(onDisk)).toBe(true);

    const res = await request(app).delete(`/api/v1/attachments/${created.id}`)
      .set('Authorization', `Bearer ${owner.token}`);
    expect(res.status).toBe(200);
    expect(fs.existsSync(onDisk)).toBe(false);
  });
});

describe('storage helpers', () => {
  it('names files itself, ignoring anything the client called them', async () => {
    // The HTTP layer normalises filenames before multer sees them, so the real
    // guarantee is asserted here, where the path is actually built.
    const stored = await storage.save(JPEG, { kind: 'task_proof', mimeType: 'image/jpeg' });
    expect(stored).toMatch(/^task_proof\/\d{4}\/\d{2}\/[0-9a-f-]{36}\.jpg$/);
    await storage.remove(stored);
  });

  it('refuses a path that climbs out of the uploads root', () => {
    expect(() => storage.resolve('../../../etc/passwd')).toThrow(/not found/i);
    expect(() => storage.resolve('task_proof/2026/01/ok.jpg')).not.toThrow();
  });
});
