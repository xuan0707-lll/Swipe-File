// Chrome serializes this function for executeScript. Keep all helpers inside it.
// Only inspect the requested tab's public DOM at the time of the user gesture.
function inspectInspirationPage(mode, original) {
  const empty = message => ({items: [], message});
  try {
    const page = new URL(location.href);
    const sites = {
      dy: ['www.douyin.com', 'douyin.com', 'm.douyin.com', 'jingxuan.douyin.com',
        'www.iesdouyin.com', 'iesdouyin.com'],
      xhs: ['www.xiaohongshu.com', 'xiaohongshu.com'],
      bili: ['www.bilibili.com', 'm.bilibili.com', 'bilibili.com', 'space.bilibili.com'],
    };
    const site = Object.keys(sites).find(k => sites[k].includes(page.hostname));
    const allowed = u => u.protocol === 'https:' && !u.port && !u.username &&
      !u.password && sites[site].includes(u.hostname);
    if (!site || !allowed(page)) return empty('请打开抖音、小红书或哔哩哔哩网页。');

    const clean = text => (text || '').replace(/\s+/g, ' ').trim().slice(0, 140);
    const excluded = 'aside, nav, footer, [role="navigation"], [hidden], [inert], [aria-hidden="true"], ' +
      '[class*="related-video"], [class*="comment-list"], [class*="sidebar"], [class*="suggestion-list"]';
    const otherCards = '[class*="recommend"], [data-e2e*="recommend-list"]';
    const shown = el => !el.closest('[hidden], [aria-hidden="true"], [inert]') &&
      (!el.checkVisibility || el.checkVisibility({checkOpacity: true, checkVisibilityCSS: true}));
    const key = url => site === 'xhs' ? url.split('?')[0] : url;

    // Keep only the fragment of each URL required to process this particular work.
    // Never pass unrelated page parameters or other domains to the desktop app.
    function canonical(raw) {
      if (!raw || raw.length > 4096 || /[\x00-\x20\\]/.test(raw)) return '';
      let url;
      try { url = new URL(raw, page); } catch { return ''; }
      if (!allowed(url)) return '';
      const path = url.pathname;
      const query = url.searchParams;
      if (site === 'dy') {
        const ids = query.getAll('modal_id');
        if (ids.length) {
          return ids.length === 1 && /^\d+$/.test(ids[0]) ? 'https://www.douyin.com/video/' + ids[0] : '';
        }
        const m = path.match(/^\/(?:share\/|m\/)?(video|note)\/(\d+)\/?$/);
        return m ? 'https://www.douyin.com/' + m[1] + '/' + m[2] : '';
      }
      if (site === 'bili') {
        if (url.hostname === 'space.bilibili.com') return '';
        const m = path.match(/^\/video\/(BV[a-zA-Z0-9]+|av\d+)\/?$/);
        const parts = query.getAll('p');
        if (!m || parts.length > 1 || (parts.length && !/^[1-9]\d{0,5}$/.test(parts[0]))) return '';
        return 'https://www.bilibili.com/video/' + m[1] + (parts.length ? '?p=' + parts[0] : '');
      }
      const m = path.match(/^\/(?:explore|discovery\/item|search_result|user\/profile\/[a-fA-F0-9]+)\/([a-fA-F0-9]+)\/?$/);
      if (!m) return '';
      const result = new URL('https://www.xiaohongshu.com/explore/' + m[1]);
      for (const name of ['xsec_token', 'xsec_source']) {
        const value = query.get(name);
        if (value) result.searchParams.set(name, value);
      }
      return result.href.length <= 4096 ? result.href : '';
    }

    const cardSelector = 'article, li, .note-item, .video-item, .small-item, .bili-video-card, ' +
      '[data-e2e="user-post-list-item"], [data-e2e="user-favorite-list-item"]';
    function titleFor(link) {
      const card = link.closest(cardSelector);
      return clean(link.getAttribute('title') || link.getAttribute('aria-label') ||
        card?.querySelector('.title, [class*="video-title"], [data-e2e="video-desc"]')?.textContent ||
        link.querySelector('img[alt]')?.getAttribute('alt') || link.textContent);
    }
    function add(found, url, title) {
      if (!url) return;
      const old = found.get(key(url));
      const hasToken = s => s.includes('xsec_token=');
      found.set(key(url), {
        url: !old || (!hasToken(old.url) && hasToken(url)) ? url : old.url,
        title: old?.title || title,
      });
    }
    function linksInside(root, found, favorites) {
      for (const a of root.querySelectorAll('a[href]')) {
        const url = canonical(a.getAttribute('href'));
        if (!url || a.closest(excluded) || (favorites && !shown(a))) continue;
        // The entire Douyin feed may itself be called "recommend".
        const recommendation = a.closest(otherCards);
        if (recommendation && (favorites || root.contains(recommendation))) continue;
        add(found, url, titleFor(a));
      }
    }

    function current() {
      const direct = canonical(page.href);
      if (direct) return {url: direct, title: clean(document.title)};
      const found = new Map();
      if (site === 'dy' && !page.searchParams.has('modal_id')) {
        // Do not pick the first card in a feed or an offscreen preloaded player.
        const playing = [...document.querySelectorAll('video')].filter(video => {
          if (video.paused !== false || video.ended || !shown(video) || video.closest(excluded)) return false;
          const r = video.getBoundingClientRect();
          return Math.min(r.right, innerWidth) - Math.max(r.left, 0) >= 100 &&
            Math.min(r.bottom, innerHeight) - Math.max(r.top, 0) >= 70;
        });
        if (playing.length !== 1) return null;
        const card = playing[0].closest('[data-e2e="feed-active-video"], [data-e2e="feed-video"], ' +
          '[data-aweme-id], [data-e2e-aweme-id], [data-e2e-vid], [data-video-id], .swiper-slide-active');
        if (!card) return null;
        for (const field of ['data-aweme-id', 'data-e2e-aweme-id', 'data-e2e-vid', 'data-video-id']) {
          const id = card.getAttribute(field);
          if (/^\d+$/.test(id || '')) {
            add(found, 'https://www.douyin.com/video/' + id,
              clean(card.querySelector('[data-e2e="video-desc"]')?.textContent));
          }
        }
        linksInside(card, found, false);
      } else if (site === 'xhs') {
        // Only use a detail overlay, never the surrounding masonry grid.
        for (const panel of document.querySelectorAll('#noteContainer, .note-detail-mask, .note-detail-container, [role="dialog"]')) {
          if (!shown(panel) || panel.closest(excluded)) continue;
          const id = panel.getAttribute('data-note-id');
          if (/^[a-fA-F0-9]+$/.test(id || '')) {
            add(found, canonical('/explore/' + id), clean(panel.querySelector('#detail-title')?.textContent));
          }
          linksInside(panel, found, false);
        }
      }
      if (found.size !== 1) return null;
      return found.values().next().value;
    }

    if (mode === 'current') {
      const item = current();
      return item ? {items: [item], message: ''} : empty('无法确定当前作品，请打开单条作品后再试。');
    }
    if (!['favorites', 'scroll', 'next'].includes(mode)) return empty('无法识别收藏操作。');

    // Stay in the same folder even if the site changes its page number.
    function folder(href) {
      const u = new URL(href, page);
      if (site === 'bili') {
        for (const name of ['page', 'pn', 'p', 'pageNum']) u.searchParams.delete(name);
      }
      u.searchParams.sort();
      return u.href;
    }
    if (original && folder(original) !== folder(page.href)) return empty('页面已变化，请返回重新读取。');

    // A profile by itself is not evidence that its favorites tab is selected.
    // Ignore hidden tabs, sidebars, recommendations and open player overlays.
    if (canonical(page.href)) return empty('请先关闭作品详情，回到收藏列表。');
    const collections = {
      dy: '[data-e2e="user-favorite-list"], [data-e2e="user-collect-list"], [data-e2e="favorite-list"]',
      xhs: '#userCollectedFeeds, #userCollectFeeds, .collect-feeds, [data-tab="collect"][role="tabpanel"]',
      bili: '.fav-list-main, .fav-video-list, .favlist-main, .fav-list, .favlist-container, #fav-list',
    };
    const roots = [...document.querySelectorAll(collections[site])].filter(el => shown(el) && !el.closest(excluded));
    const onProfile = site === 'dy' ? /^\/user\/[^/]+\/?$/.test(page.pathname)
      : site === 'xhs' && /^\/user\/profile\/[^/]+\/?$/.test(page.pathname);
    const biliList = site === 'bili' && (page.hostname === 'space.bilibili.com'
      ? /^\/\d+\/favlist(?:\/|$)/.test(page.pathname)
      : /^\/(?:account\/fav|favlist)(?:\/|$)/.test(page.pathname));
    const tab = page.searchParams.get('showTab') || page.searchParams.get('tab') || '';
    const favoriteTab = /^(?:favorites?|collect|collected|collection)$/i.test(tab) ||
      [...document.querySelectorAll('[aria-selected="true"], [aria-current="page"], [data-state="active"], ' +
        '.active, .selected, [class*="-active"], [class*="-selected"]')].some(el =>
        shown(el) && !el.closest('aside, [class*="sidebar"]') &&
        /^(?:我的)?收藏(?:夹|的视频|的作品)?(?:\s*[（(]?[\d.,万千+]+[）)]?)?$/.test(clean(el.textContent)));
    if (!biliList && !(onProfile && (favoriteTab || roots.length))) {
      return empty('请在个人主页打开收藏列表，再读取已加载的作品。');
    }
    const lists = roots.length ? roots : [document.querySelector('main') || document];
    if (mode === 'scroll') {
      // A scrollable panel may be nested inside an unscrollable <main>.
      let el = lists.find(root => root.querySelector('a[href]')) || lists[0];
      while (el && el !== document && el !== document.body) {
        if (el.clientHeight && el.scrollHeight > el.clientHeight + 2 &&
            /(auto|scroll)/.test(getComputedStyle(el).overflowY)) break;
        el = el.parentElement;
      }
      if (!el || el === document || el === document.body) el = document.scrollingElement;
      const before = el.scrollTop;
      const top = before + Math.max(200, Math.floor(el.clientHeight * 0.85));
      if (typeof el.scrollTo === 'function') el.scrollTo({top, behavior:'instant'});
      else el.scrollTop = top;
      return {moved: el.scrollTop > before};
    }
    if (mode === 'next') {
      if (!biliList) return {moved: false};
      const scope = lists[0].closest?.('main') || lists[0];
      const controls = [...scope.querySelectorAll('button, a[href], [role="button"]')].filter(el => {
        if (!shown(el) || el.closest('aside, footer, form, [aria-disabled="true"], [disabled], .disabled, .be-pager-disabled, .vui_button--disabled') ||
            !el.closest('.be-pager, .vui_pagenation, .vui_pagination, [class*="pagination"], [aria-label="分页"]')) return false;
        if (!/^下一页$/.test(clean(el.getAttribute('aria-label') || el.textContent))) return false;
        const href = el.getAttribute('href');
        return !el.getAttribute('target') && (!href || folder(href) === folder(page.href));
      });
      if (controls.length !== 1) return {moved:false};
      controls[0].click();
      return {moved:true};
    }
    const found = new Map();
    for (const root of lists) {
      linksInside(root, found, true);
    }
    return found.size
      ? {items: [...found.values()], message: '只读取了当前收藏页已加载的作品。'}
      : {...empty('还没找到作品，请等收藏列表显示后重试。'), collection:true};
  } catch {
    return empty('当前页面暂时无法读取，请等页面加载完成再试。');
  }
}
