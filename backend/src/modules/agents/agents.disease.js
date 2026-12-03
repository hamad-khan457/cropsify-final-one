/**
 * Agent 1 — disease response (SRS ER27, and the end of M3 FE-3's loop).
 *
 *   "CNN diagnosis is complete, high-severity disease is detected → the system
 *    generates an urgent alert, notifies the landowner with the diagnosis
 *    summary, and pre-fills a treatment task suggestion for the manager."
 *
 * Event-driven: scan.service calls onScanRecorded() right after a scan is saved.
 * The rules are stated, not learned, and every one leans towards doing nothing:
 *
 *  - only a scan filed against a parcel (a task belongs to a parcel);
 *  - only status 'danger' — the phone's keyword rule for blights, rots, rusts,
 *    viruses (disease_detection_service.dart), not a model output;
 *  - only at or above the admin's low-confidence threshold (FR6.6) — below it
 *    the scan screen already withholds treatment and refers to the helpline;
 *  - never on a crop mismatch: crop conditioning makes a wrong crop a confident
 *    wrong answer (ScanResultModel.openTopCrop), and the phone says when;
 *  - one open entry per disease per parcel: a second scan of the same rust
 *    joins the problem already being treated instead of a second task.
 *
 * A scan taken for a satellite investigation task ("scan this zone") is also
 * noted on that task's history, whatever it found — that note is what closes
 * the satellite → photo → diagnosis loop the SRS describes.
 *
 * Never throws into the scan's path: the diagnosis is saved and returned to the
 * phone even if every step here fails.
 */
const repo = require('./agents.repository');
const riskService = require('../risks/risk.service');
const taskService = require('../tasks/task.service');
const notifications = require('../notifications/notification.service');
const settings = require('../settings/settings.service');
const { managersOfParcel } = require('../parcels/parcel.access');
const { karachiDate } = require('../weather/weather.service');

const DAY_MS = 24 * 60 * 60 * 1000;
/** A confident danger result is treated within a day — the same due date the scan screen sets. */
const TREATMENT_DUE_DAYS = 1;

/** risk_type is VARCHAR(50); the raw label (crop__disease) is the stable key. */
const riskTypeFor = (rawLabel) => String(rawLabel || 'unknown').toLowerCase().slice(0, 50);

const pct = (n) => `${Math.round(Number(n))}%`;

/** Should the agent act? Returns null when yes, otherwise the reason it holds back. */
function holdBackReason(scan, { threshold, cropMismatch }) {
  if (!scan.parcel_id) return 'no parcel';
  if (scan.status !== 'danger') return `status ${scan.status}`;
  if (Number(scan.confidence) < threshold) return `confidence below ${threshold}%`;
  if (cropMismatch) return 'crop mismatch';
  return null;
}

/** What the task and the Risk Log say: the evidence, with how sure the scan was. */
function evidence(scan) {
  const lines = [
    `On-device scan: ${scan.disease} at ${pct(scan.confidence)} confidence`
      + `${scan.crop ? ` on ${scan.crop}` : ' (crop not declared)'}.`,
  ];
  const others = (Array.isArray(scan.top5) ? scan.top5 : []).slice(1, 3)
    .filter((c) => c && c.disease && c.confidence != null);
  if (others.length) {
    lines.push(`Also possible: ${others.map((c) => `${c.disease} (${pct(c.confidence)})`).join(', ')}.`);
  }
  lines.push('Open the scan on this task for the treatment steps; record what was applied when you '
    + 'finish, and re-scan in a week.');
  return lines.join('\n');
}

/**
 * React to one saved scan.
 *
 * @param scan  the saved row: id, parcel_id, user_id, disease, raw_label, confidence, status, crop, top5
 * @param opts  { cropMismatch, forTask } — forTask is the task row the scan was taken for
 * @returns {Promise<{action, risk_id, task_id, message}|null>} what the phone is told
 */
async function onScanRecorded(scan, { cropMismatch = false, forTask = null, now = new Date() } = {}) {
  try {
    if (!(await settings.get('disease_agent_enabled'))) return null;

    const threshold = await settings.get('scan_low_confidence_pct');
    const held = holdBackReason(scan, { threshold, cropMismatch });
    const satelliteTask = forTask && forTask.source === 'satellite' ? forTask : null;

    if (held) {
      if (!satelliteTask) return null;
      // The patch was looked at and the model did not confirm a disease there.
      // That is evidence too: the stress is more likely water or nutrients.
      const finding = scan.status === 'healthy'
        ? `the leaf read healthy (${pct(scan.confidence)})`
        : `${scan.disease} at ${pct(scan.confidence)} — not confirmed (${held})`;
      await taskService.addAgentNote(satelliteTask.id, {
        action: 'zone_scanned',
        note: `Disease scan of the patch: ${finding}. No treatment task was raised; if the patch `
          + 'stays stressed, check water and nutrients.',
      });
      return { action: 'noted', risk_id: null, task_id: null,
               message: 'Filed on the satellite task: no disease confirmed in this patch.' };
    }

    const riskType = riskTypeFor(scan.raw_label);
    const existing = await riskService.findOpen(scan.parcel_id, 'disease', riskType);
    if (existing) {
      if (satelliteTask) {
        await taskService.addAgentNote(satelliteTask.id, {
          action: 'zone_scanned',
          note: `Disease scan of the patch: ${scan.disease} at ${pct(scan.confidence)}. Already being `
            + 'treated under an open disease task on this parcel.',
        });
      }
      return { action: 'already_open', risk_id: existing.id, task_id: existing.task_id,
               message: `${scan.disease} is already being treated on this parcel — no second task.` };
    }

    const [parcel, managers] = await Promise.all([
      repo.parcelBasics(scan.parcel_id),
      managersOfParcel(scan.parcel_id),
    ]);
    if (!parcel) return null;

    const detail = evidence(scan);
    const risk = await riskService.recordAndAssign({
      parcelId: scan.parcel_id,
      source: 'disease',
      riskType,
      severity: 'high',
      headline: `${scan.disease} detected on ${parcel.name}`.slice(0, 200),
      detail,
      details: {
        scanId: scan.id, disease: scan.disease, rawLabel: scan.raw_label,
        confidence: Number(scan.confidence), crop: scan.crop || null,
        thresholdPct: threshold,
        satelliteTaskId: satelliteTask?.id || null,
      },
      actionTaken: managers.length
        ? 'Urgent alert to the landowner; treatment task assigned to the parcel\'s manager.'
        : 'Urgent alert to the landowner; treatment task created, but no manager is assigned yet.',
      // One a day per disease per parcel even if two scans race past findOpen.
      dedupeKey: `disease:${riskType}:${karachiDate(now)}`,
    }, {
      taskTitle: `Treat ${scan.disease}`,
      taskInstructions: detail,
      priority: 'high',
      dueAt: new Date(now.getTime() + TREATMENT_DUE_DAYS * DAY_MS),
      scanId: scan.id,
    });
    if (!risk) {
      // Logged already today (a parallel scan, or one resolved earlier today).
      return null;
    }

    // ER27's urgent alert, with the diagnosis summary. The person who scanned
    // already knows; everyone else who answers for the parcel is told.
    const audience = [parcel.owner_id].filter((id) => id && id !== scan.user_id);
    await notifications.notifyMany(audience, 'disease_detected', {
      title: `${parcel.name}: ${scan.disease} detected`,
      body: `${pct(scan.confidence)} confidence on an on-device scan. `
        + (managers.length ? 'A treatment task has gone to the manager.'
          : 'No manager is assigned to treat it yet.'),
      entityType: 'task',
      entityId: risk.task_id || null,
    });

    if (satelliteTask) {
      await taskService.addAgentNote(satelliteTask.id, {
        action: 'zone_scanned',
        note: `Disease scan of the patch: ${scan.disease} at ${pct(scan.confidence)}. A treatment `
          + 'task was raised for it.',
      });
    }

    return {
      action: 'treatment_task',
      risk_id: risk.id,
      task_id: risk.task_id || null,
      message: risk.task_id
        ? (managers.length
          ? 'Treatment task sent to the manager and the landowner alerted.'
          : 'Treatment task created — no manager is assigned to this parcel yet.')
        : 'Logged in the Risk Log and the landowner alerted.',
    };
  } catch (err) {
    console.error('[agents.disease] failed for scan', scan?.id, err.message);
    return null;
  }
}

module.exports = { onScanRecorded, holdBackReason, evidence, riskTypeFor, TREATMENT_DUE_DAYS };
