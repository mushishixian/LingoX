(() => {
  const DEFAULT_SETTINGS = {
    ytCaptions: true,
    altClick: true,
    shiftTranslate: true,
    autoSelect: false,
  };
  const WORD_RE = /[A-Za-z][A-Za-z'-]*/g;
  const SINGLE_WORD_RE = /^[A-Za-z][A-Za-z'-]*$/;
  const HIGHLIGHT_STYLE_ID = 'lingox-highlight-style';

  let settings = { ...DEFAULT_SETTINGS };
  let ytObserver = null;
  let highlightTimer = null;
  let fallbackOutlineEl = null;
  let fallbackSpanEl = null;

  chrome.storage.local.get(DEFAULT_SETTINGS, (stored) => {
    settings = { ...DEFAULT_SETTINGS, ...stored };
    syncYouTubeObserver();
  });

  chrome.storage.onChanged.addListener((changes, area) => {
    if (area !== 'local') return;
    for (const key of Object.keys(DEFAULT_SETTINGS)) {
      if (changes[key]) {
        settings[key] = Boolean(changes[key].newValue);
      }
    }
    syncYouTubeObserver();
  });

  function ensureHighlightStyles() {
    if (document.getElementById(HIGHLIGHT_STYLE_ID)) return;
    const style = document.createElement('style');
    style.id = HIGHLIGHT_STYLE_ID;
    style.textContent = `
      ::highlight(lx-picked-word) {
        background-color: rgba(250, 204, 21, 0.55);
        color: inherit;
      }
      ::highlight(lx-picked-para) {
        background-color: rgba(59, 130, 246, 0.16);
        color: inherit;
      }
    `;
    (document.head || document.documentElement).appendChild(style);
  }

  function clearHighlights() {
    if (highlightTimer) {
      clearTimeout(highlightTimer);
      highlightTimer = null;
    }
    if (typeof CSS !== 'undefined' && CSS.highlights) {
      CSS.highlights.delete('lx-picked-word');
      CSS.highlights.delete('lx-picked-para');
    }
    if (fallbackOutlineEl) {
      fallbackOutlineEl.style.outline = '';
      fallbackOutlineEl.style.backgroundColor = '';
      fallbackOutlineEl = null;
    }
    if (fallbackSpanEl) {
      fallbackSpanEl.style.backgroundColor = '';
      fallbackSpanEl.style.borderRadius = '';
      fallbackSpanEl = null;
    }
  }

  function highlightRange(name, range, durationMs, fallbackEl) {
    clearHighlights();
    ensureHighlightStyles();
    if (typeof CSS !== 'undefined' && CSS.highlights && typeof Highlight !== 'undefined') {
      CSS.highlights.set(name, new Highlight(range));
    } else if (name === 'lx-picked-word') {
      const sel = window.getSelection();
      if (sel) {
        sel.removeAllRanges();
        sel.addRange(range);
      }
    } else if (fallbackEl) {
      fallbackEl.style.outline = '2px solid rgba(59, 130, 246, 0.45)';
      fallbackEl.style.backgroundColor = 'rgba(59, 130, 246, 0.08)';
      fallbackOutlineEl = fallbackEl;
    }
    highlightTimer = setTimeout(clearHighlights, durationMs);
  }

  function highlightSpan(span, durationMs) {
    clearHighlights();
    span.style.backgroundColor = 'rgba(250, 204, 21, 0.45)';
    span.style.borderRadius = '3px';
    fallbackSpanEl = span;
    highlightTimer = setTimeout(clearHighlights, durationMs);
  }

  function openNativePopup(payload) {
    if (!payload || !payload.text || !payload.text.trim()) return;
    chrome.runtime.sendMessage({ type: 'openPopup', payload }, () => {
      // Ignore transient runtime errors when Service Worker reloads.
      void chrome.runtime.lastError;
    });
  }

  function extractSentenceFromText(fullText, targetText) {
    const clean = (fullText || '').replace(/\s+/g, ' ').trim();
    if (!clean) return '';
    if (clean.length <= 280) return clean;
    const sentences = clean.split(/(?<=[.!?])\s+/);
    const lowerTarget = targetText.toLowerCase();
    for (const s of sentences) {
      if (s.toLowerCase().includes(lowerTarget)) {
        return s.trim();
      }
    }
    return clean.slice(0, 280);
  }

  function isEditableTarget(target) {
    if (!target || !target.closest) return false;
    return Boolean(target.closest('input, textarea, select, [contenteditable="true"]'));
  }

  function blockElementAround(node) {
    let el = node && node.nodeType === Node.TEXT_NODE ? node.parentElement : node;
    if (el && el.closest && el.closest('[data-lx-translation="1"]')) {
      return null;
    }
    const preferred = 'p, li, blockquote, td, th, dd, dt, h1, h2, h3, h4, h5, h6, figcaption';
    if (el && el.closest) {
      const match = el.closest(preferred);
      if (match) {
        const len = (match.innerText || match.textContent || '').replace(/\s+/g, ' ').trim().length;
        if (len >= 2 && len <= 2000) return match;
      }
    }
    let fallback = null;
    while (el && el !== document.body && el !== document.documentElement) {
      if (el.dataset && el.dataset.lxTranslation === '1') {
        el = el.parentElement;
        continue;
      }
      const display = getComputedStyle(el).display;
      const text = (el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim();
      if (display === 'block' || display === 'list-item' || display === 'table-cell') {
        if (text.length >= 2 && text.length <= 2000) {
          return el;
        }
        if (!fallback && text.length >= 2) {
          fallback = el;
        }
      }
      el = el.parentElement;
    }
    return fallback;
  }

  function blockTextAround(node) {
    const el = blockElementAround(node);
    return el ? el.innerText || el.textContent || '' : '';
  }

  // --- YouTube clickable captions ---
  function isYouTube() {
    return location.hostname === 'youtube.com' || location.hostname.endsWith('.youtube.com');
  }

  function youtubeTimestampUrl() {
    const url = new URL(location.href);
    const video = document.querySelector('video');
    if (video && Number.isFinite(video.currentTime) && video.currentTime > 0) {
      url.searchParams.set('t', `${Math.floor(video.currentTime)}s`);
    }
    return url.toString();
  }

  function decorateCaptionSegment(seg) {
    if (!settings.ytCaptions) return;
    if (!seg || seg.dataset.lxProcessed === '1') return;
    if (seg.querySelector('[data-lx-word]')) {
      seg.dataset.lxProcessed = '1';
      return;
    }
    const text = seg.textContent || '';
    if (!text.trim()) return;

    const frag = document.createDocumentFragment();
    let lastIndex = 0;
    WORD_RE.lastIndex = 0;
    let match;
    let hasWord = false;
    while ((match = WORD_RE.exec(text)) !== null) {
      hasWord = true;
      if (match.index > lastIndex) {
        frag.appendChild(document.createTextNode(text.slice(lastIndex, match.index)));
      }
      const word = match[0];
      const span = document.createElement('span');
      span.textContent = word;
      span.dataset.lxWord = word;
      span.style.cursor = 'pointer';
      span.addEventListener('mouseenter', () => {
        span.style.textDecoration = 'underline';
      });
      span.addEventListener('mouseleave', () => {
        span.style.textDecoration = '';
      });
      frag.appendChild(span);
      lastIndex = match.index + word.length;
    }
    if (!hasWord) return;
    if (lastIndex < text.length) {
      frag.appendChild(document.createTextNode(text.slice(lastIndex)));
    }
    seg.textContent = '';
    seg.appendChild(frag);
    seg.dataset.lxProcessed = '1';
  }

  function scanYouTubeCaptions() {
    if (!settings.ytCaptions) return;
    const segments = document.querySelectorAll('.ytp-caption-window-container .ytp-caption-segment');
    for (const seg of segments) {
      decorateCaptionSegment(seg);
    }
  }

  function syncYouTubeObserver() {
    if (!isYouTube()) return;
    if (!settings.ytCaptions) {
      if (ytObserver) {
        ytObserver.disconnect();
        ytObserver = null;
      }
      return;
    }
    if (!ytObserver) {
      ytObserver = new MutationObserver(() => scanYouTubeCaptions());
      ytObserver.observe(document.documentElement, {
        childList: true,
        subtree: true,
        characterData: true,
      });
    }
    scanYouTubeCaptions();
  }

  document.addEventListener(
    'click',
    (e) => {
      if (!settings.ytCaptions || !isYouTube()) return;
      const target = e.target && e.target.closest ? e.target.closest('[data-lx-word]') : null;
      if (!target) return;

      e.preventDefault();
      e.stopPropagation();
      if (typeof e.stopImmediatePropagation === 'function') {
        e.stopImmediatePropagation();
      }

      const word = (target.dataset.lxWord || target.textContent || '').trim();
      if (!word) return;

      highlightSpan(target, 2500);

      const video = document.querySelector('video');
      if (video && !video.paused) {
        video.pause();
      }

      const captionWindow = target.closest('.ytp-caption-window-container') || target.parentElement;
      const captionText = captionWindow
        ? Array.from(captionWindow.querySelectorAll('.ytp-caption-segment'))
            .map((el) => el.textContent || '')
            .join(' ')
            .replace(/\s+/g, ' ')
            .trim()
        : '';

      openNativePopup({
        text: word,
        context: captionText,
        url: youtubeTimestampUrl(),
        title: document.title,
        app: 'YouTube',
      });
    },
    true,
  );

  // --- Web page word capture (Alt + Click, with highlight) ---
  function wordAtPoint(x, y) {
    let textNode = null;
    let offset = 0;

    if (document.caretPositionFromPoint) {
      const pos = document.caretPositionFromPoint(x, y);
      if (pos) {
        textNode = pos.offsetNode;
        offset = pos.offset;
      }
    } else if (document.caretRangeFromPoint) {
      const range = document.caretRangeFromPoint(x, y);
      if (range) {
        textNode = range.startContainer;
        offset = range.startOffset;
      }
    }

    if (!textNode || textNode.nodeType !== Node.TEXT_NODE) return null;
    const text = textNode.textContent || '';
    if (!text) return null;

    let start = offset;
    let end = offset;
    const isWordChar = (ch) => /[A-Za-z'-]/.test(ch);

    if (start > 0 && !isWordChar(text[start] || '') && isWordChar(text[start - 1] || '')) {
      start -= 1;
      end = start;
    }
    if (!isWordChar(text[start] || '')) return null;

    while (start > 0 && isWordChar(text[start - 1])) start -= 1;
    while (end < text.length && isWordChar(text[end])) end += 1;

    while (start < end && (text[start] === "'" || text[start] === '-')) start += 1;
    while (end > start && (text[end - 1] === "'" || text[end - 1] === '-')) end -= 1;

    const word = text.slice(start, end);
    if (!word || !SINGLE_WORD_RE.test(word)) return null;

    const context = extractSentenceFromText(blockTextAround(textNode), word);
    return { word, context, textNode, start, end };
  }

  document.addEventListener(
    'click',
    (e) => {
      if (!settings.altClick || !e.altKey || e.shiftKey || e.ctrlKey || e.metaKey || e.button !== 0) {
        return;
      }
      if (e.target && e.target.closest && e.target.closest('[data-lx-word]')) return;
      const hit = wordAtPoint(e.clientX, e.clientY);
      if (!hit) return;

      e.preventDefault();
      e.stopPropagation();

      const range = document.createRange();
      range.setStart(hit.textNode, hit.start);
      range.setEnd(hit.textNode, hit.end);
      highlightRange('lx-picked-word', range, 2500);

      openNativePopup({
        text: hit.word,
        context: hit.context,
        url: isYouTube() ? youtubeTimestampUrl() : location.href,
        title: document.title,
        app: isYouTube() ? 'YouTube' : 'Browser',
      });
    },
    true,
  );

  // --- Single Shift tap: bilingual paragraph translation (built-in Translator -> LingoX AI fallback) ---
  let lastMouse = null;
  let shiftTapPending = false;
  const translatorCache = new Map();

  document.addEventListener(
    'mousemove',
    (e) => {
      lastMouse = { x: e.clientX, y: e.clientY };
    },
    { passive: true },
  );

  document.addEventListener(
    'mousedown',
    () => {
      shiftTapPending = false;
    },
    true,
  );

  const translatorWarmups = new Set();

  async function translateWithChromeBuiltIn(text) {
    const hasChinese = /[\u4e00-\u9fff]/.test(text);
    const sourceLanguage = hasChinese ? 'zh' : 'en';
    const targetLanguage = hasChinese ? 'en' : 'zh';
    const key = `${sourceLanguage}->${targetLanguage}`;

    let translator = translatorCache.get(key);
    if (!translator) {
      if (typeof self !== 'undefined' && self.Translator && typeof self.Translator.create === 'function') {
        if (typeof self.Translator.availability === 'function') {
          const avail = await self.Translator.availability({ sourceLanguage, targetLanguage });
          if (avail === 'downloadable' || avail === 'downloading') {
            if (!translatorWarmups.has(key)) {
              translatorWarmups.add(key);
              void self.Translator.create({ sourceLanguage, targetLanguage }).catch(() => {});
            }
            return null;
          }
          if (avail !== 'available') return null;
        }
        translator = await self.Translator.create({ sourceLanguage, targetLanguage });
      } else if (
        typeof self !== 'undefined' &&
        self.translation &&
        typeof self.translation.createTranslator === 'function'
      ) {
        translator = await self.translation.createTranslator({ sourceLanguage, targetLanguage });
      } else {
        return null;
      }
      if (translator && typeof translator.translate === 'function') {
        translatorCache.set(key, translator);
      } else {
        return null;
      }
    }

    const out = await translator.translate(text);
    return typeof out === 'string' && out.trim() ? out.trim() : null;
  }

  function translateWithLingoX(text) {
    return new Promise((resolve) => {
      chrome.runtime.sendMessage(
        { type: 'translateText', payload: { text, target: 'auto' } },
        (res) => {
          if (chrome.runtime.lastError || !res || !res.ok || !res.translation) {
            resolve(null);
            return;
          }
          resolve({
            translation: String(res.translation).trim(),
            engine: res.engine === 'fast' ? '快速' : 'AI',
          });
        },
      );
    });
  }

  async function toggleParagraphTranslation(targetEl) {
    if (!targetEl) return;
    const existingBox = targetEl.closest ? targetEl.closest('[data-lx-translation="1"]') : null;
    if (existingBox) {
      existingBox.remove();
      return;
    }

    const blockEl = blockElementAround(targetEl);
    if (!blockEl) return;

    const nextEl = blockEl.nextElementSibling;
    if (nextEl && nextEl.dataset && nextEl.dataset.lxTranslation === '1') {
      nextEl.remove();
      return;
    }

    let paragraph = (blockEl.innerText || blockEl.textContent || '')
      .replace(/\s+/g, ' ')
      .trim();
    if (paragraph.length < 2) return;
    if (paragraph.length > 2000) {
      paragraph = paragraph.slice(0, 2000);
    }

    const box = document.createElement('div');
    box.dataset.lxTranslation = '1';
    box.style.cssText = [
      'margin: 4px 0 8px 0',
      'padding: 4px 10px',
      'border-left: 2px solid rgba(59, 130, 246, 0.55)',
      'font-size: 0.94em',
      'line-height: 1.55',
      'color: inherit',
      'opacity: 0.82',
      'white-space: pre-wrap',
    ].join(';');
    box.textContent = '翻译中…';
    blockEl.insertAdjacentElement('afterend', box);

    let translated = null;
    let engineLabel = '';
    try {
      translated = await translateWithChromeBuiltIn(paragraph);
      if (translated) engineLabel = '内置';
    } catch (_) {
      translated = null;
    }
    if (!translated) {
      const remote = await translateWithLingoX(paragraph);
      if (remote && remote.translation) {
        translated = remote.translation;
        engineLabel = remote.engine;
      }
    }
    if (!box.isConnected) return;
    if (translated) {
      box.textContent = '';
      box.appendChild(document.createTextNode(translated));
      if (engineLabel) {
        const badge = document.createElement('span');
        badge.textContent = `（${engineLabel}）`;
        badge.style.cssText = 'margin-left: 6px; font-size: 0.78em; opacity: 0.55;';
        box.appendChild(badge);
      }
      const splitBtn = document.createElement('button');
      splitBtn.type = 'button';
      splitBtn.textContent = 'AI 拆卡';
      splitBtn.style.cssText = [
        'margin-left: 8px',
        'padding: 1px 6px',
        'font-size: 0.75em',
        'line-height: 1.4',
        'color: inherit',
        'background: transparent',
        'border: 1px solid currentColor',
        'border-radius: 4px',
        'opacity: 0.65',
        'cursor: pointer',
      ].join(';');
      splitBtn.addEventListener('click', (ev) => {
        ev.preventDefault();
        ev.stopPropagation();
        chrome.runtime.sendMessage(
          {
            type: 'openQuery',
            payload: {
              text:
                '请从以下英文段落中提炼值得学习的生词、实用短语或核心句型并生成复习卡片：\n\n' +
                paragraph,
            },
          },
          () => {
            void chrome.runtime.lastError;
          },
        );
      });
      box.appendChild(splitBtn);
    } else {
      box.style.opacity = '0.65';
      box.textContent = '翻译失败：当前浏览器未开启内置翻译且 LingoX AI 未配置';
    }
  }

  function isShiftEvent(e) {
    return e.key === 'Shift' || e.code === 'ShiftLeft' || e.code === 'ShiftRight';
  }

  document.addEventListener(
    'keydown',
    (e) => {
      if (isShiftEvent(e) && !e.repeat && !e.ctrlKey && !e.altKey && !e.metaKey) {
        shiftTapPending = true;
      } else {
        shiftTapPending = false;
      }
      if (e.altKey && !e.ctrlKey && !e.metaKey && e.key.toLowerCase() === 'l') {
        sendCurrentSelection();
      }
    },
    true,
  );

  document.addEventListener(
    'keyup',
    (e) => {
      if (!isShiftEvent(e) || !shiftTapPending) return;
      shiftTapPending = false;
      if (!settings.shiftTranslate) return;
      if (isEditableTarget(document.activeElement)) return;
      let el = lastMouse ? document.elementFromPoint(lastMouse.x, lastMouse.y) : null;
      if (!el) {
        const hovered = document.querySelectorAll(':hover');
        if (hovered.length > 0) el = hovered[hovered.length - 1];
      }
      if (el) {
        void toggleParagraphTranslation(el);
      }
    },
    true,
  );

  // --- Context menu selection capture ---
  chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (!msg || msg.type !== 'captureSelectionContext') return false;
    const sel = window.getSelection();
    const selected = sel && !sel.isCollapsed ? sel.toString().trim() : '';
    const text = selected || (msg.fallbackText || '').trim();
    if (!text) {
      sendResponse({ ok: false });
      return false;
    }
    const context =
      sel && !sel.isCollapsed && sel.anchorNode
        ? extractSentenceFromText(blockTextAround(sel.anchorNode), text)
        : '';
    openNativePopup({
      text,
      context,
      url: isYouTube() ? youtubeTimestampUrl() : location.href,
      title: document.title,
      app: isYouTube() ? 'YouTube' : 'Browser',
    });
    sendResponse({ ok: true });
    return false;
  });

  // --- Selection capture (autoSelect or Alt+L) ---
  function sendCurrentSelection() {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed) return;
    const text = sel.toString().trim();
    if (!text || text.length > 500) return;
    const context = extractSentenceFromText(blockTextAround(sel.anchorNode), text);
    openNativePopup({
      text,
      context,
      url: isYouTube() ? youtubeTimestampUrl() : location.href,
      title: document.title,
      app: isYouTube() ? 'YouTube' : 'Browser',
    });
  }

  document.addEventListener('mouseup', (e) => {
    if (!settings.autoSelect) return;
    if (isEditableTarget(e.target)) return;
    setTimeout(sendCurrentSelection, 20);
  });
})();
