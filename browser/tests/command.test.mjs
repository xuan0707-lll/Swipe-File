import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createContext, runInContext, runInNewContext} from 'node:vm';
import {setImmediate} from 'node:timers/promises';

const read = file => readFileSync(new URL('../' + file, import.meta.url), 'utf8');
const manifest = JSON.parse(read('manifest.json'));
const video = 'https://www.douyin.com/video/123';
const receipt = (status, message) => ({results: [{status, message}]});

test('网页收藏默认使用 Control + Shift + Y，无需剪贴板权限', () => {
  assert.deepEqual(manifest.commands['save-current'].suggested_key, {
    default: 'Ctrl+Shift+Y', mac: 'MacCtrl+Shift+Y',
  });
  assert.ok(!manifest.permissions.some(p => p.startsWith('clipboard')));
});

// Load the registered service worker and serialize injected functions just as
// Chrome does. Neither context has real browser, clipboard or network access.
function browser(url, respond, links = []) {
  const tabs = new Map();
  const calls = {requests: [], badges: [], titles: [], notices: [], popups: [], clipboard: 0};
  const timers = [];
  const notices = new Map();
  const navigator = {
    get clipboard() {
      calls.clipboard++;
      throw Error('Unexpected clipboard access');
    },
  };
  const page = tabId => ({
    title: '本地测试',
    querySelector: () => null,
    querySelectorAll: selector => selector === 'a[href]' ? links.map(href => ({
      getAttribute: key => key === 'href' ? href : null,
      closest: () => null, querySelector: () => null,
    })) : [],
    getElementById: id => notices.get(tabId)?.id === id ? notices.get(tabId) : null,
    createElement: () => ({
      dataset: {}, style: {},
      setAttribute(key, value) { this[key] = value; },
      attachShadow() { return {append: box => { this.box = box; }}; },
      remove() { if (notices.get(tabId) === this) notices.delete(tabId); },
    }),
    documentElement: {append(node) {
      notices.set(tabId, node);
      const {box} = node;
      calls.notices.push({role: box.role, message: box.textContent});
    }},
  });
  let onCommand;
  const chrome = {
    commands: {onCommand: {addListener(fn) { onCommand = fn; }}},
    runtime: {onMessage: {addListener() {}}, onMessageExternal: {addListener() {}}},
    storage: {local: {setAccessLevel() {}, get: async () => ({token: 'test'})}},
    scripting: {async executeScript({target, func, args}) {
      const href = tabs.get(target.tabId);
      if (!href) throw Error('Wrong tab');
      const result = runInNewContext('(' + func.toString() + ')(...args)', {
        args, URL, document: page(target.tabId), navigator, location: {href}, setTimeout() {},
      });
      return [{result}];
    }},
    action: {
      async setTitle({title}) { calls.titles.push(title); },
      async setBadgeText({text}) { calls.badges.push(text); },
      async setBadgeBackgroundColor() {},
      async openPopup({windowId}) { calls.popups.push(windowId); },
    },
  };
  const worker = createContext({
    chrome, navigator, AbortSignal, setTimeout(fn) { timers.push(fn); },
    async fetch(endpoint, {method, body}) {
      calls.requests.push({endpoint, method, body: JSON.parse(body)});
      return respond();
    },
    importScripts(...files) {
      for (const file of files) runInContext(read(file), worker, {filename: file});
    },
  });
  runInContext(read(manifest.background.service_worker), worker);
  assert.ok(manifest.commands['save-current']);
  return {
    calls, timers,
    visible: (id = 7) => notices.get(id)?.box.textContent,
    press(href = url, id = 7) {
      tabs.set(id, href);
      return onCommand('save-current', {id, windowId: 4, url: href});
    },
  };
}

function deferredBrowser() {
  const replies = [];
  const b = browser(video, () => ({ok: true, json: () => new Promise(done => replies.push(done))}));
  return {...b, replies};
}

test('快捷键只提交当前作品，不读取剪贴板，收到完整回执后才显示成功提示', async () => {
  let confirm;
  const response = new Promise(resolve => { confirm = resolve; });
  const b = browser(video + '?modal_id=456&from=feed', () => ({ok: true, json: () => response}));
  const pending = b.press();
  await setImmediate();
  assert.deepEqual(b.calls.requests, [{
    endpoint: 'http://127.0.0.1:19868/v1/capture', method: 'POST',
    body: {urls: ['https://www.douyin.com/video/456']},
  }]);
  // A successful HTTP status alone does not confirm a queue entry.
  assert.deepEqual(b.calls.notices, []);
  assert.deepEqual(b.calls.badges, []);
  assert.deepEqual(b.calls.titles, []);
  confirm(receipt('added', '已加入待处理'));
  await pending;
  assert.deepEqual(b.calls.notices, [{role: 'status', message: '已加入待处理'}]);
  assert.deepEqual(b.calls.badges, ['✓']);
  assert.match(b.calls.titles[0], /已加入待处理/);
  assert.equal(b.calls.clipboard, 0);
});

test('断线、无效回执和入队失败时，网页和工具栏均不能提示成功', async () => {
  for (const respond of [
    () => { throw Error('offline'); },
    () => ({ok: false, status: 503}),
    () => ({ok: true, json: async () => ({results: []})}),
    () => ({ok: true, json: async () => receipt('unknown', '已加入待处理')}),
    () => ({ok: true, json: async () => receipt('error', '写入失败')}),
  ]) {
    const b = browser(video, respond);
    await b.press();
    assert.equal(b.calls.requests.length, 1);
    assert.deepEqual(b.calls.badges, ['!']);
    assert.equal(b.calls.notices.length, 1);
    const [{role, message}] = b.calls.notices;
    assert.equal(role, 'alert');
    assert.ok(message);
    assert.doesNotMatch(message, /已加入|已入库/);
    assert.deepEqual(b.calls.titles, ['灵感库 · ' + message]);
  }
});

test('在有作品或仍在加载的收藏夹按快捷键只打开预览', async () => {
  for (const links of [[], ['/video/123', '/video/456']]) {
    const b = browser('https://www.douyin.com/user/self?showTab=favorite', null, links);
    await b.press();
    assert.deepEqual(b.calls.popups, [4]);
    assert.deepEqual(b.calls.requests, []);
    assert.deepEqual(b.calls.notices, []);
    assert.deepEqual(b.calls.badges, []);
    assert.equal(b.calls.clipboard, 0);
  }
});

test('再按快捷键时清除旧提示，上一条的计时器不能清掉新回执', async () => {
  const b = deferredBrowser();
  const first = b.press();
  await setImmediate();
  b.replies[0](receipt('added', '已加入待处理'));
  await first;
  assert.equal(b.visible(), '已加入待处理');
  const second = b.press('https://www.douyin.com/video/456');
  await setImmediate();
  assert.equal(b.calls.badges.at(-1), '');
  assert.equal(b.calls.titles.at(-1), '');
  assert.equal(b.visible(), undefined);
  b.replies[1](receipt('error', '写入失败'));
  await second;
  b.timers[0]();
  assert.equal(b.calls.badges.at(-1), '!');
  assert.equal(b.calls.titles.at(-1), '灵感库 · 写入失败');
  assert.equal(b.visible(), '写入失败');
  b.timers[1]();
  assert.equal(b.calls.badges.at(-1), '');
  assert.equal(b.calls.titles.at(-1), '');
});

test('连续收藏两条作品都发往电脑，迟到的成功回执不能覆盖新错误', async () => {
  const b = deferredBrowser();
  const next = 'https://www.douyin.com/video/456';
  const first = b.press();
  await setImmediate();
  const second = b.press(next);
  await setImmediate();
  assert.deepEqual(b.calls.requests.map(r => r.body.urls), [[video], [next]]);
  b.replies[1](receipt('error', '写入失败'));
  await second;
  b.replies[0](receipt('added', '已加入待处理'));
  await first;
  assert.deepEqual(b.calls.badges, ['!']);
  assert.deepEqual(b.calls.titles, ['灵感库 · 写入失败']);
  assert.deepEqual(b.calls.notices, [{role: 'alert', message: '写入失败'}]);
});

test('不同标签页的回执互不干扰', async () => {
  const b = deferredBrowser();
  const first = b.press(video, 8);
  await setImmediate();
  const second = b.press('https://www.bilibili.com/video/BV123', 9);
  await setImmediate();
  b.replies[1](receipt('pending', '已在队列中'));
  await second;
  b.replies[0](receipt('error', '写入失败'));
  await first;
  assert.equal(b.visible(8), '写入失败');
  assert.equal(b.visible(9), '已在队列中');
});
