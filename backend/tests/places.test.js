/**
 * Place search for the parcel map: Photon behind our own endpoint.
 *
 * Never touches the network — the provider's answers are recorded fixtures, and
 * tests/setup.js points PLACES_API_BASE at a closed port so an unplanned call
 * fails at once.
 */
const request = require('supertest');
const app = require('../src/app');
const { pool } = require('../src/config/database');
const { signAccessToken } = require('../src/utils/jwt.utils');
const provider = require('../src/modules/places/places.provider');
const service = require('../src/modules/places/places.service');

const searchFixture = require('./fixtures/photon-search.json');   // q = "kot add"
const reverseFixture = require('./fixtures/photon-reverse.json'); // a road in Rawalpindi

let user;

beforeAll(async () => {
  const { rows } = await pool.query(
    `INSERT INTO users (full_name, email, password_hash, role, is_verified)
     VALUES ('places test', $1, 'x', 'landowner', TRUE) RETURNING id, role, email`,
    [`places-${Date.now()}@example.test`],
  );
  const u = rows[0];
  user = { id: u.id, token: signAccessToken({ sub: u.id, role: u.role, email: u.email }) };
});

afterAll(async () => {
  if (user?.id) await pool.query('DELETE FROM users WHERE id = $1', [user.id]);
  await pool.end();
});

beforeEach(() => {
  service.clearCache();
  jest.restoreAllMocks();
});

const get = (path) => request(app).get(path).set('Authorization', `Bearer ${user.token}`);

describe('normalising Photon results', () => {
  const places = provider.normaliseAll(searchFixture);

  it('names each place with where it is, most specific first', () => {
    const tehsil = places.find((p) => p.name === 'Kot Addu Tehsil');
    expect(tehsil.subtitle).toBe('Kot Addu District, Punjab');
    expect(tehsil.kind).toBe('region');
    // "Kot Addu District" → "Kot Addu": the name crop plans and weather match on.
    expect(tehsil.district).toBe('Kot Addu');
  });

  it('knows a town from a landmark from a road', () => {
    expect(places.find((p) => p.name === 'Kot Addu').kind).toBe('city');
    expect(places.find((p) => p.name === 'Kot Addu Power Plant').kind).toBe('landmark');
    expect(provider.kindOf({ osm_key: 'highway', osm_value: 'primary' })).toBe('road');
    expect(provider.kindOf({ osm_key: 'place', osm_value: 'village' })).toBe('village');
  });

  it('turns the extent into a box the map can fit, and reads the point as lat/lon', () => {
    const plant = places.find((p) => p.name === 'Kot Addu Power Plant');
    expect(plant.bbox.south).toBeLessThan(plant.bbox.north);
    expect(plant.bbox.west).toBeLessThan(plant.bbox.east);
    // Pakistan, not the Indian Ocean: lat ~30, lon ~71.
    expect(plant.lat).toBeCloseTo(30.44, 1);
    expect(plant.lon).toBeCloseTo(70.98, 1);
  });

  it('a town is its own area; a landmark is in its town', () => {
    expect(places.find((p) => p.name === 'Kot Addu').area).toBe('Kot Addu');
    expect(places.find((p) => p.name === 'Kot Addu Power Plant').area).toBe('Kot Addu');
  });

  it('a district is its own district', () => {
    const district = places.find((p) => p.name === 'Kot Addu District');
    expect(district.district).toBe('Kot Addu');
    expect(district.area).toBeNull();
  });

  it('Islamabad has no district level in OSM, so the territory stands in', () => {
    const mosque = provider.normalise({
      properties: { osm_key: 'amenity', osm_value: 'place_of_worship', name: 'Faisal Mosque',
                    district: 'Zone III', state: 'Islamabad Capital Territory' },
      geometry: { coordinates: [73.0377, 33.7295] },
    });
    expect(mosque.district).toBe('Islamabad');
    expect(mosque.area).toBe('Zone III');
  });

  it('drops a second copy of the same place', () => {
    const twice = { features: [searchFixture.features[0], searchFixture.features[0]] };
    expect(provider.normaliseAll(twice)).toHaveLength(1);
  });

  it('reads a reverse lookup', () => {
    const place = provider.normaliseAll(reverseFixture)[0];
    expect(place.name).toBe('Defence Road');
    expect(place.kind).toBe('road');
    expect(place.district).toBe('Rawalpindi');
    // "Rawalpindi City Tehsil" is how OSM names the town; a person says "Rawalpindi".
    expect(place.area).toBe('Rawalpindi');
  });
});

describe('GET /places/search', () => {
  it('returns places for a partial query, biased to the map', async () => {
    const spy = jest.spyOn(provider, 'search')
      .mockResolvedValue(provider.normaliseAll(searchFixture));

    const res = await get('/api/v1/places/search?q=kot%20add&lat=30.44&lon=70.98');
    expect(res.status).toBe(200);
    expect(res.body.data.places[0]).toEqual(expect.objectContaining({
      name: expect.any(String), subtitle: expect.any(String), kind: expect.any(String),
      lat: expect.any(Number), lon: expect.any(Number),
    }));
    expect(spy).toHaveBeenCalledWith('kot add', expect.objectContaining({ lat: 30.4, lon: 71 }));
  });

  it('asks the provider once for the same words, however often they are typed', async () => {
    const spy = jest.spyOn(provider, 'search').mockResolvedValue([]);
    await get('/api/v1/places/search?q=Kot%20Add');
    await get('/api/v1/places/search?q=kot%20%20add');
    expect(spy).toHaveBeenCalledTimes(1);
  });

  it('does not search on a single character', async () => {
    const spy = jest.spyOn(provider, 'search').mockResolvedValue([]);
    const res = await get('/api/v1/places/search?q=k');
    expect(res.status).toBe(200);
    expect(res.body.data.places).toEqual([]);
    expect(spy).not.toHaveBeenCalled();
  });

  it('refuses an empty query or a nonsense point, on the field', async () => {
    const empty = await get('/api/v1/places/search?q=');
    expect(empty.status).toBe(422);
    expect(empty.body.errors.map((e) => e.field)).toContain('q');

    const off = await get('/api/v1/places/search?q=multan&lat=200');
    expect(off.status).toBe(422);
    expect(off.body.errors.map((e) => e.field)).toContain('lat');
  });

  it('says plainly when the geocoder is down', async () => {
    // No mock: the provider hits the closed port tests/setup.js configured.
    const res = await get('/api/v1/places/search?q=multan');
    expect(res.status).toBe(502);
    expect(res.body.message).toMatch(/unavailable/);
  });

  it('needs a signed-in user', async () => {
    expect((await request(app).get('/api/v1/places/search?q=multan')).status).toBe(401);
  });
});

describe('GET /places/reverse', () => {
  it('names the nearest place to a point', async () => {
    jest.spyOn(provider, 'reverse').mockResolvedValue(provider.normaliseAll(reverseFixture)[0]);
    const res = await get('/api/v1/places/reverse?lat=33.5311&lon=73.0728');
    expect(res.status).toBe(200);
    expect(res.body.data.place.name).toBe('Defence Road');
  });

  it('answers null, not an error, where nothing is named', async () => {
    jest.spyOn(provider, 'reverse').mockResolvedValue(null);
    const res = await get('/api/v1/places/reverse?lat=25.0&lon=65.0');
    expect(res.status).toBe(200);
    expect(res.body.data.place).toBeNull();
  });

  it('needs both coordinates', async () => {
    const res = await get('/api/v1/places/reverse?lat=33.5');
    expect(res.status).toBe(422);
    expect(res.body.errors.map((e) => e.field)).toContain('lon');
  });
});
