'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { load } = require('./load');
const { PhoneView } = load(['js/phone.js']);

const view = (phone, more) => PhoneView.describe({ paired: true, peers: [], phone, ...more });

test('לכל מצב שהמתאם מדווח יש הסבר, ולכל פעולה יש כפתור', () => {
  const dart = fs.readFileSync(path.join(__dirname, '../companion/lib/phone_link.dart'), 'utf8');
  const states = [...dart.match(/phoneStates = \{([\s\S]*?)\};/)[1].matchAll(/^\s*'(\w+)'/gm)].map((m) => m[1]);
  assert.ok(states.length > 10);
  const fallback = view({ state: 'starting' }).title;
  for (const state of states) {
    const shown = view({ state });
    if (state !== 'starting') assert.notEqual(shown.title, fallback, state);
    for (const action of shown.actions) assert.ok(PhoneView.labels[action], action);
  }
});

test('בשיחה: קוד חסר, קוד שונה וחיבור תקין נראים אחרת', () => {
  assert.match(view({ state: 'incall' }, { paired: false }).title, /חסר קוד/);
  assert.match(view({ state: 'incall', peer: true, rejected: 3 }).title, /אינו זהה/);
  assert.equal(view({ state: 'incall', peer: true, rejected: 3 }, { peers: [{}] }).kind, 'ok');
});

test('מתאם ישן, בלי דיווח על טלפון', () => {
  assert.match(PhoneView.describe({ paired: true, peers: [] }).title, /לעדכן/);
});

test('ניקוי מספר לחיוג', () => {
  assert.equal(PhoneView.cleanNumber(' 00-0000 (000) '), '000000000');
  for (const bad of ['', 'abc', '12', '*21*050#', '1;2']) assert.equal(PhoneView.cleanNumber(bad), '');
});
