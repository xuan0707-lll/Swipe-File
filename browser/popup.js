'use strict';
const $ = id => document.getElementById(id);
const works = new Map();
let tab, loading = false, stopRequested = false, submitting = false;
let lastChecked = null, manual = false;

function notice(text = '', error = false) {
  $('notice').hidden = !text;
  $('notice').classList.toggle('error', error);
  $('notice').textContent = text;
}
function panel(id, canGoBack = true) {
  for (const key of ['pairing', 'home', 'collection']) $(key).hidden = id !== key;
  $('connect').hidden = id !== 'home';
  $('back').hidden = id === 'home' || !canGoBack;
  notice();
}

async function showLibrary() {
  // Clicking the extension on a favorites page is already a request to preview.
  // Never scroll the site, send a URL or create a job just by opening the panel.
  if (collectionCandidate(tab)) {
    try {
      const page = await inTab(tab,inspectInspirationPage,'favorites',tab.url);
      if (page.items.length) {
        showList(page.items);
        const {report} = await chrome.storage.session.get('report');
        if (report?.error && !$('collection').hidden && !submitting && !manual && !loading)
          notice('上次导入 · ' + report.summary, true);
        return;
      }
      if (page.collection) {
        panel('home');
        notice(page.message,true);
        return;
      }
    } catch { /* Manual preview remains available if the tab is loading. */ }
  }
  panel('home');
  const {report} = await chrome.storage.session.get('report');
  if (report && !$('home').hidden) notice('上次导入 · ' + report.summary, report.error);
}
async function init() {
  [tab] = await chrome.tabs.query({active: true, currentWindow: true});
  const commands = await chrome.commands.getAll();
  $('shortcut').textContent = commands.find(x => x.name === 'save-current')?.shortcut || '未设置快捷键';
  const {token} = await chrome.storage.local.get('token');
  if (token) await showLibrary();
  else panel('pairing', false);
}

$('code').oninput = event => {
  if (event.inputType === 'insertFromPaste' && /^[a-zA-Z0-9_-]{24}$/.test($('code').value.trim()))
    $('pairing').requestSubmit();
};
$('pairing').onsubmit = async event => {
  event.preventDefault();
  if ($('pair').disabled) return;
  $('pair').disabled = $('code').disabled = true;
  try {
    await pair($('code').value.trim());
    $('code').value = '';
    await showLibrary();
    if (!$('home').hidden) notice('配对成功。打开作品页即可收藏。');
  } catch(e) {notice(e.message,true);}
  finally {$('pair').disabled = $('code').disabled = false;}
};
$('connect').onclick = () => panel('pairing');
$('back').onclick = () => panel('home');
$('single').onclick = async () => {
  $('single').disabled = true;
  try {
    const r = await saveCurrent(tab);
    notice(r.message, !['added','exists','pending'].includes(r.status));
  } catch (e) {notice(e.message,true);}
  finally {$('single').disabled = false;}
};

function available() {return [...works.values()].filter(w => !w.box.disabled);}
function visible() {return available().filter(w => w.li.isConnected);}
function selection() {
  const checked = available().filter(w => w.box.checked);
  // Once the user starts ticking boxes (or submits), deselecting the last
  // one must never turn a second click into an import of everything else.
  return manual || checked.length ? checked : visible();
}
function updateSelection() {
  const pool = visible();
  const n = pool.filter(w => w.box.checked).length;
  const chosen = selection().length;
  const filter = $('filter').value.trim();
  $('total').textContent = '已读取 ' + works.size + ' 条';
  $('count').textContent = !available().length ? '均已处理' :
    manual ? '已选 ' + chosen + ' 条' + (chosen > n ? '（含其他筛选结果 ' + (chosen-n) + ' 条）' : '') :
    filter ? '找到 ' + pool.length + ' 条' : '可逐条勾选';
  $('scope').textContent = filter ? '全选匹配项' : '全选';
  $('all').checked = n > 0 && n === pool.length;
  $('all').indeterminate = n > 0 && n < pool.length;
  $('all').disabled = !pool.length || submitting;
  $('submit').disabled = !chosen || loading || submitting;
  const action = manual ? '导入已选' : filter ? '导入匹配项' : '全部导入';
  $('submit').textContent = submitting ? '正在提交…' : chosen ? action + '（' + chosen + ' 条）' :
    available().length ? '请选择要导入的作品' : '已完成提交';
  $('filter').disabled = submitting;
  $('more').disabled = submitting || stopRequested;
  $('back').disabled = submitting || loading;
  $('works').inert = submitting;
  if (!loading) $('progress').textContent = manual ?
    '只提交勾选的作品。按住 Shift 可以连续选择。' :
    filter ? '仅导入标题匹配的作品。' : '只导入当前读到的作品，点下方按钮才会排队。';
}
$('all').onchange = () => {
  manual = true;
  lastChecked = null;
  for (const {box} of visible()) box.checked = $('all').checked;
  updateSelection();
};
function filterList() {
  const query = $('filter').value.trim().toLowerCase();
  const view = [...works.values()].filter(w => w.text.title.toLowerCase().includes(query));
  $('works').replaceChildren(...view.map(w => w.li));
  lastChecked = null;
  updateSelection();
}
$('filter').oninput = () => {filterList(); $('works').scrollTop = 0;};

function append(items) {
  const fragment = document.createDocumentFragment();
  const query = $('filter').value.trim().toLowerCase();
  for (const item of items) {
    const parsed = new URL(item.url);
    const id = parsed.hostname === 'www.xiaohongshu.com' ? parsed.pathname.toLowerCase() :
      parsed.hostname === 'www.bilibili.com' && parsed.search === '?p=1' ? parsed.origin + parsed.pathname : item.url;
    const old = works.get(id);
    if (old) {
      if (parsed.searchParams.has('xsec_token')) old.url = item.url;
      continue;
    }
    const li = document.createElement('li'), label = document.createElement('label');
    const box = document.createElement('input'), text = document.createElement('span');
    box.type = 'checkbox';
    box.onclick = event => {
      manual = true;
      if (event.shiftKey && lastChecked) {
        const boxes = visible().map(w => w.box);
        const a = boxes.indexOf(lastChecked), b = boxes.indexOf(box);
        if (a >= 0 && b >= 0) for (const elt of boxes.slice(Math.min(a,b),Math.max(a,b)+1)) elt.checked = box.checked;
      }
      lastChecked = box;
      updateSelection();
    };
    text.textContent = item.title || parsed.pathname.split('/').pop() + (parsed.searchParams.has('p')?' · P'+parsed.searchParams.get('p'):'');
    text.title = text.textContent;
    label.append(box, text);
    li.append(label);
    if (text.title.toLowerCase().includes(query)) fragment.append(li);
    works.set(id,{url:item.url,box,text,li});
  }
  $('works').append(fragment);
  updateSelection();
}
function showList(items) {
  works.clear();
  $('works').replaceChildren();
  $('filter').value = '';
  manual = false;
  lastChecked = null;
  panel('collection');
  append(items);
}
async function readList() {
  const {items,message} = await inTab(tab,inspectInspirationPage,'favorites',tab.url);
  if (!items.length) throw new Error(message);
  if (!stopRequested) append(items);
  return items.map(item => item.url.split('?xsec_')[0]).join('\n');
}
$('read').onclick = async () => {
  $('read').disabled = true;
  try {
    const {items,message} = await inTab(tab,inspectInspirationPage,'favorites',tab.url);
    if (!items.length) throw new Error(message);
    showList(items);
  } catch(e) {notice(e.message,true);}
  finally {$('read').disabled = false;}
};

// Only scroll by request. New entries stay unchecked during manual selection.
const pause = ms => new Promise(done => setTimeout(done,ms));
async function advance(mode) {
  const result = await inTab(tab,inspectInspirationPage,mode,tab.url);
  if (result.message) throw new Error(result.message);
  return result.moved;
}
$('more').onclick = async () => {
  if (loading) {stopRequested = true; $('more').disabled = true; return;}
  notice();
  loading = true;
  $('more').textContent = '停止读取';
  updateSelection();
  try {
    let stalled = 0;
    const seenPages = new Set();
    for (let i=0; !stopRequested && i<150; i++) {
      const before = works.size;
      const moved = await advance('scroll');
      $('progress').textContent = '正在向下读取，已找到 ' + works.size + ' 条。';
      await pause(moved ? 400 : 1000);
      if (stopRequested) break;
      const page = await readList();
      stalled = !moved && works.size === before ? stalled+1 : 0;
      if (stopRequested || stalled < 2) continue;
      if (seenPages.has(page) || !await advance('next')) {
        notice('暂时没有读到更多作品。如果还有其他分页或收藏夹，可打开后再导入。');
        break;
      }
      seenPages.add(page);
      let changed = false;
      for (let attempt = 0; !stopRequested && attempt < 8; attempt++) {
        await pause(600);
        if (stopRequested) break;
        try {
          if (await readList() !== page) {changed = true; break;}
        } catch (e) {
          if (attempt === 7 || e.message.includes('页面已变化')) throw e;
        }
      }
      if (!changed) {
        if (!stopRequested) notice('没有确认下一页的内容，请检查页面后重试。',true);
        break;
      }
      stalled = 0;
    }
  } catch(e) {notice(e.message,true);}
  finally {
    loading = false;
    stopRequested = false;
    $('more').textContent = '读取更多';
    updateSelection();
  }
};
$('submit').onclick = async event => {
  const selected = selection();
  if (!selected.length || loading || submitting) return;
  if (event.detail > 1) return;
  if (!manual) for (const {box} of selected) box.checked = true;
  manual = true;
  lastChecked = null;
  submitting = true;
  updateSelection();
  notice('正在等待电脑确认…');
  try {
    const report = await chrome.runtime.sendMessage({type:'import',urls:selected.map(x=>x.url)});
    report.results.forEach((status,i)=>{
      const {box,text} = selected[i];
      if (['added','exists','pending'].includes(status)) {
        box.checked = false;
        box.disabled = true;
        text.textContent = ({added:'已加入',exists:'已入库',pending:'排队中'})[status] + ' · ' + text.title;
      } else text.textContent = (status==='failed'?'待重试 · ':'未导入 · ') + text.title;
    });
    notice(report.summary,report.error);
  } catch {notice('没有收到完整回执，可重新提交。已入库的作品会自动跳过。',true);}
  finally {submitting = false;updateSelection();}
};
init().catch(() => notice('扩展启动失败，请重新打开。',true));
