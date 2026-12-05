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
  ai_agent_daily_review:  'AI agent daily review',
  process_agent_runs:     'AI agent runs',
};

export default function SystemHealth() {
  const [jobs, setJobs] = useState(null);
  const [error, setError] = useState(null);

  useEffect(() => {
    insightsApi.jobs().then(setJobs).catch((err) => setError(err.message));
  }, []);

  return (
    <section className="card">
      <div className="flex flex-wrap items-center justify-between gap-4 px-6 py-4 bg-gradient-to-r from-[#EEF6EF] via-[#F6FAF6] to-paper border-b-[1.5px] border-line-soft">
        <div className="min-w-0">
          <div className="heading-pill">
            <span className="heading-pill-icon">
              <PulseIcon className="w-5 h-5" />
            </span>
            <h2 className="heading-pill-text">System health</h2>
          </div>
          <p className="mt-2.5 pl-1 text-[0.96rem] text-muted">Last recorded run of each scheduled job</p>
        </div>
        {jobs && (
          <p className="px-4 py-2 rounded-full bg-paper border-[1.5px] border-forest/20 text-[0.94rem] font-semibold text-forest-deep shadow-[0_2px_0_0_rgba(30,107,63,0.1)]">
            {summarise(jobs)}
          </p>
        )}
      </div>

      <div className="px-6 pb-4">
        {error && <p className="py-4 text-sm text-clay">{error}</p>}
        {!jobs && !error && <p className="py-4 text-sm text-muted">Loading…</p>}

        {jobs && (
          <div className="grid md:grid-cols-2 md:gap-x-10">
            {jobs.map((j) => (
              <div key={j.name} className="flex items-center justify-between gap-3 py-3.5 border-b border-line-soft">
                <div className="min-w-0">
                  <p className="text-[0.92rem] font-medium truncate">{LABELS[j.name] ?? readable(j.name)}</p>
                  <p className="mt-1 text-[0.92rem] text-muted">
                    every {j.everyMinutes} min
                    {j.ageMinutes !== null && ` · last ${formatAge(j.ageMinutes)} ago`}
                  </p>
                </div>
                <Badge variant={variantFor(j)}>
                  {labelFor(j)}
                </Badge>
              </div>
            ))}
          </div>
        )}
      </div>
    </section>
  );
}

// "poll_satellite" -> "Poll satellite", for jobs without a hand-written label.
function readable(name) {
  const words = name.replace(/_/g, ' ');
  return words.charAt(0).toUpperCase() + words.slice(1);
}

// "7 ok · 1 stale · 1 never run", in the order the states first appear.
function summarise(jobs) {
  const counts = new Map();
  for (const j of jobs) {
    const label = labelFor(j);
    counts.set(label, (counts.get(label) ?? 0) + 1);
  }
  return [...counts].map(([label, n]) => `${n} ${label}`).join(' · ');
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

function PulseIcon({ className }) {
  return (
    <svg className={className} fill="none" viewBox="0 0 24 24" stroke="currentColor" strokeWidth={1.8}
         strokeLinecap="round" strokeLinejoin="round">
      <path d="M3 12h4l2.5-6 5 12 2.5-6H21" />
    </svg>
  );
}
