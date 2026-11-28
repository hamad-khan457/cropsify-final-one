/**
 * The only place that talks to a geocoder.
 *
 * Photon (https://photon.komoot.io) — OpenStreetMap data, no API key, and built
 * for search-as-you-type, which Nominatim's usage policy forbids. Results are
 * asked for in English (otherwise many Pakistani names come back in Urdu script)
 * and kept inside Pakistan's bounding box. PLACES_API_BASE overrides the server
 * (a self-hosted Photon, or a closed port in tests).
 */
const DEFAULT_BASE = 'https://photon.komoot.io';

/** Pakistan, as minLon,minLat,maxLon,maxLat. */
const PAKISTAN_BBOX = '60.87,23.63,77.84,37.10';

class PlacesProviderError extends Error {
  constructor(message, { status } = {}) {
    super(message);
    this.name = 'PlacesProviderError';
    this.status = status;
  }
}

function base() {
  return (process.env.PLACES_API_BASE || DEFAULT_BASE).replace(/\/+$/, '');
}

async function getJson(url, timeoutMs = 6000) {
  // Someone is typing: a slow answer is a useless answer.
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetch(url, {
      signal: controller.signal,
      headers: { 'User-Agent': 'Cropsify/1.0 (farm management; parcel registration)' },
    });
    if (!res.ok) {
      throw new PlacesProviderError(`Place search returned ${res.status}`, { status: res.status });
    }
    return await res.json();
  } catch (err) {
    if (err instanceof PlacesProviderError) throw err;
    throw new PlacesProviderError(
      err.name === 'AbortError' ? 'Place search timed out' : err.message,
    );
  } finally {
    clearTimeout(timer);
  }
}

const SETTLEMENT = new Set(['city', 'town', 'village', 'hamlet', 'locality', 'isolated_dwelling',
  'neighbourhood', 'suburb', 'quarter', 'farm']);
const REGION = new Set(['subdistrict', 'district', 'county', 'state', 'province', 'region',
  'municipality']);

/**
 * What sort of place this is, coarsely — enough to pick an icon and a zoom.
 * @returns {'city'|'village'|'region'|'road'|'landmark'}
 */
function kindOf({ osm_key: key, osm_value: value }) {
  if (key === 'place' && (value === 'city' || value === 'town')) return 'city';
  if (key === 'place' && SETTLEMENT.has(value)) return 'village';
  if ((key === 'place' && REGION.has(value)) || key === 'boundary') return 'region';
  if (key === 'highway') return 'road';
  return 'landmark';
}

/** "Kot Addu District" → "Kot Addu": the name the rest of the app knows a district by. */
const districtName = (county) => (county ? county.replace(/\s+District$/i, '').trim() : null);

/** "Rawalpindi City Tehsil" → "Rawalpindi"; "Faisalabad Saddar Tehsil" → "Faisalabad Saddar". */
const townName = (s) => (s ? s.replace(/\s+(City\s+)?Tehsil$/i, '').trim() : null);

/**
 * The district a place is in. OSM has Islamabad as a territory with no district
 * level, so the territory stands in; a district found by name is its own.
 */
function districtOf(p, kind) {
  if (p.county) return districtName(p.county);
  if (kind === 'region' && /\sDistrict$/i.test(p.name || '')) return districtName(p.name);
  if (/^Islamabad/i.test(p.state || '')) return 'Islamabad';
  return null;
}

/** Distinct, non-empty, and not just the place's own name again. */
function distinct(values, exclude) {
  const seen = new Set([String(exclude || '').toLowerCase()]);
  const out = [];
  for (const v of values) {
    const s = (v || '').trim();
    if (!s || seen.has(s.toLowerCase())) continue;
    seen.add(s.toLowerCase());
    out.push(s);
  }
  return out;
}

/**
 * One Photon feature → the shape the app shows.
 *
 *   name      what was found ("Faisal Mosque")
 *   subtitle  where it is, most specific first ("Zone III, Islamabad Capital Territory")
 *   area      the village or town it is in, or it is ("Alipur")
 *   district  the district, without the word ("Kot Addu")
 *   bbox      its extent, when it has one — a district should fill the view
 */
function normalise(feature) {
  const p = feature.properties || {};
  const [lon, lat] = feature.geometry?.coordinates || [];
  if (!Number.isFinite(lat) || !Number.isFinite(lon)) return null;

  const kind = kindOf(p);
  const name = p.name || [p.housenumber, p.street].filter(Boolean).join(' ') || p.city || p.county;
  if (!name) return null;

  const district = districtOf(p, kind);
  const area = kind === 'city' || kind === 'village'
    ? name
    : kind === 'region' ? null : townName(p.city || p.district);
  const subtitle = distinct([p.district, p.city, p.county, p.state], name).slice(-3).join(', ');

  // extent is [minLon, maxLat, maxLon, minLat].
  const e = p.extent;
  const bbox = Array.isArray(e) && e.length === 4
    ? { west: e[0], north: e[1], east: e[2], south: e[3] }
    : null;

  return { name, subtitle, kind, area, district, state: p.state || null, lat, lon, bbox };
}

function normaliseAll(payload) {
  const seen = new Set();
  const out = [];
  for (const f of payload?.features || []) {
    const place = normalise(f);
    if (!place) continue;
    // OSM often has a building and the amenity inside it under the same name.
    const key = `${place.name}|${place.subtitle}`.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(place);
  }
  return out;
}

/** Places matching a partial query, ranked towards (lat, lon) when given. */
async function search(q, { lat, lon, limit = 8 } = {}) {
  const params = new URLSearchParams({
    q, limit: String(limit), lang: 'en', bbox: PAKISTAN_BBOX,
  });
  if (lat != null && lon != null) {
    params.set('lat', String(lat));
    params.set('lon', String(lon));
  }
  return normaliseAll(await getJson(`${base()}/api?${params}`));
}

/** The named place nearest a point, or null. */
async function reverse(lat, lon) {
  const params = new URLSearchParams({ lat: String(lat), lon: String(lon), lang: 'en' });
  return normaliseAll(await getJson(`${base()}/reverse?${params}`))[0] || null;
}

module.exports = {
  search, reverse, normalise, normaliseAll, kindOf, PlacesProviderError, PAKISTAN_BBOX,
};
