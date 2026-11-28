import api from './axios';

// Everything here goes to the backend's /admin/agro proxy, which forwards to the
// crop recommendation microservice and stamps the admin's id on every write.
const unwrap = ({ data }) => data.data;
const TRAIN_TIMEOUT_MS = 120_000;
const AMIS_IMPORT_TIMEOUT_MS = 10 * 60_000;   // ~20 pages from a slow government site

export const PROVINCES = [
  'Punjab',
  'Sindh',
  'Khyber Pakhtunkhwa',
  'Balochistan',
  'Gilgit-Baltistan',
  'Azad Jammu & Kashmir',
  'Islamabad Capital Territory',
];

export const agroApi = {
  // M10 FE-4: put back the version an audit entry replaced (a new, audited version).
  restoreAudit:  (id) => api.post(`/admin/agro/audit/${id}/restore`, {}).then(unwrap),
  // ── Pipeline overview & models ─────────────────────────────────────────────
  summary:       () => api.get('/admin/agro/training/summary').then(unwrap),
  listModels:    () => api.get('/admin/agro/training/models').then(unwrap),
  getModel:      (id) => api.get(`/admin/agro/training/models/${id}`).then(unwrap),
  trainModel:    ({ activate, notes }) =>
    api.post('/admin/agro/training/models', { activate, notes: notes || null }, { timeout: TRAIN_TIMEOUT_MS })
      .then(unwrap),
  activateModel: (id) => api.post(`/admin/agro/training/models/${id}/activate`, {}).then(unwrap),

  // ── Training data: yield observations ──────────────────────────────────────
  listYields:   (params) => api.get('/admin/agro/training/yields', { params }).then(unwrap),
  createYield:  (observation) => api.post('/admin/agro/training/yields', { observation }).then(unwrap),
  updateYield:  (id, observation) => api.put(`/admin/agro/training/yields/${id}`, { observation }).then(unwrap),
  deleteYield:  (id) => api.delete(`/admin/agro/training/yields/${id}`, { data: {} }).then(unwrap),
  importYields: (observations) =>
    api.post('/admin/agro/training/yields/import', { observations }, { timeout: TRAIN_TIMEOUT_MS }).then(unwrap),

  // ── Market prices ──────────────────────────────────────────────────────────
  listPrices:  (params) => api.get('/admin/agro/training/prices', { params }).then(unwrap),
  createPrice: (price) => api.post('/admin/agro/training/prices', { price }).then(unwrap),
  updatePrice: (id, price) => api.put(`/admin/agro/training/prices/${id}`, { price }).then(unwrap),
  deletePrice: (id) => api.delete(`/admin/agro/training/prices/${id}`, { data: {} }).then(unwrap),
  importAmisPrices: () =>
    api.post('/admin/agro/training/prices/import-amis', {}, { timeout: AMIS_IMPORT_TIMEOUT_MS }).then(unwrap),

  // ── Knowledge base ─────────────────────────────────────────────────────────
  listCrops:      (params) => api.get('/admin/agro/kb/crops', { params }).then(unwrap),
  getCrop:        (id) => api.get(`/admin/agro/kb/crops/${id}`).then(unwrap),
  updateCrop:     (id, crop) => api.put(`/admin/agro/crops/${id}`, { crop }).then(unwrap),
  listCalendar:   (params) => api.get('/admin/agro/calendar', { params }).then(unwrap),
  updateCalendar: (id, entry) => api.put(`/admin/agro/calendar/${id}`, { entry }).then(unwrap),
  reloadKnowledgeBase: () => api.post('/admin/agro/reload', {}).then(unwrap),
  listAudit:      (params) => api.get('/admin/agro/audit', { params }).then(unwrap),
  zoneCoverage:   () => api.get('/admin/agro/zones/coverage').then(unwrap),

  // ── Rotation rules ─────────────────────────────────────────────────────────
  listRotationRules:  (params) => api.get('/admin/agro/rotation-rules', { params }).then(unwrap),
  createRotationRule: (rule) => api.post('/admin/agro/rotation-rules', { rule }).then(unwrap),
  updateRotationRule: (id, rule) => api.put(`/admin/agro/rotation-rules/${id}`, { rule }).then(unwrap),
  deleteRotationRule: (id) => api.delete(`/admin/agro/rotation-rules/${id}`, { data: {} }).then(unwrap),
};
