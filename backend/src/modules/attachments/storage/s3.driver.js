/**
 * Uploads in an S3 bucket (or anything that speaks the S3 API: MinIO,
 * Cloudflare R2, DigitalOcean Spaces). Chosen with STORAGE_DRIVER=s3.
 *
 *   S3_BUCKET     required
 *   S3_REGION     e.g. ap-south-1 (defaults to AWS_REGION)
 *   S3_ENDPOINT   only for a non-AWS service; switches to path-style URLs
 *   S3_PREFIX     optional folder inside the bucket, e.g. "prod/"
 *   credentials   the AWS SDK's own chain: AWS_ACCESS_KEY_ID /
 *                 AWS_SECRET_ACCESS_KEY, or the instance/task role on AWS
 *
 * The bucket stays private. Files are still served through
 * GET /attachments/:id/file, so the access rules in attachment.service apply
 * exactly as they do on disk and the app needs no change.
 *
 * `@aws-sdk/client-s3` is not a dependency until this driver is switched on:
 * `npm install @aws-sdk/client-s3` first. It is required lazily so the local
 * driver keeps working without it.
 */
const PREFIX = (process.env.S3_PREFIX || '').replace(/^\/+/, '');

let sdk;
let client;

function s3() {
  if (client) return client;
  if (!process.env.S3_BUCKET) throw new Error('STORAGE_DRIVER=s3 needs S3_BUCKET');
  try {
    sdk = require('@aws-sdk/client-s3');
  } catch {
    throw new Error('STORAGE_DRIVER=s3 needs the AWS SDK: npm install @aws-sdk/client-s3');
  }
  const endpoint = process.env.S3_ENDPOINT || undefined;
  client = new sdk.S3Client({
    region: process.env.S3_REGION || process.env.AWS_REGION || 'us-east-1',
    endpoint,
    forcePathStyle: Boolean(endpoint),
  });
  return client;
}

const target = (key) => ({ Bucket: process.env.S3_BUCKET, Key: PREFIX + key });

async function put(key, buffer, { mimeType } = {}) {
  await s3().send(new sdk.PutObjectCommand({
    ...target(key),
    Body: buffer,
    ContentType: mimeType,
    ServerSideEncryption: 'AES256',
  }));
}

async function open(key) {
  try {
    const out = await s3().send(new sdk.GetObjectCommand(target(key)));
    return { stream: out.Body, size: out.ContentLength };
  } catch (err) {
    // Same meaning as ENOENT on disk: the row exists but the bytes do not.
    if (err.name === 'NoSuchKey') err.code = 'ENOENT';
    throw err;
  }
}

/** S3 deletes are idempotent: a missing key is not an error. */
async function remove(key) {
  await s3().send(new sdk.DeleteObjectCommand(target(key)));
}

/** For the admin panel's integration check: can the bucket be reached with these credentials? */
async function healthCheck() {
  await s3().send(new sdk.HeadBucketCommand({ Bucket: process.env.S3_BUCKET }));
  return 'Bucket reachable';
}

module.exports = { name: 's3', put, open, remove, healthCheck };
