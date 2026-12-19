'use strict';

const bridgeBase = 'http://127.0.0.1:19868/v1/';
const maxBatch = 100;

async function desktop(path, data, token) {
  const headers = {'Content-Type': 'application/json'};
  if (token) headers.Authorization = 'Bearer ' + token;
  let response;
  try {
    response = await fetch(bridgeBase + path, {
      method: 'POST', headers, body: JSON.stringify(data),
      credentials: 'omit', redirect: 'error', cache: 'no-store',
      signal: AbortSignal.timeout(14000)
    });
  } catch {
    throw new Error('未收到电脑确认，请打开新版灵感库后重试。');
  }
  if (response.status === 401) {
    if ((await chrome.storage.local.get('token')).token === token)
      await chrome.storage.local.remove('token');
    throw new Error('连接已失效，请重新配对。');
  }
  if (!response.ok) throw new Error(response.status === 403 && path === 'pair'
    ? '连接码无效或已过期，请在电脑端重新生成。'
    : '电脑未确认接收，请检查连接后重试。');
  return response.json().catch(() => {throw new Error('电脑返回了无法识别的结果。');});
}

async function pair(code) {
  if (!/^[a-zA-Z0-9_-]{24}$/.test(code)) throw new Error('请粘贴电脑端生成的 24 位浏览器连接码。');
  const {token} = await desktop('pair', {code});
  if (!/^[a-zA-Z0-9_-]{44}$/.test(token || '')) throw new Error('请核对桌面版与扩展版本。');
  await chrome.storage.local.set({token});
  await chrome.storage.session.remove('report');
}

// Only inspect list candidates after a user action. No background scanning
// or permanent access to the three platforms is needed.
function collectionCandidate(tab) {
  return /^https:\/\/(?:[^/]+\.)?(?:douyin\.com\/user\/|xiaohongshu\.com\/user\/profile\/|bilibili\.com\/(?:\d+\/favlist|account\/fav|favlist))/i.test(tab?.url || '');
}

async function sendWorks(urls) {
  const {token} = await chrome.storage.local.get('token');
  if (!token) throw new Error('请先点灵感库扩展，连接电脑。');
  const {results} = await desktop('capture', {urls}, token);
  if (!Array.isArray(results) || results.length !== urls.length ||
      results.some(item => !['added','exists','pending','failed','invalid','error'].includes(item?.status))) {
    throw new Error('未收到完整的入库回执，请重试。');
  }
  return results;
}

async function inTab(tab, func, ...args) {
  if (!Number.isInteger(tab?.id) || !/^https:\/\/(?:(?:www\.|m\.|jingxuan\.)?douyin\.com|(?:www\.)?iesdouyin\.com|(?:www\.)?xiaohongshu\.com|(?:space\.|www\.|m\.)?bilibili\.com)\//i.test(tab.url || ''))
    throw new Error('请打开抖音、小红书或哔哩哔哩网页。');
  try {
    const [value] = await chrome.scripting.executeScript({target: {tabId:tab.id}, func, args});
    return value.result;
  } catch {
    throw new Error('没有读到当前页面，请等加载完成后重试。');
  }
}

async function saveCurrent(tab) {
  const {items, message} = await inTab(tab, inspectInspirationPage, 'current');
  if (items.length !== 1) throw new Error(message || '请打开单条作品。');
  const [receipt] = await sendWorks([items[0].url]);
  return receipt;
}
