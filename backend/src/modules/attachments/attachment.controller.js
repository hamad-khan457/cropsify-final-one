const service = require('./attachment.service');
const { success } = require('../../utils/response.utils');

/** Parse a coordinate that arrived as a multipart form field (always a string). */
function optionalNumber(value) {
  if (value === undefined || value === null || value === '') return null;
  const n = Number(value);
  return Number.isFinite(n) ? n : null;
}

async function upload(req, res, next) {
  try {
    const attachment = await service.upload(req.user.sub, req.file, {
      kind: req.body.kind,
      clientLat: optionalNumber(req.body.lat),
      clientLng: optionalNumber(req.body.lng),
      clientCapturedAt: req.body.capturedAt || null,
    });
    return success(res, { attachment }, 'File uploaded', 201);
  } catch (err) { next(err); }
}

async function getOne(req, res, next) {
  try {
    const attachment = await service.getForUser(req.params.id, req.user.sub);
    return success(res, { attachment });
  } catch (err) { next(err); }
}

async function download(req, res, next) {
  try {
    const { attachment, absolutePath } = await service.getFileForUser(req.params.id, req.user.sub);
    res.type(attachment.mime_type);
    // inline: these are photos and receipts to look at, not files to save. The
    // filename is quoted and comes from a column, never straight from a request.
    res.setHeader(
      'Content-Disposition',
      `inline; filename="${String(attachment.original_name || 'file').replace(/["\r\n]/g, '')}"`,
    );
    return res.sendFile(absolutePath, (err) => {
      // The row exists but the bytes are gone — a real fault, not a 404 to hide.
      if (err && !res.headersSent) next(err);
    });
  } catch (err) { next(err); }
}

async function remove(req, res, next) {
  try {
    await service.remove(req.params.id, req.user.sub);
    return success(res, {}, 'Attachment deleted');
  } catch (err) { next(err); }
}

module.exports = { upload, getOne, download, remove };
