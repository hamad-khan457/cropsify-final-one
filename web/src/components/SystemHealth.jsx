import { useEffect, useState } from 'react';
import { insightsApi } from '../api/insightsApi';
import Badge from '../components/ui/Badge';

/**
 * System health (FR10.2).
 *
 * Reports what the scheduler **actually did**, not what it is configured to do.
 * The mockup shows a panel reading "Satellite pipeline · Scheduled 04:00" — a
 * line like that is decoration unless something checks. Every row here comes
 * from a real `job_runs` record, and a job whose last run is more than twice its
 * interval old is called stale rather than left for an admin to work out from a
 * timestamp.
 *
 * A job that has never run says so plainly. In development the scheduler is off
 * under NODE_ENV=test, so "never run" is the honest and expected answer there.
 */
const LABELS = {
  escalate_overdue_tasks: 'Overdue task escalation',
  spawn_recurring_tasks:  'Recurring tasks',
  auto_check_out_workers: 'End-of-day checkout',
  poll_weather:           'Weather polling',
  reschedule_for_weather: 'Weather calendar reschedules',
  suggest_activities:     'Calendar task suggestions',
  daily_briefings:        'Morning briefings',
  push_announcements:     'Announcement push',
  send_scheduled_reports: 'Scheduled reports',
};

export default function SystemHealth() {
  const [jobs, setJobs] = useState(null);
  const [error, setError] = useState(null);

  useEffect(() => {
    insightsApi.jobs().then(setJobs).catch((err) => setError(err.message));
  }, []);

  return (
    <div className="bg-white rounded-xl border border-gray-200 p-5">
      <div className="mb-4">
        <h2 className="font-semibold text-gray-900">System health</h2>
        <p className="text-xs text-gray-400 mt-0.5">
          Last recorded run of each scheduled job
        </p>
      </div>

      {error && <p className="text-sm text-red-600">{error}</p>}
      {!jobs && !error && <p className="text-sm text-gray-400">Loading…</p>}

      {jobs && (
        <div className="divide-y divide-gray-100">
          {jobs.map((j) => (
            <div key={j.name} className="flex items-center justify-between py-2.5">
              <div className="min-w-0">
                <p className="text-sm text-gray-800 truncate">{LABELS[j.name] ?? j.name}</p>
                <p className="text-xs text-gray-400">
                  every {j.everyMinutes} min
                  {j.ageMinutes !== null && ` · last ${formatAge(j.ageMinutes)} ago`}
                </p>
              </div>
              <Badge variant={variantFor(j)} dot>
                {labelFor(j)}
              </Badge>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

function variantFor(job) {
  if (job.switchedOff) return 'gray';
  if (job.status === 'failed') return 'red';
  if (job.status === 'never run') return 'gray';
  return job.stale ? 'amber' : 'green';
}

function labelFor(job) {
  // Switched off in System settings: not a fault, and not to be read as one.
  if (job.switchedOff) return 'switched off';
  if (job.status === 'failed') return 'failed';
  if (job.status === 'never run') return 'never run';
  return job.stale ? 'stale' : 'ok';
}

function formatAge(minutes) {
  if (minutes < 60) return `${minutes}m`;
  if (minutes < 1440) return `${Math.floor(minutes / 60)}h`;
  return `${Math.floor(minutes / 1440)}d`;
}
