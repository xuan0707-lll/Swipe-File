import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';

// No real tabs, network, accounts or library. Run the service worker scripts
// together and observe what Chrome would show if the desktop cannot respond.
const source = ['bridge.js','background.js'].map(file =>
  readFileSync(new URL('../' + file, import.meta.url), 'utf8')).join('\n');
const url = 'https://www.douyin.com/video/123';
function worker(fetch) {
  const badges = [], titles = [];
  let connect;
  const saved = [];
  const chrome = {
    storage: {
      local: {get: async()=>({token:'test'}), setAccessLevel(){},set(item){saved.push(item.token);}},
      session: {set(){},remove(){}},
    },
    commands: {onCommand:{addListener(){}}},
    runtime: {onMessage:{addListener(){}},onMessageExternal:{addListener(fn){connect=fn;}}},
    scripting: {executeScript: async()=>[{result:{items:[{url}]}}]},
    action: {
      setTitle: ({title})=>titles.push(title),
      setBadgeBackgroundColor(){},
      setBadgeText: ({text})=>badges.push(text),
    },
  };
  const api = runInNewContext(source + '\n({onKey,importBatch})', {
    chrome, fetch, importScripts(){}, setTimeout(){}, AbortSignal, inspectInspirationPage(){},
  });
  return {badges,titles,connect,saved,chrome,...api};
}

test('连接码只由本机连接页交给扩展，配对回执不含登录凭据', async()=>{
  const origin='http://127.0.0.1:19868';
  const code='T'.repeat(24);
  const page=origin+'/connect';
  const sender={origin,frameId:0,url:page};
  const payload={type:'desktop-pair',code};
  const w=worker(async(path,opts)=>{
    assert.equal(path,origin+'/v1/pair');
    assert.deepEqual(JSON.parse(opts.body),{code});
    return {ok:true,json:async()=>({token:'X'.repeat(44)})};
  });
  for(const change of [{frameId:2},{id:'different-extension'},{url:page+'?extra=1'},
                       {origin:'https://example.com'},{url:page+'#other'}]) {
    assert.equal(w.connect(payload,{...sender,...change},assert.fail),undefined);
  }
  assert.equal(w.connect({type:'import',code},sender,assert.fail),undefined);
  assert.equal(w.saved.length,0);
  for(const url of [page,page+'#'+code]) {
    const reply=await new Promise(done=>w.connect(payload,{...sender,url},done));
    assert.deepEqual({...reply},{ok:true});
  }
  assert.equal(w.saved.length,2);
});

test('在收藏页按快捷键只打开预览，不能提交任何作品',async()=>{
  let previews=0, requests=0;
  const w=worker(()=>{requests++;});
  w.chrome.action.openPopup=async()=>{previews++;};
  for (const url of ['https://www.douyin.com/user/self?showTab=favorite',
                     'https://www.xiaohongshu.com/user/profile/demo?tab=collect',
                     'https://space.bilibili.com/99/favlist']) {
    await w.onKey('save-current',{id:1,windowId:2,url});
  }
  assert.equal(previews,3);
  assert.equal(requests,0);
  assert.deepEqual(w.badges,[]);
});

test('桌面没有确认、回执缺失或写入出错时，网页快捷键不能显示对勾', async()=>{
  for (const fetch of [
    async()=>{throw Error('offline');},
    async()=>({ok:true,json:async()=>({results:[]})}),
    async()=>({ok:true,json:async()=>({results:[{status:'error',message:'写入失败'}]})}),
  ]) {
    const w = worker(fetch);
    await w.onKey('save-current',{id:1,url});
    assert.deepEqual(w.badges,['!']);
    assert.doesNotMatch(w.titles[0],/已加入|已入库/);
  }
});

test('桌面回复前不显示成功，回复后显示确认的状态',async()=>{
  let confirm;
  const w = worker(()=>new Promise(resolve=>{confirm=resolve;}));
  const task = w.onKey('save-current',{id:1,url});
  await new Promise(resolve=>setImmediate(resolve));
  assert.deepEqual(w.badges,[]);
  confirm({ok:true,json:async()=>({results:[{status:'added',message:'已加入待处理'}]})});
  await task;
  assert.deepEqual(w.badges,['✓']);
  assert.match(w.titles[0],/已加入待处理/);
});

test('跨批提交中断时，只报告收到回执的作品，未确认的数量单独显示',async()=>{
  const sizes = [];
  const w = worker(async(_,options)=>{
    const {urls} = JSON.parse(options.body);
    sizes.push(urls.length);
    if (sizes.length>1) throw Error('offline');
    return {ok:true,json:async()=>({results:urls.map(()=>({status:'added'}))})};
  });
  const report = await w.importBatch(Array.from({length:103},(_,i)=>url+i));
  assert.deepEqual(sizes,[100,3]);
  assert.equal(report.results.length,100);
  assert.equal(report.error,true);
  assert.match(report.summary,/已加入 100 条.*3 条未确认/);
});
