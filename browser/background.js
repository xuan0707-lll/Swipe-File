'use strict';
importScripts('page.js', 'bridge.js');
chrome.storage.local.setAccessLevel({accessLevel: 'TRUSTED_CONTEXTS'});

// Only the desktop app's top-level, short-lived pairing page may ask for
// pairing. The page gets an acknowledgement, never the stored token.
chrome.runtime.onMessageExternal.addListener((request, sender, respond) => {
  const page = 'http://127.0.0.1:19868/connect';
  // Chrome can report the initial document URL after replaceState().
  if (sender.id || sender.frameId !== 0 ||
      sender.origin !== 'http://127.0.0.1:19868' ||
      request?.type !== 'desktop-pair' || typeof request.code !== 'string' ||
      !/^[a-zA-Z0-9_-]{24}$/.test(request.code) ||
      (sender.url !== page && sender.url !== page + '#' + request.code)) return;
  pair(request.code).then(() => respond({ok:true}), () => respond({ok:false}));
  return true;
});

function showNotice(message, error) {
  const anchor = 'inspiration-notice-e64f75';
  const old = document.getElementById(anchor);
  if (old?.dataset.inspirationNotice === '1') old.remove();
  const node = document.createElement('div');
  node.id = anchor;
  node.dataset.inspirationNotice = '1';
  node.style.cssText = 'all:initial; position:fixed; top:28px; left:50%; transform:translateX(-50%); z-index:2147483647; pointer-events:none;';
  const box = document.createElement('div');
  box.style.cssText = 'background:#212329f5; color:white; font:500 14px/1.5 system-ui; padding:10px 18px; border-radius:14px; box-shadow:0 5px 24px #0003';
  box.textContent = message;
  box.setAttribute('role', error ? 'alert' : 'status');
  node.attachShadow({mode:'closed'}).append(box);
  (document.fullscreenElement || document.documentElement).append(node);
  setTimeout(() => node.remove(), 2600);
}

async function onKey(command, tab) {
  if (command !== 'save-current') return;
  if (!tab) [tab] = await chrome.tabs.query({active:true,lastFocusedWindow:true});
  if (!Number.isInteger(tab?.id)) return;
  let message, error = true;
  try {
    if (collectionCandidate(tab)) {
      const page = await inTab(tab, inspectInspirationPage, 'favorites', tab.url);
      if (page?.items?.length || page?.collection) {
        try {
          await chrome.action.openPopup({windowId:tab.windowId});
          return;
        } catch {
          throw new Error('请点工具栏里的灵感库，选择要导入的收藏。');
        }
      }
    }
    const receipt = await saveCurrent(tab);
    message = receipt.message;
    error = !['added','exists','pending'].includes(receipt.status);
  } catch (e) {message = e.message;}
  const tabId = tab.id;
  await Promise.allSettled([
    inTab(tab, showNotice, message, error),
    chrome.action.setTitle({tabId, title:'灵感库 · ' + message}),
    chrome.action.setBadgeBackgroundColor({tabId, color: error ? '#ce342a' : '#1264ce'}),
    chrome.action.setBadgeText({tabId, text: error ? '!' : '✓'})
  ]);
  setTimeout(() => {
    chrome.action.setBadgeText({tabId, text:''}).catch(()=>{});
    chrome.action.setTitle({tabId, title:''}).catch(()=>{});
  }, 3200);
}
chrome.commands.onCommand.addListener(onKey);


// The popup may close when the user switches tabs. Finish a confirmed import
// here and remember counts only, never the contents of the browsing session.
let importing = false;
async function importBatch(urls) {
  if (importing) throw new Error('上一次导入仍在提交，请稍后再试。');
  importing = true;
  const counts = {added:0, exists:0, pending:0, failed:0, invalid:0, error:0};
  const results = [];
  let message = '';
  try {
    for (let i = 0; i < urls.length; i += maxBatch) {
      const batch = await sendWorks(urls.slice(i, i + maxBatch));
      for (const {status} of batch) {
        counts[status]++;
        results.push(status);
      }
    }
  } catch (e) {
    message = e.message;
  } finally {
    importing = false;
  }
  const errors = counts.failed + counts.invalid + counts.error;
  let summary = '已加入 ' + counts.added + ' 条';
  if (counts.exists || counts.pending) summary += '，已保存或排队 ' + (counts.exists + counts.pending) + ' 条';
  if (counts.failed) summary += '，有 ' + counts.failed + ' 条需在电脑端重试';
  if (counts.invalid || counts.error) summary += '，未能导入 ' + (counts.invalid + counts.error) + ' 条';
  if (message) summary += '，还有 ' + (urls.length-results.length) + ' 条未确认。' + message;
  const report = {summary, error:!!message || errors > 0};
  await chrome.storage.session.set({report});
  return {...report, results};
}
chrome.runtime.onMessage.addListener((request, sender, respond) => {
  if (sender.url !== chrome.runtime.getURL('popup.html') ||
      request?.type !== 'import' || !Array.isArray(request.urls) || !request.urls.length) return;
  importBatch(request.urls).then(respond, e => respond({error:true, summary:e.message, results:[]}));
  return true;
});
