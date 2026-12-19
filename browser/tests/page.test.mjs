import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';

// Simulate Chrome's function serialization. No page APIs other than public DOM
// accessors exist in these fixtures, and no module variables can leak in.
const source = readFileSync(new URL('../page.js', import.meta.url), 'utf8');
const injected = runInNewContext(source + '\ninspectInspirationPage.toString()');
const dy = 'https://www.douyin.com';
const xhs = 'https://www.xiaohongshu.com';
const bili = 'https://www.bilibili.com';

function el(tag, attrs, ...children) {
  const node = {
    tag, attrs, children: children.filter(c => typeof c !== 'string'),
    textContent: children.map(c => c.textContent ?? c).join(''),
    getAttribute(name) { return attrs[name] ?? null; },
    matches(selectors) {
      return selectors.split(',').some(s => {
        s = s.trim();
        if (s[0] === '.') return (attrs.class || '').split(' ').includes(s.slice(1));
        if (s[0] === '#') return attrs.id === s.slice(1);
        if (s.split('[')[0] && s.split('[')[0] !== tag) return false;
        return [...s.matchAll(/\[([\w-]+)(?:(\*?=)"([^"]*)")?\]/g)].every(([, k, op, val]) =>
          k in attrs && (!op || (op === '=' ? attrs[k] === val : attrs[k].includes(val))));
      });
    },
    closest(s) { return this.matches(s) ? this : this.parent?.closest(s) ?? null; },
    contains(n) { return this === n || this.children.some(c => c.contains(n)); },
    querySelectorAll(s) {
      return this.children.flatMap(n => [...(n.matches(s) ? [n] : []), ...n.querySelectorAll(s)]);
    },
    querySelector(s) { return this.querySelectorAll(s)[0] ?? null; },
    checkVisibility() { return attrs.visible !== false && (this.parent?.checkVisibility() ?? true); },
  };
  for (const c of node.children) c.parent = node;
  return node;
}
const a = (href, title = '') => el('a', {href}, title);
const video = (top = 0, paused = false) => Object.assign(el('video', {}), {
  paused, getBoundingClientRect: () => ({top, bottom: top + 600, left: 0, right: 480}),
});
function scan(mode, href, ...children) {
  const document = Object.assign(el('document', {}, ...children), {title: ' 测试  页面 '});
  const result = runInNewContext('(' + injected + ')(mode)', {
    URL, location: {href}, document, mode, innerHeight: 900, innerWidth: 1440,
  });
  assert.equal(typeof result.message, 'string');
  if (!result.items.length) assert.ok(result.message && !result.message.includes('暂时无法读取'));
  return JSON.parse(JSON.stringify(result.items));
}
const current = (...args) => scan('current', ...args).map(item => item.url);
const favorites = (...args) => scan('favorites', ...args);

test('单条详情去掉跟踪参数，抖音弹窗优先，保留分集与小红书访问参数', () => {
  assert.deepEqual(current(dy + '/video/111?modal_id=222'), [dy + '/video/222']);
  assert.deepEqual(current(dy + '/note/123/?from=abc'), [dy + '/note/123']);
  assert.deepEqual(current('https://m.bilibili.com/video/av17?p=2&share=abc#top'), [bili + '/video/av17?p=2']);
  for (const path of ['search_result', 'discovery/item', 'explore']) {
    assert.deepEqual(current(xhs + '/' + path + '/abc987?xsec_token=abc%2B1&share=hi&xsec_source=demo'),
      [xhs + '/explore/abc987?xsec_token=abc%2B1&xsec_source=demo']);
  }
});

test('来源不明确、冒充域名、冲突参数、普通推荐列表都不提交', () => {
  for (const url of ['https://www.douyin.com.example.com/video/12', 'http://www.douyin.com/video/12',
    'https://user@www.douyin.com/video/12', dy + ':333/video/123', dy + '/video/12?modal_id=abc',
    dy + '/?modal_id=1&modal_id=2', bili + '/video/BV123?p=0', bili + '/video/BV123?p=1&p=2',
    xhs + '/explore', xhs + '/search_result?keyword=test', bili + '/']) {
    assert.deepEqual(current(url, a('/video/BV1'), a('/explore/abcdef')), []);
  }
});

test('抖音推荐流只读取屏内唯一播放中的作品，切换或暂停时不猜测', () => {
  const card = (id, ...children) => el('div', {'data-e2e': 'feed-active-video', 'data-aweme-id': id}, ...children);
  assert.deepEqual(current(dy, card('11', video(-900)), card('22', video()), card('33', video(0, true))),
    [dy + '/video/22']);
  assert.deepEqual(current(dy, card('11', video()), card('22', video())), []);
  assert.deepEqual(current(dy, card('11', video(0, true))), []);
  assert.deepEqual(current(dy, card('11', video(), a('/video/22'))), []);
  assert.deepEqual(current(dy, el('div', {'data-e2e': 'feed-video'}, video(), a('/video/555'))),
    [dy + '/video/555']);
});

test('抖音推荐流区分当前视频和卡片下面的推荐链接', () => {
  const item = el('section', {'data-e2e-vid': '333'}, video(), a('/video/333'),
    el('div', {class:'recommend-list'}, a('/video/444')));
  assert.deepEqual(current(dy, el('main', {class:'recommend-feed'}, item)), [dy + '/video/333']);
});

test('小红书弹窗只提取对应作品，保留授权链接，忽略背景和推荐链接', () => {
  const panel = el('div', {id: 'noteContainer', 'data-note-id': '12aa'},
    el('div', {class: 'recommend-list'}, a('/explore/999')), a('/explore/12aa?xsec_token=xyz'));
  assert.deepEqual(current(xhs + '/explore', a('/explore/888'), panel),
    [xhs + '/explore/12aa?xsec_token=xyz']);
});

test('收藏模式拒绝普通主页、点赞列表、详情页', () => {
  for (const url of [dy + '/user/self', dy + '/user/self?showTab=like', xhs + '/user/profile/abc', xhs + '/explore/123']) {
    assert.deepEqual(favorites(url, a('/explore/12'), a('/video/123')), []);
  }
  assert.deepEqual(favorites(bili + '/', a('/video/BV123')), []);
  assert.deepEqual(favorites(dy + '/user/self?showTab=favorite&modal_id=11', a('/video/22')), []);
});

test('抖音收藏保持原顺序并去重，不含其他平台和推荐区', () => {
  assert.deepEqual(favorites(dy + '/user/self?showTab=favorite',
    el('main', {}, a('/video/17'), a('/video/17?tracking=1', '标题'), a('/note/5', '图文'),
      el('aside', {}, a('/video/18')), el('div', {class:'recommend'}, a('/video/12')),
      a(xhs + '/explore/abc'), a('javascript:void(0)'), a('https://attacker.invalid/video/22'))),
    [{url: dy + '/video/17', title: '标题'}, {url: dy + '/note/5', title: '图文'}]);
});

test('小红书只读取打开的收藏面板，合并封面与标题链接，保留 xsec_token', () => {
  const root = el('section', {id:'userCollectedFeeds'},
    el('section', {class:'note-item'}, a('/explore/abc'), el('span', {class:'title'}, ' 标题  A '),
      a('/discovery/item/abc?xsec_token=sample')), el('div', {visible:false}, a('/explore/12')));
  assert.deepEqual(favorites(xhs + '/user/profile/aaa', root, a('/explore/eee')),
    [{url:xhs + '/explore/abc?xsec_token=sample', title:'标题 A'}]);
  assert.deepEqual(favorites(xhs + '/user/profile/aaa', el('button', {'aria-selected':'true'}, '收藏 26'),
    el('main', {}, a('/explore/11', '作品'))), [{url: xhs + '/explore/11', title: '作品'}]);
});

test('小红书个人主页的作品卡片链接有效，侧栏收藏入口不会把用户发布页当作收藏列表', () => {
  const url = xhs + '/user/profile/ab12';
  const list = el('main', {}, a('/user/profile/abcd/12aa?xsec_source=pc_user&xsec_token=test', '作品'));
  const active = () => el('button', {class:'reds-tab-item-active'}, '收藏');
  assert.deepEqual(favorites(url, el('aside', {}, active()), list), []);
  assert.deepEqual(favorites(url, active(), list), [
    {url: xhs + '/explore/12aa?xsec_token=test&xsec_source=pc_user', title:'作品'}]);
});

test('B 站收藏按分集区分同一视频，跳过隐藏卡片和侧栏', () => {
  assert.deepEqual(favorites('https://space.bilibili.com/42/favlist?fid=56',
    el('main', {}, a('//www.bilibili.com/video/BV17/?p=2'), a(bili + '/video/BV17?p=1'),
      a(bili + '/video/BV17?p=1&tracking=abc'),
      el('aside', {}, a(bili + '/video/BV45')), el('div', {'aria-hidden':'true'}, a(bili + '/video/BV37')))),
    [{url: bili + '/video/BV17?p=2', title: ''}, {url: bili + '/video/BV17?p=1', title: ''}]);
});

test('只滚动收藏内层，不越过当前收藏夹翻页', () => {
  const original = 'https://space.bilibili.com/42/favlist?fid=56';
  let clicks = 0;
  const next = Object.assign(el('button', {}, '下一页'), {click() { clicks++; }});
  const list = Object.assign(el('section', {class:'fav-list-main'}, a(bili + '/video/BV17')), {
    scrollTop: 0, clientHeight: 320, scrollHeight: 700,
    scrollTo(options) {
      assert.equal(options.behavior, 'instant');
      this.scrollTop = options.top;
    },
  });
  const document = el('document', {}, el('main', {}, list, el('div', {class:'pagination'}, next)));
  const action = (mode, href) => runInNewContext('(' + injected + ')(mode, original)', {
    mode, href, URL, original, document, location:{href}, getComputedStyle: () => ({overflowY:'auto'}),
  });
  assert.equal(action('scroll',original).moved, true);
  assert.ok(list.scrollTop > 0);
  assert.equal(action('next',original + '&pn=2').moved, true);
  assert.equal(clicks, 1);
  assert.equal(action('next',original.replace('56','57')).items.length, 0);
  next.attrs.href = original.replace('56','57');
  assert.equal(action('next', original).moved, false);
  delete next.attrs.href;
  for (const cls of ['be-pager-disabled', 'vui_button--disabled']) {
    next.attrs.class = cls;
    assert.equal(action('next', original).moved, false);
  }
  delete next.attrs.class;
  next.attrs.disabled = '';
  assert.equal(action('next', original).moved, false);
  assert.equal(clicks, 1);
});
