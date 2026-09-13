const service = require('./scan.service');
const { success } = require('../../utils/response.utils');

async function predict(req, res, next) {
  try {
    const { parcelId, crop } = req.body;
    const scan = await service.submitScan(req.user.sub, parcelId, crop, req.body);
    // Flat shape (not the {success,data} envelope) — the mobile client parses this directly.
    return res.json(scan);
  } catch (err) { next(err); }
}

async function history(req, res, next) {
  try {
    const scans = await service.getHistory(req.user.sub);
    return success(res, { scans }, 'Scan history fetched');
  } catch (err) { next(err); }
}

async function getOne(req, res, next) {
  try {
    const scan = await service.getScanById(req.params.id, req.user.sub);
    return success(res, { scan });
  } catch (err) { next(err); }
}

module.exports = { predict, history, getOne };
