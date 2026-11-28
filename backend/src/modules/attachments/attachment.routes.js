const { Router } = require('express');
const multer = require('multer');
const controller = require('./attachment.controller');
const { uploadValidator, attachmentIdValidator } = require('./attachment.validators');
const { validate } = require('../../middleware/validate.middleware');
const { authenticate } = require('../../middleware/auth.middleware');
const { MAX_BYTES } = require('./attachment.storage');
const { idempotent } = require('../../middleware/idempotency.middleware');

const router = Router();

/**
 * Memory storage, not disk: the file type is decided from its leading bytes, so
 * they have to be in hand before anything is written. At a 10MB ceiling and one
 * file per request that is a bounded cost, and it means a rejected upload never
 * touches the filesystem at all.
 */
const upload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: MAX_BYTES, files: 1 },
});

/**
 * Multer rejects an oversized file by throwing before any validator runs, and its
 * error would otherwise surface as a bare 500. Translate it into the same
 * `errors: [{ field, message }]` shape every other failure uses.
 */
function handleUpload(req, res, next) {
  upload.single('file')(req, res, (err) => {
    if (!err) return next();
    if (err instanceof multer.MulterError) {
      const message = err.code === 'LIMIT_FILE_SIZE'
        ? `That file is too large. The limit is ${Math.round(MAX_BYTES / (1024 * 1024))}MB.`
        : err.code === 'LIMIT_FILE_COUNT' || err.code === 'LIMIT_UNEXPECTED_FILE'
          ? 'Upload one file at a time, in a field named "file".'
          : 'That upload could not be read.';
      return next(Object.assign(new Error(message), {
        statusCode: 422,
        errors: [{ field: 'file', message }],
      }));
    }
    return next(err);
  });
}

router.use(authenticate);

// idempotent before handleUpload: a replayed upload is answered without storing the file again.
router.post('/',             idempotent, handleUpload, uploadValidator, validate, controller.upload);
router.get('/:id',           attachmentIdValidator, validate, controller.getOne);
router.get('/:id/file',      attachmentIdValidator, validate, controller.download);
router.delete('/:id',        attachmentIdValidator, validate, controller.remove);

module.exports = router;
