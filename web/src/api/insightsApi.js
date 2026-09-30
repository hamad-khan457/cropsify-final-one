import api from './axios';

/**
 * Platform-wide oversight (FR10.2, FR10.5, FR10.6, FR10.7).
 *
 * Separate from the landowner-facing reports on purpose: those scope to the
 * caller's own parcels and return nothing for an admin, who owns none. These
 * span every account, which is why they sit behind `authorize('admin')` on the
 * server — the role gate is the only thing between a manager and every
 * landowner's finances, so nothing here is reachable from the mobile app.
 *
 * All read-only. The panel oversees; it does not reach into a farm and change it.
 */
export const insightsApi = {
  /** FR10.6: how work is flowing across the platform. */
  tasks: async (params = {}) => {
    const { data } = await api.get('/admin/insights/tasks', { params });
    return data.data;
  },

  /** FR10.7: spending, budget pressure and flagged claims across every account. */
  finance: async (params = {}) => {
    const { data } = await api.get('/admin/insights/finance', { params });
    return data.data;
  },

  /** FR10.5: what exists on the platform right now. */
  activity: async () => {
    const { data } = await api.get('/admin/insights/activity');
    return data.data;
  },

  /**
   * FR10.2: what the scheduler actually did.
   *
   * Reports the last real run per job, not the configured interval — a panel
   * that claims a pipeline is healthy without reading anything is decoration.
   */
  jobs: async () => {
    const { data } = await api.get('/admin/insights/jobs');
    return data.data.jobs;
  },
};
