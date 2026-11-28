/**
 * Market prices from AMIS.pk (SRS FR2.10).
 *
 * The SRS assumed a PASSCO price API; none is public. AMIS, the Punjab Agriculture
 * Marketing Information Service, publishes each mandi's daily auction price, and
 * the agro service imports it: the raw quotes into mandi_prices, a median price per
 * crop into market_prices. This job only asks it to — the parsing, the unit checks
 * and the audit row all live with the data, in the agro service.
 *
 * Safe to run as often as the scheduler likes: a re-import of a day replaces that
 * day's figures rather than adding to them.
 */
const { agroRequest, adminToken } = require('../utils/agro.client');

// AMIS is a slow government site: ~20 pages, some taking most of a minute.
const IMPORT_TIMEOUT_MS = 10 * 60 * 1000;
const ACTOR = 'system:import_market_prices';

/**
 * Throws when AMIS could not be read at all, so job_runs records 'failed'; a
 * partial import is 'ok' with the failed commodities listed in its detail.
 */
async function importMarketPrices({ request = agroRequest } = {}) {
  const { data } = await request('POST', '/admin/training/prices/import-amis', {
    token: adminToken(),
    body: { admin_user_id: ACTOR },
    timeoutMs: IMPORT_TIMEOUT_MS,
  });
  return {
    priceDates: data.price_dates,
    quotesStored: data.quotes_stored,
    created: data.prices_created,
    updated: data.prices_updated,
    failed: data.commodities_failed,
    skipped: data.skipped,
  };
}

module.exports = { importMarketPrices, ACTOR };
