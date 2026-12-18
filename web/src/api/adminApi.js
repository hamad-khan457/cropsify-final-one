import api from './axios';

export const adminApi = {
  getStats: async () => {
    const { data } = await api.get('/admin/stats');
    return data.data.stats;
  },

  listUsers: async (params = {}) => {
    const { data } = await api.get('/admin/users', { params });
    return data.data; // { users, pagination }
  },

  getUserById: async (id) => {
    const { data } = await api.get(`/admin/users/${id}`);
    return data.data.user;
  },

  // FR10.7: reason is required both ways; the server emails it to the user.
  setUserStatus: async (id, isActive, reason) => {
    const { data } = await api.patch(`/admin/users/${id}/status`, { isActive, reason });
    return data.data.user;
  },

  // M10 FE-1: several accounts at once, one reason; each is audited and emailed.
  bulkSetUserStatus: async (userIds, isActive, reason) => {
    const { data } = await api.post('/admin/users/bulk-status', { userIds, isActive, reason });
    return data.data;
  },

  // M10 FE-1: account recovery — a reset link or code to the account's own email.
  sendRecovery: async (id, method, reason) => {
    const { data } = await api.post(`/admin/users/${id}/recovery`, { method, reason });
    return { ...data.data, message: data.message };
  },

  // Billing & plan: Pro without payment, or taken back (landowners only).
  setUserPlan: async (id, pro) => {
    const { data } = await api.put(`/admin/users/${id}/plan`, { pro });
    return data.data.billing;
  },

  // The AI farm agent: its runs with every step, and "simulate trigger".
  getAgentRuns: async (params = {}) => {
    const { data } = await api.get('/admin/agents/runs', { params });
    return data.data; // { runs, enabled, live }
  },
  getAgentRun: async (id) => {
    const { data } = await api.get(`/admin/agents/runs/${id}`);
    return data.data.run; // the run with its steps and actions
  },
  simulateAgentTrigger: async ({ parcelId, trigger, values, reason }) => {
    const { data } = await api.post('/admin/agents/simulate', { parcelId, trigger, values, reason });
    return data.data; // { runId, live }
  },

  // Manager payouts: landowner -> Cropsify (Safepay) -> manager (payout rail).
  // view: attention | in_progress | completed | awaiting | failed | all
  listPayouts: async (params = {}) => {
    const { data } = await api.get('/admin/payouts', { params });
    return data.data; // { items, total, page, limit, counts }
  },
  getPayout: async (id) => {
    const { data } = await api.get(`/admin/payouts/${id}`);
    return data.data; // { transfer, events, accountUsed, currentAccount, owner, manager, actions }
  },
  retryPayout: async (id, note) => {
    const { data } = await api.post(`/admin/payouts/${id}/retry`, { note: note || undefined });
    return data.data;
  },
  payPayoutManually: async (id, { reference, note, slipAttachmentId }) => {
    const { data } = await api.post(`/admin/payouts/${id}/manual`,
      { reference, note: note || undefined, slipAttachmentId: slipAttachmentId || undefined });
    return data.data;
  },
  resolvePayout: async (id, note) => {
    const { data } = await api.post(`/admin/payouts/${id}/resolve`, { note });
    return data.data;
  },
  // Email the manager or the landowner about this payout; it changes nothing else.
  emailPayout: async (id, { to, message }) => {
    const { data } = await api.post(`/admin/payouts/${id}/email`, { to, message });
    return data.data;
  },
  // Worker wage payouts: landowner (or manager) -> Cropsify (Safepay) -> each worker.
  // One row per worker line. view: attention | in_progress | completed | cash | awaiting | all
  listWagePayouts: async (params = {}) => {
    const { data } = await api.get('/admin/wage-payouts', { params });
    return data.data; // { items, total, page, limit, counts, requestIssues }
  },
  getWagePayout: async (lineId) => {
    const { data } = await api.get(`/admin/wage-payouts/${lineId}`);
    return data.data; // { line, request, events, accountUsed, currentAccount, currentFlags, owner, manager, worker, actions }
  },
  // On a line held for a flagged account this is "release": support checked the account.
  retryWagePayout: async (lineId, note) => {
    const { data } = await api.post(`/admin/wage-payouts/${lineId}/retry`, { note: note || undefined });
    return data.data;
  },
  payWagePayoutManually: async (lineId, { reference, note, slipAttachmentId }) => {
    const { data } = await api.post(`/admin/wage-payouts/${lineId}/manual`,
      { reference, note: note || undefined, slipAttachmentId: slipAttachmentId || undefined });
    return data.data;
  },
  resolveWagePayout: async (lineId, note) => {
    const { data } = await api.post(`/admin/wage-payouts/${lineId}/resolve`, { note });
    return data.data;
  },
  // A request-level issue: money that arrived for a checkout already replaced.
  resolveWageRequest: async (requestId, note) => {
    const { data } = await api.post(`/admin/wage-payouts/requests/${requestId}/resolve`, { note });
    return data.data.request;
  },

  // A photo or PDF of the transfer the admin made by hand; returns its id.
  uploadPayoutSlip: async (file) => {
    const form = new FormData();
    form.append('kind', 'payout_slip');
    form.append('file', file);
    const { data } = await api.post('/attachments', form, { headers: { 'Content-Type': 'multipart/form-data' } });
    return data.data.attachment.id;
  },

  // Manager salary scale: monthly salary by parcel-area band, versioned.
  getSalaryScale: async () => {
    const { data } = await api.get('/admin/manager-salary-scale');
    return data.data; // { current, history }
  },

  publishSalaryScale: async (bands, note) => {
    const { data } = await api.post('/admin/manager-salary-scale', { bands, note });
    return data.data; // { scale, reratedAssignments }
  },

  // NFR-S5: the admin audit trail, newest first.
  getAuditLog: async (params = {}) => {
    const { data } = await api.get('/admin/audit', { params });
    return data.data; // { entries, pagination }
  },

  // ── Content moderation (FE-2) ──────────────────────────────────────────────
  moderationQueue: async (params = {}) => {
    const { data } = await api.get('/admin/moderation/reports', { params });
    return data.data; // { reports, summary, pagination }
  },

  /** action: dismiss | warn | hide. Hiding sets hidden_at; nothing is deleted. */
  resolveReport: async (id, action, reason) => {
    const { data } = await api.post(`/admin/moderation/reports/${id}/resolve`, { action, reason });
    return data.data.report;
  },

  /** decision: uphold | overturn. Overturning a hide restores the content. */
  decideAppeal: async (id, decision, reason) => {
    const { data } = await api.post(`/admin/moderation/reports/${id}/appeal-decision`, { decision, reason });
    return data.data.report;
  },

  /** A reported photo or recording, as an object URL (the file needs the admin's token). */
  attachmentUrl: async (attachmentId) => {
    const { data } = await api.get(`/attachments/${attachmentId}/file`, { responseType: 'blob' });
    return URL.createObjectURL(data);
  },

  // ── System configuration (FE-3) ────────────────────────────────────────────
  getSettings: async () => {
    const { data } = await api.get('/admin/settings');
    return data.data.settings;
  },

  updateSetting: async (key, value, reason) => {
    const { data } = await api.put(`/admin/settings/${key}`, { value, reason });
    return data.data.setting;
  },

  settingHistory: async (key) => {
    const { data } = await api.get('/admin/settings/history', { params: { key } });
    return data.data.history;
  },

  /** Configured or missing, and a live check. Never a key's value. */
  integrations: async () => {
    const { data } = await api.get('/admin/settings/integrations', { timeout: 30_000 });
    return data.data.integrations;
  },

  // ── Announcements (FR10.14) ────────────────────────────────────────────────
  announcements: async () => {
    const { data } = await api.get('/admin/announcements');
    return data.data.announcements;
  },

  publishAnnouncement: async (body) => {
    const { data } = await api.post('/admin/announcements', body, { timeout: 60_000 });
    return data; // { message, data: { announcement, notified } }
  },

  endAnnouncement: async (id, reason) => {
    const { data } = await api.post(`/admin/announcements/${id}/end`, { reason });
    return data.data.announcement;
  },

  // ── Export & scheduled reports (FE-9, FR10.5) ──────────────────────────────
  /** Downloads the file and saves it under the name the server chose. */
  exportData: async ({ dataset, from, to, format = 'csv' }) => {
    const res = await api.get('/admin/export', {
      params: { dataset, from: from || undefined, to: to || undefined, format },
      responseType: 'blob',
      timeout: 60_000,
    });
    const name = /filename="([^"]+)"/.exec(res.headers['content-disposition'] || '')?.[1]
      || `cropsify-${dataset}.${format}`;
    const url = URL.createObjectURL(res.data);
    const a = document.createElement('a');
    a.href = url;
    a.download = name;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
    return { name, rows: Number(res.headers['x-row-count'] ?? 0) };
  },

  reportSchedules: async () => {
    const { data } = await api.get('/admin/report-schedules');
    return data.data.schedules;
  },

  createReportSchedule: async (body) => {
    const { data } = await api.post('/admin/report-schedules', body);
    return data.data.schedule;
  },

  disableReportSchedule: async (id, reason) => {
    const { data } = await api.post(`/admin/report-schedules/${id}/disable`, { reason });
    return data.data.schedule;
  },
};