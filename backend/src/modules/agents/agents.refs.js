/**
 * References for the AI farm agent: p1, t1, u1 instead of ids and names.
 *
 * The language model runs in another service and, behind it, at a model
 * provider. It never needs to know who a person is or what an id is, so it is
 * never told: a run hands out short references as the tools mention records, and
 * resolves them again when the model names one in a write call. A reference the
 * run never handed out resolves to nothing, so the model cannot reach a task or a
 * person it was not shown.
 *
 * One Refs lives for one run (in memory): references mean nothing across runs.
 */
const PREFIX = { parcel: 'p', task: 't', user: 'u' };

class Refs {
  constructor() {
    this.byRef = new Map();      // 't1' -> { kind, id }
    this.byKey = new Map();      // 'task:<uuid>' -> 't1'
    this.counts = { parcel: 0, task: 0, user: 0 };
  }

  /** The reference for a record, handed out on first mention. Null for no id. */
  ref(kind, id) {
    if (!id) return null;
    if (!PREFIX[kind]) throw new Error(`unknown reference kind ${kind}`);
    const key = `${kind}:${id}`;
    if (this.byKey.has(key)) return this.byKey.get(key);
    this.counts[kind] += 1;
    const ref = `${PREFIX[kind]}${this.counts[kind]}`;
    this.byKey.set(key, ref);
    this.byRef.set(ref, { kind, id });
    return ref;
  }

  /** The id behind a reference of this kind, or null (unknown, or another kind). */
  resolve(ref, kind) {
    const hit = this.byRef.get(String(ref ?? '').trim().toLowerCase());
    return hit && hit.kind === kind ? hit.id : null;
  }

  /** Every reference handed out, for the run's record (ids, never names). */
  toJSON() {
    return Object.fromEntries([...this.byRef].map(([ref, { id }]) => [ref, id]));
  }
}

module.exports = { Refs };
