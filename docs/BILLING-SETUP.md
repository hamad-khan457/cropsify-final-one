# Billing & plan — one-time setup

Cropsify's **Free / Pro** plans are paid through **Safepay**, a Pakistani payment gateway. Until the
steps below are done, billing still works: plans, limits, the Billing & plan screen and the admin's
**Grant Pro**. The only difference is that **Upgrade to Pro** says "Payments are not set up on the
server yet".

| | Free | Pro — PKR 4,500 / 30 days |
|---|---|---|
| Parcels | 2 | 8 |
| Managers | unlimited | unlimited |
| Satellite crop monitoring | ✓ | ✓ |

Both plans have every feature. Pro only buys room for more parcels. The numbers live in
`backend/src/modules/billing/plans.js`. On Free, the server refuses a third parcel with 402
`PLAN_LIMIT`, and the app offers the upgrade. A lapsed plan never deletes anything; it only stops new
parcels.

## How paying works

1. The landowner opens Billing & plan and taps **Upgrade to Pro** (or **Renew**).
2. The server creates the order and takes the amount from `plans.js`. It then opens a Safepay payment
   session and returns the link to Safepay's checkout page.
3. The app opens that page in the phone's browser. The landowner pays there; the card is typed into
   Safepay's page and never reaches Cropsify.
4. Safepay sends the browser back to a Cropsify page, `PUBLIC_URL/api/v1/billing/safepay/return/…`.
   The server **asks Safepay** whether the payment ended, and for the right amount. Only then does Pro
   run for **30 days**, counted from today or from the current end date if Pro is still running.
5. Back in the app, the Billing screen asks the server again and shows Pro.

Nothing renews by itself. The hourly `billing_renewals` job does three things:
- It settles any checkout nobody came back from.
- It sends a reminder 3 days before Pro ends.
- It sends a notice once Pro has ended.

## 1. Sandbox account (browser)

1. Sign up at <https://sandbox.api.getsafepay.com>. This is the sandbox site, separate from
   www.getsafepay.com. The dashboard shows a **TEST MODE** banner.
2. Go to **Developer → API** and copy the **public key** (starts with `sec_`) and the **secret key**.
   Never paste the secret key into a chat, a screenshot or a commit. If it leaks, regenerate it there.

## 2. Put them in `.env` (the project's root `.env`, next to `docker-compose.yml`)

```
SAFEPAY_API_KEY=sec_...
SAFEPAY_SECRET_KEY=...
SAFEPAY_ENV=sandbox
# This API's address as the PHONE reaches it — Safepay sends the browser back here.
PUBLIC_URL=http://192.168.1.20:5000
```

**`PUBLIC_URL` must be reachable from the phone's browser:**
- Real phone on Wi-Fi: `http://<this PC's LAN IP>:5000`.
- Phone over USB with `adb reverse tcp:5000 tcp:5000`: `http://127.0.0.1:5000`.
- Emulator: `http://10.0.2.2:5000`.

Then restart the API with `docker compose up -d backend`. The app needs no change, and the secret key
never leaves the server.

If there are `STRIPE_*` or `JAZZCASH_*` lines left in `.env` from earlier builds, delete them. Nothing
reads them any more.

## 3. Try it on the phone

1. Sign in as a landowner, then go to Profile → **Billing & plan** → **Upgrade to Pro**. Safepay's page
   opens in the browser.
2. Pay with a sandbox test card. Use any future expiry date and any CVV.
   - `4456 5300 0000 1005` succeeds.
   - `4000 0000 0000 2503` succeeds after a 3-D Secure step.
   - `4456 5300 0000 1013` is declined.
3. The browser lands on "You're on Cropsify Pro". Switch back to the app: Billing & plan shows **Pro**
   and the paid-until date.

If the page says "Waiting for Safepay", go back to the app and tap **Check payment**. The server asks
Safepay again, and the hourly job does the same on its own.

Every attempt is a row in the `payments` table, with Safepay's tracker (`provider_ref`) and its state.
The same tracker appears in the Safepay dashboard under **Payments 2.0**.

## 4. Webhooks (optional)

Webhooks only make a payment register sooner. Without them, the return page, **Check payment** and the
job all ask Safepay directly. Safepay's servers can't reach `localhost`, so the endpoint needs a public
URL:

1. Run `ngrok http 5000` and copy the `https://….ngrok-free.app` address it prints.
2. In the Safepay dashboard, go to **Developer → Endpoints → Add an endpoint** and enter
   `https://….ngrok-free.app/api/v1/billing/safepay/webhook`.
3. Click **View shared secret** and put the value in `.env` as `SAFEPAY_WEBHOOK_SECRET=…`. Then restart
   the API.

The free ngrok address changes every time ngrok restarts, so update the endpoint each time. The server
rejects a webhook whose `X-SFPY-SIGNATURE` doesn't match. Even a valid webhook only prompts the server to
ask Safepay about the payment.

## Going live

Use the keys from a live Safepay merchant account (this needs business onboarding with Safepay), set
`SAFEPAY_ENV=production`, and set `PUBLIC_URL` to the API's real `https` domain. No code changes.

## Without Safepay (presentation fallback)

In the web admin panel, go to **Users**, open a landowner and click **Grant Pro**. That account is on
Pro with no payment, and **Remove Pro** puts it back on Free. A period already paid through Safepay is
not affected.

`BILLING_DEFAULT_PLAN=pro` in `.env` puts every landowner who has no subscription on Pro (a pilot). The
test suite sets it so that tests of other modules are not about plan limits.
