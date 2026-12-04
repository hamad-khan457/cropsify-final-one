const service = require('./agents.service');
const { success } = require('../../utils/response.utils');

const wrap = (fn) => async (req, res, next) => {
  try {
    return await fn(req, res);
  } catch (err) {
    return next(err);
  }
};

const runNow = wrap(async (req, res) => {
  const data = await service.runNow(req.user.sub, req.body.parcelId);
  return success(res, data, data.live ? 'The agent is checking the parcel' : 'The agent is checking the parcel (shadow mode: '
    + 'it records what it would do and changes nothing)', 202);
});

const inbox = wrap(async (req, res) => success(res, await service.inbox(req.user.sub, { parcelId: req.query.parcelId }),
  'Agent inbox fetched'));

const approve = wrap(async (req, res) => success(res, { action: await service.approve(req.user.sub, req.params.id) },
  'Done: the agent\'s proposal was carried out'));

const reject = wrap(async (req, res) => success(res,
  { action: await service.reject(req.user.sub, req.params.id, { note: req.body.note }) }, 'Proposal rejected'));

const listRuns = wrap(async (req, res) => success(res, await service.listRuns(req.query), 'Agent runs fetched'));

const getRun = wrap(async (req, res) => success(res, { run: await service.getRun(req.params.id) }, 'Agent run fetched'));

const simulate = wrap(async (req, res) => success(res, await service.simulate(req.user.sub, req.body),
  'Simulated trigger queued: the run starts within a minute', 202));

module.exports = { runNow, inbox, approve, reject, listRuns, getRun, simulate };
