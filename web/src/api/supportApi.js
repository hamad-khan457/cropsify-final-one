import api from './axios';

/** The Cropsify team's side of Help & support: the request queue and the FAQ editor. */
export const supportApi = {
  queue: async (params = {}) => {
    const { data } = await api.get('/admin/support/tickets', { params });
    return data.data; // { tickets, total, summary }
  },

  ticket: async (id) => {
    const { data } = await api.get(`/admin/support/tickets/${id}`);
    return data.data;
  },

  reply: async (id, body) => {
    const { data } = await api.post(`/admin/support/tickets/${id}/messages`, { body });
    return data.data;
  },

  resolve: async (id, note) => {
    const { data } = await api.post(`/admin/support/tickets/${id}/resolve`, note ? { note } : {});
    return data.data;
  },

  /** A photo on a request, as an object URL (the file needs the admin's token). */
  photoUrl: async (attachmentId) => {
    const { data } = await api.get(`/attachments/${attachmentId}/file`, { responseType: 'blob' });
    return URL.createObjectURL(data);
  },

  faqs: async () => {
    const { data } = await api.get('/admin/support/faqs');
    return data.data.faqs;
  },

  createFaq: async (faq) => {
    const { data } = await api.post('/admin/support/faqs', faq);
    return data.data;
  },

  updateFaq: async (id, faq) => {
    const { data } = await api.put(`/admin/support/faqs/${id}`, faq);
    return data.data;
  },
};
