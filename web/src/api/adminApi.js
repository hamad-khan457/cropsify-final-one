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

  setUserStatus: async (id, isActive) => {
    const { data } = await api.patch(`/admin/users/${id}/status`, { isActive });
    return data.data.user;
  },

  // Billing & plan: Pro without payment, or taken back (landowners only).
  setUserPlan: async (id, pro) => {
    const { data } = await api.put(`/admin/users/${id}/plan`, { pro });
    return data.data.billing;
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
};