const service = require('./price.service');
const { success } = require('../../utils/response.utils');

async function board(req, res, next) {
  try {
    const data = await service.board({ province: req.query.province });
    return success(res, data, 'Market prices fetched');
  } catch (err) { next(err); }
}

async function history(req, res, next) {
  try {
    const data = await service.history(req.params.cropId, {
      province: req.query.province, days: req.query.days,
    });
    return success(res, data, 'Price history fetched');
  } catch (err) { next(err); }
}

async function markets(req, res, next) {
  try {
    const data = await service.markets(req.params.cropId, { on: req.query.on });
    return success(res, data, data.quotes.length
      ? 'Mandi quotes fetched'
      : 'No mandi quotes for this crop');
  } catch (err) { next(err); }
}

module.exports = { board, history, markets };
