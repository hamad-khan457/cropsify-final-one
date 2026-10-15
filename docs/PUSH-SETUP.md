# Push notifications — one-time setup

Cropsify sends phone notifications through **Firebase Cloud Messaging (FCM)**. Firebase is used **only
to deliver pushes**; sign-in stays our own JWT/bcrypt. Until these steps are done, push is simply off:
the app builds and runs, and the in-app notification list still works (it refreshes when the app is
opened and every minute while it is open).

You need: a Google account, the Android phone with the app, and ~15 minutes.

## 1. Create the Firebase project (browser)

1. Open <https://console.firebase.google.com> → **Add project** → name it `cropsify` → you can turn
   Google Analytics off → **Create project**. It is free (Spark plan); FCM has no cost.
2. In the project, click the **Android** icon to add an app:
   - Android package name: **`com.cropsify.cropsify`** (must match exactly)
   - App nickname: `Cropsify Android` → **Register app**
   - Download **`google-services.json`** — keep it for step 2 — then click Next/Continue to the end
     (skip the "add the SDK" steps; they are already done in the code).
3. (Optional now, needed for iPhone later) **Add app → iOS**, bundle ID **`com.cropsify.cropsify`**,
   download `GoogleService-Info.plist`.

## 2. Connect the app

**Easy way (recommended)** — in a terminal:

```bash
npm install -g firebase-tools          # once
dart pub global activate flutterfire_cli   # once
firebase login
cd cropsify
flutterfire configure --project=<your-project-id> --platforms=android,ios
```

It writes `lib/firebase_options.dart` (replacing the placeholder), `android/app/google-services.json`
and `ios/Runner/GoogleService-Info.plist`. If it asks to update Gradle files, answer **yes**.

**Manual way** — copy the downloaded `google-services.json` to `cropsify/android/app/google-services.json`.
That is enough for Android: the build applies the Google Services plugin automatically when the file is
there, and the app initialises Firebase from it.

The Firebase client files are not secrets (they identify the project); committing them is normal.

## 3. Give the backend permission to send

1. Firebase console → ⚙ **Project settings → Service accounts → Generate new private key** → a
   `.json` file downloads. **This one is a secret** — never commit it.
2. Turn it into one line and put it in the repo-root `.env`:

   ```powershell
   # PowerShell, from the folder with the downloaded key
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("cropsify-firebase-adminsdk-xxxx.json"))
   ```

   ```env
   FIREBASE_SERVICE_ACCOUNT=<the long base64 line>
   ```

   (Running the backend outside Docker, `FIREBASE_SERVICE_ACCOUNT_FILE=C:\path\to\key.json` works too.)
3. Restart the API: `docker compose up -d backend`. The log should say
   `[push] Firebase Cloud Messaging ready (project …)` the first time a notification is sent.
   Then delete the downloaded key file, or move it somewhere outside the repo.

## 4. Test on the Android phone

1. `cd cropsify && flutter run` (rebuild — the Firebase files are read at build time).
2. Sign in. Android 13+ asks **"Allow Cropsify to send you notifications?"** → **Allow**.
3. Check the phone registered — a row appears in `device_tokens`:

   ```bash
   docker compose exec postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "select user_id, platform, last_seen_at from device_tokens;"'
   ```
4. Close the app (swipe it away). From another account (or the web admin), cause a notification for
   this user — e.g. assign them a task, approve their expense, or send them a message.
5. The notification appears in the status bar within seconds. Tapping it opens the matching screen.

Weather, crop-anomaly, disease, budget and overdue-escalation alerts use the **Urgent farm alerts**
channel (sound + pop-up, and they ignore quiet hours); everything else uses **Farm updates**. Users can
change either channel in Android's app notification settings, and turn push off in the app's
notification preferences.

## 5. Later: iPhone (needs a Mac and a paid Apple Developer account)

The iOS code and config are already in place (`Runner.entitlements`, background mode, deployment target
13.0). When you have the hardware:

1. Apple Developer → Keys → create a key with **Apple Push Notifications service (APNs)** → download
   the `.p8`. Firebase console → Project settings → **Cloud Messaging → Apple app configuration** →
   upload it with your Key ID and Team ID.
2. Make sure `ios/Runner/GoogleService-Info.plist` exists (step 2) and is added to the Runner target in
   Xcode.
3. `cd cropsify/ios && pod install`, open `Runner.xcworkspace`, select your team under Signing, and add
   the capabilities **Push Notifications** and **Background Modes → Remote notifications**.
4. Run on a **real iPhone** — the simulator cannot receive FCM pushes.

## Troubleshooting

| Symptom | Cause |
|---|---|
| No permission prompt, no `device_tokens` row | Firebase not configured in the app (step 2) — the app logs `[push] Firebase is not set up` |
| Row exists but nothing arrives | Backend key missing or wrong (step 3); check `docker compose logs backend` for `[push]` |
| Arrives only while the app is open | Battery optimisation on some phones (Xiaomi, Oppo, Vivo) — allow Cropsify to run in the background |
| Routine notifications missing at night | Quiet hours in the user's notification preferences — urgent alerts still come through |

## SMS alerts (written, switched off)

The **SMS** switch in Profile → Notifications sends **critical alerts only** (extreme weather, crop
disease, satellite anomaly, overdue escalation, budget threshold) as a text to the user's mobile number.
The code is complete — `backend/src/modules/notifications/sms.provider.js` (Twilio REST API, no SDK) and
the delivery step in `notification.service.js` — but **no gateway account is configured, because every
SMS is billed**. Until one is, the backend logs the exact message it would have sent:

```
[sms] gateway not configured — would text +92300xxxxxxx: "Cropsify: Storm expected — 60 mm. Cancel spraying"
```

To switch it on later, buy a Twilio number and add to `.env`, then `docker compose up -d backend`:

```env
TWILIO_ACCOUNT_SID=ACxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
TWILIO_AUTH_TOKEN=xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
TWILIO_FROM=+1xxxxxxxxxx
```

No code changes are needed. Users must have a Pakistani mobile number (03XXXXXXXXX) on their profile.

## Email summary

The **Email** switch sends one summary email at **7 PM Pakistan time** listing the day's notifications —
only on days with something new, and never twice a day. It uses the same SMTP settings as the
verification and invitation emails. To send tonight's summary immediately (e.g. for a demo):

```bash
docker compose exec backend node -e "require('./src/jobs/digest.jobs').sendEmailDigests({ force: true }).then(r => { console.log(r); process.exit(0); })"
```

(This mails every user with the switch on who had notifications in the last 24 hours.)
