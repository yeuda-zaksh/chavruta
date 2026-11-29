'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { load } = require('./load');
const { until } = require('./fakes');

test('בקשת סגירה מהרקע פותחת את דף התוסף ומעבירה את שמות הספרים', async () => {
  const messages = [];
  let first = true;
  const { SyncEngine } = load(['js/sync-engine.js'], {
    Otzaria: {
      on() {}, off() {},
      async call(method, args) {
        if (method === 'reader.getCurrentState') return { success: true, data: { openTabs: [] } };
        if (method === 'workspace.list') return { success: true, data: [] };
        if (method === 'workspace.getActive') return { success: true, data: { name: 'חברותא' } };
        if (method === 'ui.showMessage') messages.push(args);
        return { success: true, data: true };
      },
    },
    Link: { api: {
      setInstance() {}, releaseEngine() {}, publishDesk() {},
      async events() {
        if (!first) return new Promise(() => {});
        first = false;
        return { engineMine: true, paired: true, closePolicy: 'ask', desk: { close: [{ b: 'ברכות' }] } };
      },
    } },
  });
  try {
    SyncEngine.start('background');
    await until(() => messages.some(m => m.tapPayload), 2000);
    const question = messages.find(m => m.tapPayload);
    assert.equal(question.tapOpenPlugin, true);
    assert.deepEqual(Array.from(question.tapPayload.deskCloses), ['ברכות']);
  } finally { SyncEngine.stop(); }
});

for (const partial of [false, true]) test('סגירת כמה ספרים מהסוף להתחלה; כשל חלקי=' + partial, async () => {
  const closed = [];
  const { SyncEngine } = load(['js/sync-engine.js'], {
    Otzaria: {
      async call(method, args) {
        if (method === 'reader.getCurrentState') return {
          success: true, data: { openTabs: [
            { type: 'book', bookId: 'ברכות' }, { type: null }, { type: 'book', bookId: 'שבת' },
          ] },
        };
        if (method === 'reader.closeTab') {
          closed.push(args.index);
          if (partial && args.index === 0) return { success: false };
        }
        return { success: true, data: true };
      },
    },
  });
  assert.equal(await SyncEngine.closeBooksByName(['ברכות', 'שבת']), !partial);
  assert.deepEqual(closed, [2, 0]);
});

function engineHarness(opts) {
  const calls = [];
  const published = [];
  const desks = [];
  let listener = null;
  let onCount = 0;
  let served = false;
  const { SyncEngine } = load(['js/sync-engine.js'], {
    Otzaria: {
      on(_n, fn) { onCount++; listener = fn; }, off() { listener = null; },
      async call(method) {
        calls.push(method);
        if (method === 'reader.getCurrentRef') return { success: true, data: { currentBookId: 'b', currentIndex: 1 } };
        if (method === 'reader.getCurrentState') {
          if (opts.slowState) await new Promise((r) => setTimeout(r, 60));
          return { success: true, data: { openTabs: [{ type: 'book', bookId: 'b', index: 1 }] } };
        }
        if (method === 'workspace.list') return { success: true, data: [] };
        if (method === 'workspace.getActive') return { success: true, data: { name: 'חברותא' } };
        return { success: true, data: true };
      },
    },
    Link: { api: {
      setInstance() {}, releaseEngine() {},
      async publish(l) { published.push(l); },
      async publishDesk(d) { desks.push(d); },
      async events() {
        if (served) return new Promise(() => {});
        served = true;
        return { engineMine: true, paired: opts.paired, closePolicy: 'ask' };
      },
    } },
  });
  return { SyncEngine, calls, published, desks, emit: (p) => listener && listener(p), get onCount() { return onCount; } };
}

test('PERF-08: an unpaired engine does not listen, publish or scan the desk', async () => {
  const h = engineHarness({ paired: false });
  try {
    h.SyncEngine.start('background');
    await until(() => h.SyncEngine.owner === true, 2000);
    await new Promise((r) => setTimeout(r, 300));
    assert.equal(h.onCount, 0);
    assert.equal(h.published.length, 0);
    assert.equal(h.desks.length, 0);
    assert.ok(!h.calls.includes('reader.getCurrentState'));
    assert.ok(!h.calls.includes('reader.getCurrentRef'));
  } finally { h.SyncEngine.stop(); }
});

test('PERF-08: a paired engine starts with exactly one location publish', async () => {
  const h = engineHarness({ paired: true });
  try {
    h.SyncEngine.start('background');
    await until(() => h.desks.length > 0, 2000);
    await new Promise((r) => setTimeout(r, 200));
    assert.equal(h.published.length, 1);
    assert.equal(h.onCount, 1);
  } finally { h.SyncEngine.stop(); }
});

test('PERF-09: overlapping forced scans share one flight plus one follow-up', async () => {
  const h = engineHarness({ paired: true, slowState: true });
  try {
    h.SyncEngine.start('background');
    await until(() => h.desks.length > 0, 2000);
    const before = h.calls.filter((c) => c === 'reader.getCurrentState').length;
    await Promise.all([h.SyncEngine.rescanDesk(), h.SyncEngine.rescanDesk(), h.SyncEngine.rescanDesk(), h.SyncEngine.rescanDesk()]);
    const after = h.calls.filter((c) => c === 'reader.getCurrentState').length;
    assert.ok(after - before <= 2, 'scans=' + (after - before));
  } finally { h.SyncEngine.stop(); }
});

test('PERF-10: continuous scrolling publishes within maxWait and ends on the last location', async () => {
  const h = engineHarness({ paired: true });
  try {
    h.SyncEngine.start('background');
    await until(() => h.desks.length > 0, 2000);
    h.published.length = 0;
    let i = 0;
    const iv = setInterval(() => h.emit({ currentBookId: 'b', currentIndex: 10 + ++i }), 100);
    await until(() => h.published.length >= 1, 4000);
    clearInterval(iv);
    assert.ok(i < 40, 'published only after events stopped');
    await until(() => h.published.length > 0 && h.published[h.published.length - 1].index === 10 + i, 3000);
    assert.ok(h.published.length < i);
  } finally { h.SyncEngine.stop(); }
});

test('PERF-12: scrolling inside one book does not trigger desk scans', async () => {
  const h = engineHarness({ paired: true });
  try {
    h.SyncEngine.start('background');
    await until(() => h.desks.length > 0, 2000);
    h.emit({ currentBookId: 'b', currentIndex: 2 }); // first sight of the book: may scan
    await new Promise((r) => setTimeout(r, 1000));
    const before = h.calls.filter((c) => c === 'reader.getCurrentState').length;
    for (let i = 0; i < 5; i++) h.emit({ currentBookId: 'b', currentIndex: 5 + i });
    await new Promise((r) => setTimeout(r, 1200));
    assert.equal(h.calls.filter((c) => c === 'reader.getCurrentState').length, before);
  } finally { h.SyncEngine.stop(); }
});
