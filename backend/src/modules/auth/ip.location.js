/**
 * Roughly where a sign-in came from, by its public IP — the fallback for the
 * "Security & devices" list when the phone has not reported a GPS city.
 *
 * ip-api.com: free, no key, city level, 45 requests a minute. Approximate on
 * purpose, like every app's login-activity screen: a mobile network's IP often
 * resolves to the carrier's city, not the phone's. IP_LOCATION_URL overrides
 * the service (a closed port in tests).
 *
 * Private and local addresses (a phone on the same Wi-Fi as the server, the
 * Docker network) have no location, so they are never looked up.
 */
const DEFAULT_URL = 'http://ip-api.com/json';

function normalise(ip) {
  return String(ip || '').trim().replace(/^::ffff:/i, '');
}

/** True for an address the public internet can route — the only kind worth looking up. */
function isPublicIp(raw) {
  const ip = normalise(raw);
  if (!ip) return false;
  if (ip.includes(':')) {
    const v6 = ip.toLowerCase();
    return !(v6 === '::1' || v6.startsWith('fe80') || v6.startsWith('fc') || v6.startsWith('fd'));
  }
  const p = ip.split('.').map(Number);
  if (p.length !== 4 || p.some((n) => !Number.isInteger(n) || n < 0 || n > 255)) return false;
  return !(
    p[0] === 10 || p[0] === 127 || p[0] === 0
    || (p[0] === 172 && p[1] >= 16 && p[1] <= 31)
    || (p[0] === 192 && p[1] === 168)
    || (p[0] === 169 && p[1] === 254)
    || (p[0] === 100 && p[1] >= 64 && p[1] <= 127) // carrier-grade NAT
  );
}

/** "Lahore, Pakistan", or null when it cannot be told. Never throws. */
async function locate(ip, { timeoutMs = 4000 } = {}) {
  if (!isPublicIp(ip)) return null;
  const base = (process.env.IP_LOCATION_URL || DEFAULT_URL).replace(/\/+$/, '');
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetch(`${base}/${encodeURIComponent(normalise(ip))}?fields=status,city,country`,
      { signal: controller.signal });
    const j = await res.json();
    if (j.status !== 'success') return null;
    return [j.city, j.country].filter(Boolean).join(', ') || null;
  } catch {
    return null;
  } finally {
    clearTimeout(timer);
  }
}

module.exports = { locate, isPublicIp };
