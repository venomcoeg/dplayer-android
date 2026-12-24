(function () {
  'use strict';

  if (window.__dTikTubInstalled) {
    if (typeof window.__dTikTubCleanup === 'function') {
      window.__dTikTubCleanup();
    }
    return;
  }
  window.__dTikTubInstalled = true;

  if (typeof window.__dTikTubAutoSkip !== 'boolean') {
    window.__dTikTubAutoSkip = true;
  }

  var SKIP_COOLDOWN_MS = 1500;
  var lastSkipAt = 0;
  var cleanupTimer = null;
  var styleEl = null;
  var lastCssText = '';

  var HIDE_SELECTORS = [
    '[data-e2e="nav-shop"]',
    '[data-e2e="nav-cart"]',
    '[data-e2e="cart-icon"]',
    '[data-e2e="cart-button"]',
    '[data-e2e="bottom-nav"]',
    '[data-e2e="mobile-bottom-nav"]',
    '[data-e2e="open-app-banner"]',
    '[data-e2e="download-app-banner"]',
    '[data-e2e="login-popup"]',
    '[data-e2e="login-guide-popup"]',
    '[data-e2e="login-modal"]',
    'a[href^="/shop"]',
    '[class*="OpenApp"]',
    '[class*="openApp"]',
    '[class*="DownloadApp"]',
    '[class*="ShopTab"]',
    '[class*="CartIcon"]',
    '[class*="BottomNav"]',
    '[class*="LoginPopup"]',
    '[class*="LoginModal"]',
    '[class*="LoginGuide"]',
    '[class*="login-modal"]',
    '[class*="login-popup"]'
  ].join(',');

  var MODAL_SELECTOR = [
    '[role="dialog"]',
    '[aria-modal="true"]',
    '[data-e2e*="modal" i]',
    '[data-e2e*="popup" i]',
    '[data-e2e*="login" i]',
    '[data-e2e*="open-app" i]',
    '[data-e2e*="download-app" i]',
    '[class*="Modal" i]',
    '[class*="Popup" i]',
    '[class*="Overlay" i]',
    '[class*="Backdrop" i]',
    '[class*="Dialog" i]',
    '[class*="OpenApp" i]',
    '[class*="DownloadApp" i]',
    '[class*="LoginGuide" i]',
    '[class*="login-modal" i]',
    '[class*="login-popup" i]'
  ].join(',');

  var FEED_SELECTOR = [
    '[data-e2e="recommend-list-item-container"]',
    '[data-e2e="feed-video"]',
    '[data-e2e="video-item"]',
    'article'
  ].join(',');

  var AD_ATTRIBUTE_SELECTOR = [
    '[data-e2e="ad-tag"]',
    '[data-e2e*="sponsored"]',
    '[data-e2e*="ad-tag"]',
    '[data-e2e*="ad-label"]',
    '[data-e2e="video-ad-label"]',
    '[data-ad]',
    '[data-is-ad="true"]',
    '[data-ad-id]',
    '[class*="AdTag"]',
    '[class*="Sponsored"]',
    '[aria-label*="Sponsored" i]',
    '[aria-label*="Bersponsor" i]',
    '[aria-label*="Promoted" i]'
  ].join(',');

  var AD_TEXT_PATTERN = /^(sponsored|bersponsor|promoted)$/i;
  var OVERLAY_TEXT_PATTERN = /(get the full app experience|open tiktok|log in to tiktok|login to tiktok|open app|buka aplikasi|get the app|download app|unduh aplikasi|masuk ke tiktok)/i;
  var LOGIN_PROMPT_PATTERN = /(log\s*in to tiktok|login to tiktok|masuk ke tiktok|sign up to tiktok)/i;
  var SCROLL_LOCK_CLASS_PATTERN = /^(modal-open|no-scroll|scroll-lock|overflow-hidden|lock-scroll|body-lock|freeze)$/i;
  // Popup pembuka aplikasi yang selalu diburu oleh sapuan agresif 400ms.
  var APP_OPEN_TEXT_PATTERN = /(get the full app experience|open tiktok)/i;
  var AGGRESSIVE_MODAL_SELECTOR =
    '[role="dialog"], [aria-modal="true"], [data-e2e*="modal" i]';

  // Rule CSS yang langsung mematikan modal/overlay umum TikTok.
  var MODAL_HIDE_CSS = [
    '[data-e2e="modal-close-inner-button"]',
    '[class*="DivModal"]',
    '[class*="ModalMask"]',
    '[class*="AppBanner"]'
  ].join(',\n') +
    ' {\n' +
    '  display: none !important;\n' +
    '  pointer-events: none !important;\n' +
    '}';

  // Scroll & touch selalu dilepas supaya feed tidak pernah terkunci.
  var SCROLL_UNLOCK_CSS =
    'html, body {\n' +
    '  overflow-y: auto !important;\n' +
    '  touch-action: pan-y !important;\n' +
    '  position: static !important;\n' +
    '}';

  // Sidebar navigasi desktop (muncul karena UA Desktop): dipatok nol lebar.
  // Prefiks tag dibuang supaya class-based selector menangani elemen apa pun
  // (div/header/nav/dll) yang memakai nama class tersebut.
  var SIDEBAR_HIDE_CSS = [
    '[data-e2e="nav-foryou"]',
    '[class*="DivSideNavContainer"]',
    '[class*="SideNav"]',
    '[class*="DivHeaderContainer"]',
    'aside'
  ].join(',\n') +
    ' {\n' +
    '  display: none !important;\n' +
    '  width: 0 !important;\n' +
    '}';

  // Konten utama dilebarkan penuh setelah sidebar disembunyikan.
  var MAIN_FULLWIDTH_CSS = [
    'main',
    '[class*="DivBodyContainer"]',
    '[class*="DivMainContainer"]'
  ].join(',\n') +
    ' {\n' +
    '  margin-left: 0 !important;\n' +
    '  padding-left: 0 !important;\n' +
    '  width: 100% !important;\n' +
    '  max-width: 100vw !important;\n' +
    '}';

  // Batas lebar untuk mengenali container navigasi di tepi kiri layar.
  var LEFT_NAV_MAX_WIDTH = 120;
  var LEFT_SIDE_NAV_MAX_WIDTH = 360;

  function isLoginPage() {
    var path = (location.pathname || '').toLowerCase();
    return path === '/login' || path.indexOf('/login/') === 0;
  }

  function isVisible(el) {
    if (!el || !el.getBoundingClientRect) return false;
    var rect = el.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) return false;
    var style = window.getComputedStyle(el);
    return style.display !== 'none' &&
      style.visibility !== 'hidden' &&
      style.opacity !== '0';
  }

  function applyCss() {
    if (!styleEl || !styleEl.isConnected) {
      styleEl = document.getElementById('dtiktub-clean-style');
      if (!styleEl) {
        styleEl = document.createElement('style');
        styleEl.id = 'dtiktub-clean-style';
      }
    }
    if (!styleEl.isConnected) {
      (document.head || document.documentElement).appendChild(styleEl);
    }
    // Scroll/touch selalu dilepas, termasuk di halaman /login.
    var css = SCROLL_UNLOCK_CSS + '\n';
    // Layout desktop (sidebar kiri + konten utama dilebarkan) hanya di luar
    // /login agar alur login manual tetap utuh.
    if (!isLoginPage()) {
      css += SIDEBAR_HIDE_CSS + '\n' + MAIN_FULLWIDTH_CSS + '\n' +
        HIDE_SELECTORS + '{display:none !important;}\n' + MODAL_HIDE_CSS + '\n';
    }
    // Terapkan ulang bila halaman mengubah/menghapus <style> kita.
    if (css !== lastCssText || styleEl.textContent !== css) {
      styleEl.textContent = css;
      lastCssText = css;
    }
  }

  function hideElement(el) {
    if (!el || el.dataset.dtiktubHidden === '1') return;
    el.dataset.dtiktubHidden = '1';
    el.style.setProperty('display', 'none', 'important');
  }

  /** Jangan pernah menghapus root halaman atau kontainer yang memuat feed video. */
  function isProtected(el) {
    if (!el || el === document.body || el === document.documentElement ||
        el === document.head || el.id === 'dtiktub-clean-style') {
      return true;
    }
    if (typeof el.querySelector === 'function' && el.querySelector(FEED_SELECTOR)) {
      return true;
    }
    return false;
  }

  function removeOverlay(el) {
    if (isProtected(el) || !el.isConnected) return false;
    if (typeof el.remove === 'function') {
      el.remove();
      return true;
    }
    if (el.parentNode) {
      el.parentNode.removeChild(el);
      return true;
    }
    return false;
  }

  function isDarkBackdrop(el) {
    var style = window.getComputedStyle(el);
    if (style.position !== 'fixed' && style.position !== 'absolute') return false;
    var rect = el.getBoundingClientRect();
    if (rect.width < window.innerWidth * 0.7 ||
        rect.height < window.innerHeight * 0.7) {
      return false;
    }
    var bg = style.backgroundColor || '';
    var m = bg.match(/rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)(?:\s*,\s*([\d.]+))?/i);
    if (m) {
      var r = +m[1], g = +m[2], b = +m[3];
      var a = m[4] === undefined ? 1 : +m[4];
      if (a > 0.2 && r < 90 && g < 90 && b < 90) return true;
    }
    var z = parseInt(style.zIndex, 10);
    if (/gradient/.test(style.backgroundImage || '') && !isNaN(z) && z > 10) {
      return true;
    }
    return false;
  }

  /**
   * Hapus modal/overlay/dialog "Get the full app experience", "Open TikTok",
   * "Log in to TikTok", serta backdrop gelap yang mengunci scroll.
   */
  function removeBlockingOverlays() {
    if (isLoginPage()) return;

    var textCandidates = document.querySelectorAll(
      'button, a, span, p, h1, h2, h3, [role="button"], [data-e2e], div'
    );
    for (var i = 0; i < textCandidates.length; i++) {
      var node = textCandidates[i];
      if (!node.isConnected || !isVisible(node)) continue;
      var text = (node.textContent || '').trim();
      if (!text || text.length > 400 || !OVERLAY_TEXT_PATTERN.test(text)) continue;

      var container = node.closest(MODAL_SELECTOR);
      if (!container) {
        if (node.matches('button, a, [role="button"]')) {
          container = node;
        } else {
          // Naik ke wrapper fixed/absolute terdekat bila popup tanpa class modal.
          var anc = node.parentElement;
          while (anc && anc !== document.body && !isProtected(anc)) {
            var ancStyle = window.getComputedStyle(anc);
            if (ancStyle.position === 'fixed' || ancStyle.position === 'absolute') {
              container = anc;
              break;
            }
            anc = anc.parentElement;
          }
        }
      }
      if (container) removeOverlay(container);
    }

    var backdrops = document.querySelectorAll(
      MODAL_SELECTOR + ', [class*="backdrop" i], [class*="mask" i], [data-e2e*="backdrop" i]'
    );
    for (var j = 0; j < backdrops.length; j++) {
      var el = backdrops[j];
      if (!el.isConnected || !isVisible(el) || isProtected(el)) continue;
      var style = window.getComputedStyle(el);
      var rect = el.getBoundingClientRect();
      var isFullOverlay = (style.position === 'fixed' || style.position === 'absolute') &&
        rect.width >= window.innerWidth * 0.7 &&
        rect.height >= window.innerHeight * 0.7;
      var cls = (typeof el.className === 'string' ? el.className : '') + ' ' +
        (el.getAttribute('data-e2e') || '') + ' ' +
        (el.getAttribute('aria-label') || '');
      if (isDarkBackdrop(el) ||
          (isFullOverlay && /backdrop|overlay|mask|modal|popup|dialog/i.test(cls))) {
        removeOverlay(el);
      }
    }
  }

  /** Pastikan body/html tidak pernah terkunci overflow/position oleh popup. */
  function unlockScroll() {
    var html = document.documentElement;
    var body = document.body;
    if (!html || !body) return;

    [html, body].forEach(function (el) {
      if (el.style.overflow !== 'auto') el.style.overflow = 'auto';
      if (el.style.overflowY !== 'auto') el.style.overflowY = 'auto';

      var style = window.getComputedStyle(el);
      if (el.style.position === 'fixed' || style.position === 'fixed') {
        el.style.removeProperty('position');
        el.style.removeProperty('top');
        el.style.removeProperty('left');
        el.style.removeProperty('right');
        el.style.removeProperty('bottom');
      }
      if (typeof el.className === 'string' && el.className) {
        var kept = el.className.split(/\s+/).filter(function (c) {
          return !SCROLL_LOCK_CLASS_PATTERN.test(c);
        }).join(' ');
        if (kept !== el.className) el.className = kept;
      }
    });
  }

  /**
   * Sembunyikan sidebar navigasi desktop yang menempel di tepi kiri layar:
   * elemen <nav>/aside/kelas SideNav yang menempel di kiri, atau container
   * tetap (position fixed/sticky, left: 0) dengan lebar < 120px.
   * Dipanggil tiap 400ms oleh sweep().
   */
  function hideLeftNavContainers() {
    if (!document.body || isLoginPage()) return;

    var candidates = document.querySelectorAll(
      'nav, aside, [class*="SideNav"], [class*="DivSideNavContainer"]'
    );
    for (var i = 0; i < candidates.length; i++) {
      var el = candidates[i];
      if (!el.isConnected || isProtected(el) || el.dataset.dtiktubHidden === '1') continue;

      var rect = el.getBoundingClientRect();
      if (rect.width <= 0 || rect.left > 2) continue; // belum terpasang di sisi kiri

      var style = window.getComputedStyle(el);
      var pinned = style.position === 'fixed' || style.position === 'sticky';
      var cls = typeof el.className === 'string' ? el.className : '';
      var navLike = el.tagName === 'NAV' || el.tagName === 'ASIDE' ||
        /SideNav/i.test(cls);
      var thinLeftRail = rect.width < LEFT_NAV_MAX_WIDTH;
      var leftSideNav = navLike && rect.width < LEFT_SIDE_NAV_MAX_WIDTH;

      // Container tetap tipis di kiri, atau nav/sidebar selebar kolom sisi kiri.
      if (!(pinned && thinLeftRail) && !leftSideNav) continue;

      hideElement(el);
    }

    // Naik ke pembungkus sidebar untuk penanda menu [data-e2e="nav-foryou"],
    // sehingga parent sidebar ikut tersembunyi walau class-nya tidak dikenal.
    var markers = document.querySelectorAll('[data-e2e="nav-foryou"]');
    for (var m = 0; m < markers.length; m++) {
      var marker = markers[m];
      if (!marker.isConnected) continue;
      var anc = marker.parentElement;
      var sidebar = null;
      while (anc && anc !== document.body && anc !== document.documentElement) {
        var r = anc.getBoundingClientRect();
        var atLeftEdge = r.left <= 2;
        var columnWidth = r.width > 0 && r.width <= LEFT_SIDE_NAV_MAX_WIDTH;
        var holdsMain = !!anc.querySelector('main, [class*="DivBodyContainer"]');
        if (atLeftEdge && columnWidth && !holdsMain && !isProtected(anc)) {
          sidebar = anc; // ambil ancestor paling atas yang masih kolom kiri
        }
        anc = anc.parentElement;
      }
      if (sidebar) hideElement(sidebar);
    }
  }

  function hideIntrusiveOverlays() {
    if (isLoginPage()) return;

    var dialogs = document.querySelectorAll(
      '[role="dialog"], [class*="Modal"], [class*="Popup"], [class*="login"]'
    );
    for (var j = 0; j < dialogs.length; j++) {
      var dialog = dialogs[j];
      if (!isVisible(dialog)) continue;
      var dialogText = (dialog.textContent || '').trim();
      if (LOGIN_PROMPT_PATTERN.test(dialogText) && dialogText.length < 600) {
        // Pastikan yang dihapus hanya popup, bukan isi feed video.
        if (dialog.querySelector('input, form, [data-e2e*="login-form"]') || dialogText.length < 220) {
          removeOverlay(dialog);
        }
      }
    }
  }

  function hasInputField(el) {
    return typeof el.querySelector === 'function' &&
      !!el.querySelector('input, textarea, form, [contenteditable="true"]');
  }

  /**
   * Sapuan agresif (dijalankan tiap 400ms oleh setInterval):
   * 1. Hapus elemen apa pun ber-role="dialog", aria-modal="true", atau
   *    data-e2e*="modal" yang terlihat (kecuali yang memuat form input).
   * 2. Hapus div/section ber-position: fixed atau z-index tinggi yang memuat
   *    teks "Get the full app experience" / "Open TikTok" / tombol "Open TikTok".
   */
  function aggressiveSweep() {
    if (!document.body) return;

    var modals = document.querySelectorAll(AGGRESSIVE_MODAL_SELECTOR);
    for (var i = 0; i < modals.length; i++) {
      var modal = modals[i];
      if (!modal.isConnected || !isVisible(modal) || isProtected(modal)) continue;
      if (hasInputField(modal)) continue; // biarkan dialog berisi form (login/komentar)
      removeOverlay(modal);
    }

    var blocks = document.querySelectorAll('div, section');
    for (var j = 0; j < blocks.length; j++) {
      var block = blocks[j];
      if (!block.isConnected || isProtected(block)) continue;
      var text = (block.textContent || '').trim();
      if (!text || text.length > 500 || !APP_OPEN_TEXT_PATTERN.test(text)) continue;
      var style = window.getComputedStyle(block);
      var fixed = style.position === 'fixed';
      var z = parseInt(style.zIndex, 10);
      var highZ = !isNaN(z) && z >= 1000;
      if (!fixed && !highZ) continue;
      if (!isVisible(block)) continue;
      if (hasInputField(block)) continue;
      removeOverlay(block);
    }
  }

  function getFeedItems() {
    var nodes = document.querySelectorAll(FEED_SELECTOR);
    var items = [];
    for (var i = 0; i < nodes.length; i++) {
      if (isVisible(nodes[i])) items.push(nodes[i]);
    }
    return items;
  }

  function findAdIndicator() {
    var attrNodes = document.querySelectorAll(AD_ATTRIBUTE_SELECTOR);
    for (var i = 0; i < attrNodes.length; i++) {
      if (isVisible(attrNodes[i])) return attrNodes[i];
    }

    var items = getFeedItems();
    for (var j = 0; j < items.length; j++) {
      var item = items[j];
      var textNodes = item.querySelectorAll('span, p, div');
      for (var k = 0; k < textNodes.length; k++) {
        var node = textNodes[k];
        if (node.childElementCount > 3) continue;
        var text = (node.textContent || '').trim();
        if (text.length <= 24 && AD_TEXT_PATTERN.test(text) && isVisible(node)) {
          return node;
        }
      }
    }
    return null;
  }

  function findScrollableAncestor(el) {
    var current = el;
    while (current && current !== document.body && current !== document.documentElement) {
      var style = window.getComputedStyle(current);
      var overflowY = style.overflowY;
      if ((overflowY === 'auto' || overflowY === 'scroll') &&
          current.scrollHeight > current.clientHeight + 50) {
        return current;
      }
      current = current.parentElement;
    }
    return document.scrollingElement || document.documentElement;
  }

  function skipAd(indicator) {
    if (!window.__dTikTubAutoSkip) return;
    if (isLoginPage()) return;

    var now = Date.now();
    if (now - lastSkipAt < SKIP_COOLDOWN_MS) return;

    var current = indicator.closest(FEED_SELECTOR);
    var items = getFeedItems();
    var target = null;
    var currentTop = current ? current.getBoundingClientRect().top : -1;

    for (var i = 0; i < items.length; i++) {
      var rect = items[i].getBoundingClientRect();
      if (items[i] !== current && rect.top > currentTop + 20) {
        target = items[i];
        break;
      }
    }
    if (!target && current) {
      var idx = items.indexOf(current);
      if (idx >= 0 && items[idx + 1]) target = items[idx + 1];
    }

    lastSkipAt = now;
    if (target) {
      target.scrollIntoView({ behavior: 'smooth', block: 'start' });
      return;
    }

    var scroller = current
      ? findScrollableAncestor(current)
      : (document.scrollingElement || document.documentElement);
    var delta = current
      ? Math.max(current.getBoundingClientRect().height, window.innerHeight) + 8
      : window.innerHeight + 8;

    if (scroller &&
        scroller !== document.scrollingElement &&
        scroller !== document.documentElement &&
        typeof scroller.scrollBy === 'function') {
      scroller.scrollBy({ top: delta, behavior: 'smooth' });
    } else {
      window.scrollBy({ top: delta, behavior: 'smooth' });
    }
  }

  function checkSponsoredVideo() {
    if (!window.__dTikTubAutoSkip) return;
    var indicator = findAdIndicator();
    if (indicator) skipAd(indicator);
  }

  function sweep() {
    applyCss();
    unlockScroll();
    hideLeftNavContainers();
    removeBlockingOverlays();
    hideIntrusiveOverlays();
    aggressiveSweep();
    checkSponsoredVideo();
  }

  function cleanup() {
    cleanupTimer = null;
    sweep();
  }

  function scheduleCleanup() {
    if (cleanupTimer !== null) return;
    cleanupTimer = window.setTimeout(cleanup, 120);
  }

  window.__dTikTubCleanup = cleanup;
  window.__dTikTubRescan = scheduleCleanup;

  var observer = new MutationObserver(scheduleCleanup);
  var root = document.documentElement || document.body;
  observer.observe(root, {
    childList: true,
    subtree: true,
    attributes: true,
    attributeFilter: ['class', 'data-e2e', 'aria-label', 'aria-modal', 'style']
  });

  window.addEventListener('scroll', scheduleCleanup, { passive: true });
  window.addEventListener('resize', scheduleCleanup);
  window.addEventListener('popstate', scheduleCleanup);
  window.addEventListener('hashchange', scheduleCleanup);

  // Sapuan agresif berjangka: 400ms sekali, tetap jalan walau tidak ada
  // mutasi DOM sehingga popup "Open TikTok" dan kunci scroll cepat hilang.
  window.setInterval(sweep, 400);

  cleanup();
})();
