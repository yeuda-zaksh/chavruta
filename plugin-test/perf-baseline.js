'use strict';

// PERF-01: cheap, repeatable resource counters for the JS side.
// Usage: node --expose-gc plugin-test/perf-baseline.js   (prints JSON; no assertions)
// Pair with docs/performance.md for the device-level (CPU/PSS) protocol.

const { load } = require('./load');
const { RemoteHub, RemoteProtocol: P } = load(['js/remote/sha256.js', 'js/remote/protocol.js', 'js/remote/hub.js']);

(async () => {
  let timers = 0;
  const hub = new RemoteHub({
    deviceId: 'baseline',
    transport: { send: () => Promise.resolve(true), retarget: () => {} },
    timers: {
      setTimeout: () => ++timers, clearTimeout: () => { timers--; },
      setInterval: () => 1, clearInterval: () => {},
    },
  });
  await hub.setRoom('baseline');
  await hub.publishLocalDesk([], {});
  const t0 = process.hrtime.bigint();
  for (let i = 0; i < 1000; i++) {
    await hub.publishLocalDesk([{ b: 'book-' + i, i: 0 }], {});
    await hub.publishLocalDesk([], {});
  }
  const cycleMs = Number(process.hrtime.bigint() - t0) / 1e6;
  const abort = new Promise(() => {});
  let subscriptions = 0;
  const then = abort.then.bind(abort);
  abort.then = (...a) => { subscriptions++; return then(...a); };
  if (global.gc) global.gc();
  const heap0 = process.memoryUsage().heapUsed;
  for (let i = 0; i < 20000; i++) {
    const w = hub.waitForChange(25000, abort);
    hub.wake();
    await w;
  }
  if (global.gc) global.gc();
  const heapMiB = (process.memoryUsage().heapUsed - heap0) / 1048576;
  console.log(JSON.stringify({
    node: process.version,
    deskCap: P.MAX_TRACKED_TABS,
    deskRetained: hub._desk.size,
    activeWaiters: hub._waiters.length,
    activeTimers: timers,
    abortSubscriptions: subscriptions,
    heapGrowthMiB: Number(heapMiB.toFixed(2)),
    openCloseCycles1000Ms: Number(cycleMs.toFixed(1)),
  }, null, 2));
})();
