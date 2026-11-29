import { DurableObject } from 'cloudflare:workers';

/** כמה הודעות אחרונות החדר זוכר, כדי שמי שמתחבר באיחור יקבל את המצב. */
const KEEP = 100;
const MAX_BODY = 8 * 1024;
const MAX_WAIT_S = 25;
/** PERF-06: תקרה לממתינים פעילים בחדר; מעבר לה הוותיק ביותר משוחרר (מחזיר רשימה ריקה). */
const MAX_WAITERS = 32;

/** PERF-07: קורא גוף בזרימה עם מונה bytes אמיתי; null אם חרג מהתקציב. */
async function readBounded(request, limit) {
  const declared = Number.parseInt(request.headers.get('Content-Length') ?? '', 10);
  if (Number.isFinite(declared) && declared > limit) return null;
  if (!request.body) return '';
  const reader = request.body.getReader();
  const chunks = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > limit) {
      await reader.cancel().catch(() => {});
      return null;
    }
    chunks.push(value);
  }
  const all = new Uint8Array(total);
  let at = 0;
  for (const c of chunks) {
    all.set(c, at);
    at += c.byteLength;
  }
  return new TextDecoder().decode(all);
}

/**
 * חדר אחד. ההודעות נשמרות בזיכרון בלבד: אם החדר נפלט, הלקוחות משדרים
 * מחדש את השולחן והנוכחות מעצמם (ראו `deskResyncInterval` במתאם).
 */
export class Room extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.seq = 0;
    this.log = []; // [{ n, body }]
    this.waiters = new Set();
  }

  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname.endsWith('/send')) return this.send(request);
    return this.poll(url, request.signal);
  }

  async send(request) {
    const body = await readBounded(request, MAX_BODY);
    if (body === null || body.length === 0) {
      return new Response(JSON.stringify({ error: 'size' }), { status: 413 });
    }
    this.seq += 1;
    this.log.push({ n: this.seq, body });
    if (this.log.length > KEEP) this.log.splice(0, this.log.length - KEEP);
    for (const wake of this.waiters) wake();
    this.waiters.clear();
    return new Response(JSON.stringify({ next: this.seq }), {
      headers: { 'Content-Type': 'application/json' },
    });
  }

  collect(since) {
    return this.log.filter((m) => m.n > since);
  }

  async poll(url, signal) {
    // since=-1 (או חסר) = "אני חדש": מתחילים מההודעה הבאה ולא מהיסטוריה.
    const raw = Number.parseInt(url.searchParams.get('since') ?? '-1', 10);
    const since = Number.isFinite(raw) && raw >= 0 ? raw : this.seq;
    const wait = Math.min(
      Math.max(Number.parseInt(url.searchParams.get('wait') ?? '0', 10) || 0, 0),
      MAX_WAIT_S,
    );

    let found = this.collect(since);
    if (found.length === 0 && wait > 0) {
      await new Promise((resolve) => {
        const done = () => {
          clearTimeout(timer);
          this.waiters.delete(done);
          signal?.removeEventListener('abort', done);
          resolve();
        };
        const timer = setTimeout(done, wait * 1000);
        if (signal?.aborted) return done();
        signal?.addEventListener('abort', done, { once: true });
        this.waiters.add(done);
        while (this.waiters.size > MAX_WAITERS) {
          this.waiters.values().next().value();
        }
      });
      found = this.collect(since);
    }

    return new Response(
      JSON.stringify({ next: this.seq, messages: found.map((m) => m.body) }),
      { headers: { 'Content-Type': 'application/json;charset=UTF-8', 'Cache-Control': 'no-store' } },
    );
  }
}
