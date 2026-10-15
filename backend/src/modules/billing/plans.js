/**
 * The plans, in one place. What a plan allows is read from here by the limit
 * checks, the billing screen and the amount charged through JazzCash — change a
 * number here and all three follow.
 *
 * `null` means unlimited.
 *
 * Every feature is on both plans; what Pro buys is room for more parcels. A
 * landowner with two fields gets satellite monitoring, managers and everything
 * else on Free, and is asked to upgrade only when adding a third parcel.
 */
const PLANS = {
  free: {
    id: 'free',
    name: 'Cropsify Free',
    pricePkr: 0,
    limits: { parcels: 2, managers: null, satellite: true },
  },
  pro: {
    id: 'pro',
    name: 'Cropsify Pro',
    pricePkr: 4500,
    interval: 'month',
    limits: { parcels: 8, managers: null, satellite: true },
  },
};

/**
 * JazzCash has no auto-renewing subscription, so Pro is bought one prepaid
 * period at a time: each payment adds this many days, from today or from the
 * current end date, whichever is later.
 */
const PRO_PERIOD_DAYS = 30;

/**
 * The plan a landowner without a subscription row is on. 'free' in production;
 * BILLING_DEFAULT_PLAN=pro gives every landowner Pro (a pilot, or the test
 * suite, where the other modules' tests are not about plan limits).
 */
function defaultPlan() {
  return process.env.BILLING_DEFAULT_PLAN === 'pro' ? 'pro' : 'free';
}

/** The plan in force for a subscription row (or none). */
function effectivePlan(row, now = new Date()) {
  if (row?.granted_by_admin) return 'pro';
  if (row?.paid_until && new Date(row.paid_until) > now) return 'pro';
  return defaultPlan();
}

module.exports = { PLANS, PRO_PERIOD_DAYS, defaultPlan, effectivePlan };
