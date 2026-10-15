# Billing & plan — one-time setup

Cropsify's **Free / Pro** plans are paid through **JazzCash's Mobile Wallet API**. Until the steps below
are done, billing still works (plans, limits, the Billing & plan screen and the admin's **Grant Pro**),
but the **Upgrade to Pro** button says "Payments are not set up on the server yet".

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

1. The landowner opens Billing & plan and taps **Upgrade to Pro** (or **Renew**). They enter their
   JazzCash mobile number and the last 6 digits of their CNIC.
2. The server creates the payment reference, takes the amount from `plans.js`, and calls JazzCash. The
   request and the answer are both signed with HMAC-SHA256 (`pp_SecureHash`).
3. JazzCash asks the landowner, on their phone, to approve with their **MPIN**. The app waits, for up to
   about a minute.
4. If JazzCash's signed answer says paid, Pro runs for **30 days**. The days count from today, or from
   the current end date if Pro is still running.

JazzCash has **no auto-renewing subscription**, so Pro does not renew by itself. The hourly
`billing_renewals` job does three things:
- It settles any payment the app stopped waiting for.
- It sends a reminder 3 days before Pro ends.
- It sends a notice once Pro has ended.

No callback URL is needed, so this works on a laptop with no public address. Cropsify stores the wallet
number only in masked form (`0300•••4567`) and never stores the CNIC digits.

## 1. Get sandbox credentials (browser)

1. Register as a merchant at <https://sandbox.jazzcash.com.pk>. Sandbox access is free.
2. In the sandbox portal, find the merchant's **Merchant ID**, **Password** and **Integrity Salt**
   (also called the hash key).
3. In the same portal, download the **Mobile Wallet REST API (v2.0)** integration guide. Note the test
   wallet number and the test CNIC digits it lists for the sandbox.

## 2. Put them in `.env` (the project's root `.env`, next to `docker-compose.yml`)

```
JAZZCASH_MERCHANT_ID=MC12345
JAZZCASH_PASSWORD=...
JAZZCASH_INTEGRITY_SALT=...
JAZZCASH_ENV=sandbox
```

Then restart the API with `docker compose up -d backend`. The app needs no change. The salt and the
password never leave the server. Do not commit `.env`.

If there are `STRIPE_*` lines left in `.env` from the earlier Stripe setup, delete them. Nothing reads
them any more.

## 3. Try it on the phone

1. Sign in as a landowner, then go to Profile → **Billing & plan** → **Upgrade to Pro**.
2. Enter the sandbox test wallet number and CNIC digits from the integration guide, then tap **Pay**.
3. Approve the payment the way the sandbox guide describes. You should then see "You're on Cropsify Pro
   until …". The screen shows **JazzCash 03XX•••XXXX** and the paid-until date, and the Profile row says
   **Pro**.

If the app says it is waiting, tap **Check payment** later. The server asks JazzCash by reference
(a status inquiry). The hourly job does the same check on its own.

Every attempt is a row in the `payments` table, with JazzCash's response code and message. The sandbox
portal's transaction list shows the same reference (`T…`).

## Going live

Use the live credentials from your JazzCash merchant account, and set `JAZZCASH_ENV=live`. No code
changes.

Before relying on sandbox results, check the field names and response codes in
`backend/src/modules/billing/jazzcash.provider.js` against JazzCash's current integration guide:
- `000` means paid.
- `157` and `124` mean pending.
- In an inquiry, `pp_PaymentResponseCode` `000`/`121` or `pp_Status` `Completed` means paid.

## Without JazzCash (presentation fallback)

In the web admin panel, go to **Users**, open a landowner and click **Grant Pro**. That account is on
Pro with no payment, and **Remove Pro** puts it back on Free. A period already paid through JazzCash is
not affected.

`BILLING_DEFAULT_PLAN=pro` in `.env` puts every landowner who has no subscription on Pro (a pilot). The
test suite sets it so that tests of other modules are not about plan limits.
