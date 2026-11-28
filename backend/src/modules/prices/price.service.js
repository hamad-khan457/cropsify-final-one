/**
 * Market prices, read from the agro service — the store every profit estimate is
 * costed from. No repository: the prices live in the agro service's own schema,
 * and this gateway never reads another service's tables directly.
 */
const { agroRequest, recommendToken } = require('../../utils/agro.client');

async function board({ province } = {}) {
  const { data } = await agroRequest('GET', '/prices', { token: recommendToken(), query: { province } });
  return data;
}

async function history(cropId, { province, days } = {}) {
  const { data } = await agroRequest('GET', `/prices/${encodeURIComponent(cropId)}/history`, {
    token: recommendToken(), query: { province, days },
  });
  return data;
}

async function markets(cropId, { on } = {}) {
  const { data } = await agroRequest('GET', `/prices/${encodeURIComponent(cropId)}/markets`, {
    token: recommendToken(), query: { on },
  });
  return data;
}

module.exports = { board, history, markets };
