(() => {
  const DEFAULT_SETTINGS = {
    ytCaptions: true,
    altClick: true,
    autoSelect: false,
  };
  const WORD_RE = /[A-Za-z][A-Za-z'-]*/g;
  const SINGLE_WORD_RE = /^[A-Za-z][A-Za-z'-]*$/;

  let settings = { ...DEFAULT_SETTINGS };
  let ytObserver = null;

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

  function blockTextAround(node) {
    let el = node && node.nodeType === Node.TEXT_NODE ? node.parentElement : node;
    while (el && el !== document.body) {
      const display = getComputedStyle(el).display;
      if (display === 'block' || display === 'list-item' || display === 'table-cell' || el.tagName === 'P') {
        return el.innerText || el.textContent || '';
      }
      el = el.parentElement;
    }
    return '';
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

  // --- Web page word capture (Alt + Click) ---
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

    const word = text.slice(start, end).replace(/^['-]+|['-]+$/g, '');
    if (!word || !SINGLE_WORD_RE.test(word)) return null;

    const context = extractSentenceFromText(blockTextAround(textNode), word);
    return { word, context };
  }

  document.addEventListener(
    'click',
    (e) => {
      if (!settings.altClick || !e.altKey || e.button !== 0) return;
      if (e.target && e.target.closest && e.target.closest('[data-lx-word]')) return;
      const hit = wordAtPoint(e.clientX, e.clientY);
      if (!hit) return;

      e.preventDefault();
      e.stopPropagation();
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
    if (e.target && e.target.closest && e.target.closest('input, textarea, [contenteditable="true"]')) {
      return;
    }
    setTimeout(sendCurrentSelection, 20);
  });

  document.addEventListener('keydown', (e) => {
    if (e.altKey && !e.ctrlKey && !e.metaKey && e.key.toLowerCase() === 'l') {
      sendCurrentSelection();
    }
  });
})();
