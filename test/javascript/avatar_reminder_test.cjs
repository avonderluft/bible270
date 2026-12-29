const test = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const { runInNewContext } = require('node:vm');

const template = readFileSync(resolve(__dirname, '../../app/views/bible270/shared/_avatar_reminder.html.erb'), 'utf8');
const source = template.replace(/<%[\s\S]*?%>/g, '').match(/<script[^>]*>([\s\S]*?)<\/script>/)[1];
const week = 7 * 24 * 60 * 60 * 1000;
const store = (entries = new Map()) => ({ getItem: (key) => entries.get(key), setItem: (key, value) => entries.set(key, value) });

function page({ localStorage = store(), sessionStorage = store(), reader = '/plan/profile:1', hidden = false, preview = false } = {}) {
  const events = new Map();
  let now = week * 100;
  let otherDialog = false;
  const dialog = {
    open: false, openings: 0, dataset: { b270AvatarReminder: reader },
    showModal() { this.open = true; this.openings++; }, close() { this.open = false; }
  };
  const document = {
    hidden, documentElement: { hasAttribute: () => preview },
    querySelector(selector) {
      if (selector === 'dialog[open]') return dialog.open || otherDialog;
      if (selector.endsWith('[open]')) return dialog.open ? dialog : null;
      return dialog;
    },
    addEventListener: (event, callback) => events.set(event, callback)
  };
  const window = { localStorage, sessionStorage };
  const load = () => events.get('turbo:load')();
  runInNewContext(source, { window, document, Date: { now: () => now } });
  return { dialog, load, advance: (ms) => { now += ms; }, cache: () => events.get('turbo:before-cache')(),
    visible: () => { document.hidden = false; events.get('visibilitychange')(); },
    setOtherDialog: (value) => { otherDialog = value; } };
}

test('first visit shows the reminder; dismissing and Turbo navigation do not repeat it for seven days', () => {
  const browser = page();
  assert.equal(browser.dialog.openings, 1);
  browser.cache();
  assert.equal(browser.dialog.open, false);
  browser.advance(week - 1);
  browser.load();
  assert.equal(browser.dialog.openings, 1);
  browser.advance(1);
  browser.load();
  assert.equal(browser.dialog.openings, 2);
});

test('cooldown survives reloads and is separate for other readers and mounts', () => {
  const localStorage = store();
  assert.equal(page({ localStorage }).dialog.open, true);
  assert.equal(page({ localStorage }).dialog.open, false);
  assert.equal(page({ localStorage, reader: '/plan/profile:2' }).dialog.open, true);
  assert.equal(page({ localStorage, reader: '/another-plan/profile:1' }).dialog.open, true);
});

test('blocked local storage falls back to session storage, then to memory', () => {
  const blocked = { getItem() { throw new Error('blocked'); }, setItem() { throw new Error('blocked'); } };
  const sessionStorage = store();
  assert.equal(page({ localStorage: blocked, sessionStorage }).dialog.open, true);
  assert.equal(page({ localStorage: blocked, sessionStorage }).dialog.open, false);
  const browser = page({ localStorage: blocked, sessionStorage: blocked });
  assert.equal(browser.dialog.open, true);
  browser.cache();
  browser.load();
  assert.equal(browser.dialog.openings, 1);
});

test('hidden tabs, Turbo previews, and another open dialog do not consume the reminder', () => {
  const localStorage = store();
  assert.equal(page({ localStorage, preview: true }).dialog.open, false);
  const browser = page({ localStorage, hidden: true });
  assert.equal(browser.dialog.open, false);
  browser.setOtherDialog(true);
  browser.visible();
  assert.equal(browser.dialog.open, false);
  browser.setOtherDialog(false);
  browser.load();
  assert.equal(browser.dialog.open, true);
});
