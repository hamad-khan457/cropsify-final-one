const defaultProvider = require('./places.provider');

/** Typing "kot addu" sends k-o-t-… : most prefixes repeat across users and days. */
const CACHE_MAX = 500;
const CACHE_TTL_MS = 24 * 60 * 60 * 1000;
const MIN_QUERY = 2;
const DEFAULT_LIMIT = 8;

/** Insertion-ordered Map as an LRU: a hit is re-inserted, the oldest key is evicted. */
const cache = new Map();

function cached(key) {
  const hit = cache.get(key);
  if (!hit) return null;
  if (Date.now() - hit.at > CACHE_TTL_MS) {
    cache.delete(key);
    return null;
  }
  cache.delete(key);
  cache.set(key, hit);
  return hit.value;
}

function remember(key, value) {
  cache.set(key, { at: Date.now(), value });
  if (cache.size > CACHE_MAX) cache.delete(cache.keys().next().value);
}

function unavailable(err) {
  console.error('[places] provider failed', err.message);
  return Object.assign(new Error('Place search is unavailable right now. Try again shortly.'),
    // 5xx messages are hidden unless marked as written for users; this one is.
    { statusCode: 502, expose: true });
}

/**
 * Places for a partial query, nearest the map's centre first.
 *
 * The bias point is rounded to ~10 km for the cache key: two people looking at
 * the same district share results; the order barely changes within that.
 */
async function search(q, { lat, lon, limit = DEFAULT_LIMIT, provider = defaultProvider } = {}) {
  const query = String(q || '').trim().replace(/\s+/g, ' ');
  if (query.length < MIN_QUERY) return [];

  const near = lat != null && lon != null
    ? { lat: Math.round(lat * 10) / 10, lon: Math.round(lon * 10) / 10 }
    : {};
  const key = `s|${query.toLowerCase()}|${near.lat ?? ''}|${near.lon ?? ''}|${limit}`;
  const hit = cached(key);
  if (hit) return hit;

  let places;
  try {
    // A few extra, because duplicates (a mosque and its building) are dropped.
    places = (await provider.search(query, { ...near, limit: Math.min(limit + 4, 15) }))
      .slice(0, limit);
  } catch (err) {
    throw unavailable(err);
  }
  remember(key, places);
  return places;
}

/** The named place nearest a point — "Near Alipur, Islamabad" after "my location". */
async function reverse(lat, lon, { provider = defaultProvider } = {}) {
  // ~100 m: the same field asked twice is the same answer.
  const key = `r|${lat.toFixed(3)}|${lon.toFixed(3)}`;
  const hit = cached(key);
  if (hit !== null) return hit.place;

  let place;
  try {
    place = await provider.reverse(lat, lon);
  } catch (err) {
    throw unavailable(err);
  }
  remember(key, { place });
  return place;
}

/** Tests only. */
function clearCache() {
  cache.clear();
}

module.exports = { search, reverse, clearCache, MIN_QUERY, CACHE_MAX };
