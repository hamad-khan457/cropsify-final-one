const service = require('./notification.service');
const { success } = require('../../utils/response.utils');

async function list(req, res, next) {
  try {
    const limit = Math.min(parseInt(req.query.limit, 10) || 20, 100);
    const offset = parseInt(req.query.offset, 10) || 0;
    const { items, unreadCount } = await service.list(req.user.sub, {
      unreadOnly: req.query.unreadOnly === 'true',
      limit,
      offset,
    });
    return success(res, { notifications: items, unreadCount, limit, offset }, 'Notifications fetched');
  } catch (err) { next(err); }
}

async function unreadCount(req, res, next) {
  try {
    return success(res, { unreadCount: await service.unreadCount(req.user.sub) });
  } catch (err) { next(err); }
}

async function markRead(req, res, next) {
  try {
    const notification = await service.markRead(req.params.id, req.user.sub);
    return success(res, { notification }, 'Notification marked as read');
  } catch (err) { next(err); }
}

async function markAllRead(req, res, next) {
  try {
    const updated = await service.markAllRead(req.user.sub);
    return success(res, { updated }, 'All notifications marked as read');
  } catch (err) { next(err); }
}

module.exports = { list, unreadCount, markRead, markAllRead };
