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
  var OPEN_APP_PATTERN = /^(open app|buka aplikasi|get the app|download app|unduh aplikasi)$/i;
  var LOGIN_PROMPT_PATTERN = /(log\s*in to tiktok|login to tiktok|masuk ke tiktok|sign up to tiktok)/i;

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
    if (!styleEl) {
      styleEl = document.getElementById('dtiktub-clean-style');
      if (!styleEl) {
        styleEl = document.createElement('style');
        styleEl.id = 'dtiktub-clean-style';
        (document.head || document.documentElement).appendChild(styleEl);
      }
    }
    // Jangan sembunyikan apa pun di halaman /login agar login manual aman.
    styleEl.textContent = isLoginPage()
      ? ''
      : HIDE_SELECTORS + '{display:none !important;}';
  }

  function hideElement(el) {
    if (!el || el.dataset.dtiktubHidden === '1') return;
    el.dataset.dtiktubHidden = '1';
    el.style.setProperty('display', 'none', 'important');
  }

  function hideIntrusiveOverlays() {
    if (isLoginPage()) return;

    var textCandidates = document.querySelectorAll(
      'button, a, [role="button"], [data-e2e*="app"], [data-e2e*="login"]'
    );
    for (var i = 0; i < textCandidates.length; i++) {
      var el = textCandidates[i];
      if (!isVisible(el)) continue;
      var text = (el.textContent || '').trim();
      if (OPEN_APP_PATTERN.test(text)) {
        var banner = el.closest(
          '[data-e2e], [role="dialog"], [class*="Banner"], [class*="Modal"], [class*="Popup"]'
        ) || el;
        hideElement(banner);
      }
    }

    var dialogs = document.querySelectorAll(
      '[role="dialog"], [class*="Modal"], [class*="Popup"], [class*="login"]'
    );
    for (var j = 0; j < dialogs.length; j++) {
      var dialog = dialogs[j];
      if (!isVisible(dialog)) continue;
      var dialogText = (dialog.textContent || '').trim();
      if (LOGIN_PROMPT_PATTERN.test(dialogText) && dialogText.length < 600) {
        // Pastikan yang disembunyikan hanya popup, bukan isi feed video.
        if (dialog.querySelector('input, form, [data-e2e*="login-form"]') || dialogText.length < 220) {
          hideElement(dialog);
        }
      }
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

  function cleanup() {
    cleanupTimer = null;
    applyCss();
    hideIntrusiveOverlays();
    checkSponsoredVideo();
  }

  function scheduleCleanup() {
    if (cleanupTimer !== null) return;
    cleanupTimer = window.setTimeout(cleanup, 120);
  }

  window.__dTikTubCleanup = cleanup;
  window.__dTikTubRescan = scheduleCleanup;

  var observer = new MutationObserver(scheduleCleanup);
  var root = document.body || document.documentElement;
  observer.observe(root, {
    childList: true,
    subtree: true,
    attributes: true,
    attributeFilter: ['class', 'data-e2e', 'aria-label']
  });

  window.addEventListener('scroll', scheduleCleanup, { passive: true });
  window.addEventListener('popstate', scheduleCleanup);

  cleanup();
})();
