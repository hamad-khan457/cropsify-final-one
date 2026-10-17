# Upload storage — local folder or S3

Every uploaded file (profile pictures, task proof, expense and salary receipts, parcel documents, voice
notes, support photos) goes through one module: `backend/src/modules/attachments/attachment.storage.js`.
It checks the type, names the file, and hands the bytes to a **driver**:

| `STORAGE_DRIVER` | Where the bytes live | Code |
|---|---|---|
| `local` (default) | `backend/uploads` — mounted into the container at `/app/uploads`, and the same folder when the API runs from a checkout | `storage/local.driver.js` |
| `s3` | An S3 bucket, or any S3-compatible service (MinIO, Cloudflare R2, DigitalOcean Spaces) | `storage/s3.driver.js` |

The database row (`attachments.storage_path`) holds a **key**, `<kind>/<year>/<month>/<uuid>.<ext>` —
for example `profile_photo/2026/10/3f2a…e1.jpg`. That string is a relative path on disk and an object key
in the bucket, so switching drivers moves files, never rows.

Files are always served through `GET /api/v1/attachments/:id/file`, with the bucket kept private. Who may
see a file is decided in `attachment.service.js` whichever driver holds it, and the app needs no change.

## Where files are today

`backend/uploads/<kind>/<year>/<month>/` — open it in Explorer. It is gitignored and kept out of the Docker
image by `backend/.dockerignore`.

## Switching to S3

1. **Create the bucket.** Block all public access; files never need a public URL. Default encryption
   SSE-S3 is enough (the driver asks for `AES256` on every upload anyway).
2. **Create an IAM user (or role) limited to that bucket:**

   ```json
   {
     "Version": "2012-10-17",
     "Statement": [{
       "Effect": "Allow",
       "Action": ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"],
       "Resource": "arn:aws:s3:::cropsify-uploads/*"
     }]
   }
   ```

3. **Set the values in `.env`** (never commit them):

   ```dotenv
   STORAGE_DRIVER=s3
   S3_BUCKET=cropsify-uploads
   S3_REGION=ap-south-1            # Mumbai, the nearest AWS region to Pakistan
   # S3_ENDPOINT=https://…         # only for MinIO / R2 / Spaces
   # S3_PREFIX=prod/               # optional folder inside the bucket
   AWS_ACCESS_KEY_ID=…
   AWS_SECRET_ACCESS_KEY=…         # leave both empty on AWS to use the instance/task role
   ```

4. **Copy the existing files across, keys unchanged:**

   ```bash
   aws s3 sync backend/uploads s3://cropsify-uploads/    # add the S3_PREFIX if you set one
   ```

5. `docker compose up -d backend` (a restart picks up `.env`; no rebuild, no code change). Open a profile picture and a task-proof photo in the app to
   confirm reads, then upload one to confirm writes.

Going back is the same in reverse: `aws s3 sync` down into `backend/uploads` and set `STORAGE_DRIVER=local`.

## Status

`@aws-sdk/client-s3` is already a dependency, loaded only when `STORAGE_DRIVER=s3`. The test suite runs
the local driver; the S3 driver has been run against a local S3 stand-in (upload, read back, delete), not yet
a real AWS bucket — try steps 3–5 on a test bucket before switching production.
