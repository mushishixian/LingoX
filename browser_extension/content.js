(() => {
  const VALID_WORD_TRIGGERS = new Set(['ctrl_hover', 'ctrl_click', 'alt_click', 'off']);
  const DEFAULT_SETTINGS = {
    ytCaptions: true,
    wordTrigger: 'ctrl_hover',
    shiftTranslate: true,
    autoSelect: false,
    listeningAlignerReady: false,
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
      if (!changes[key]) continue;
      if (key === 'wordTrigger') {
        const nextVal = changes[key].newValue;
        settings.wordTrigger = VALID_WORD_TRIGGERS.has(nextVal)
          ? nextVal
          : DEFAULT_SETTINGS.wordTrigger;
      } else {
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
    if (!target) return false;
    if (target.isContentEditable) return true;
    if (!target.closest) return false;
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

  // --- YouTube clickable captions & learning enhancements ---
  const YT_STYLE_ID = 'lingox-yt-style';
  let knownCardWords = new Set();
  let ytCues = [];
  let ytLastCaptionText = '';
  let ytLoop = null;
  let ytBlindMode = false;
  let ytBilingual = false;
  let ytPausedByLingoX = false;
  let ytInternalSeek = false;
  let ytBoundVideo = null;
  let ytHudTimer = null;
  let ytRecording = null;
  let ytScanScheduled = false;
  let ytLastUrl = location.href;
  let ytSentences = [];
  let ytSentencesVideoId = '';
  let ytSentencesPromise = null;
  const ytTranslationCache = new Map();

  function isYouTube() {
    return location.hostname === 'youtube.com' || location.hostname.endsWith('.youtube.com');
  }

  function getYouTubeVideoId() {
    try {
      const u = new URL(location.href);
      const v = u.searchParams.get('v');
      if (v) return v;
      const m = u.pathname.match(/\/shorts\/([A-Za-z0-9_-]+)/);
      return m ? m[1] : '';
    } catch (_) {
      return '';
    }
  }

  function getYouTubePlayer() {
    return document.querySelector('.html5-video-player');
  }

  function getYouTubeVideo() {
    return document.querySelector('video');
  }

  function getCurrentCaptionText() {
    const win = document.querySelector('.ytp-caption-window-container');
    if (!win) return '';
    return Array.from(win.querySelectorAll('.ytp-caption-segment'))
      .map((el) => el.textContent || '')
      .join(' ')
      .replace(/\s+/g, ' ')
      .trim();
  }

  function youtubeTimestampUrl() {
    const url = new URL(location.href);
    const video = getYouTubeVideo();
    if (video && Number.isFinite(video.currentTime) && video.currentTime > 0) {
      url.searchParams.set('t', `${Math.floor(video.currentTime)}s`);
    }
    return url.toString();
  }

  function ensureYouTubeStyles() {
    if (document.getElementById(YT_STYLE_ID)) return;
    const style = document.createElement('style');
    style.id = YT_STYLE_ID;
    style.textContent = `
      [data-lx-known="1"] {
        border-bottom: 2px solid rgba(250, 204, 21, 0.88);
        padding-bottom: 1px;
      }
      .lx-yt-blind .ytp-caption-window-container {
        opacity: 0 !important;
        pointer-events: none !important;
      }
      .lx-yt-hud {
        position: absolute;
        top: 14px;
        right: 16px;
        z-index: 60;
        padding: 6px 12px;
        border-radius: 999px;
        background: rgba(15, 23, 42, 0.82);
        color: #f8fafc;
        font-size: 13px;
        font-weight: 500;
        pointer-events: none;
        transition: opacity 0.2s ease;
      }
      .lx-yt-bilingual {
        position: absolute;
        left: 50%;
        transform: translateX(-50%);
        bottom: 68px;
        max-width: 82%;
        z-index: 59;
        padding: 4px 12px;
        border-radius: 6px;
        background: rgba(8, 8, 8, 0.78);
        color: #fef08a;
        font-size: 16px;
        line-height: 1.4;
        text-align: center;
        pointer-events: none;
        text-shadow: 0 1px 2px rgba(0, 0, 0, 0.8);
      }
      .lx-yt-blind .lx-yt-bilingual {
        display: none !important;
      }
      .lx-yt-bar {
        display: inline-flex;
        align-items: center;
        gap: 4px;
        height: 100%;
        vertical-align: top;
        margin-right: 8px;
      }
      .lx-yt-btn {
        display: inline-flex;
        align-items: center;
        justify-content: center;
        height: 24px;
        padding: 0 7px;
        border: 1px solid rgba(255, 255, 255, 0.22);
        border-radius: 4px;
        background: rgba(15, 23, 42, 0.55);
        color: #f1f5f9;
        font-size: 12px;
        font-weight: 500;
        line-height: 1;
        cursor: pointer;
        white-space: nowrap;
        transition: background-color 0.15s ease, border-color 0.15s ease, color 0.15s ease;
      }
      .lx-yt-btn:hover {
        background: rgba(255, 255, 255, 0.22);
        border-color: rgba(255, 255, 255, 0.45);
        color: #ffffff;
      }
      .lx-yt-btn.is-active {
        background: rgba(250, 204, 21, 0.25);
        border-color: rgba(250, 204, 21, 0.85);
        color: #fef08a;
      }
      .lx-yt-btn.is-recording {
        background: rgba(239, 68, 68, 0.35);
        border-color: rgba(248, 113, 113, 0.9);
        color: #fecaca;
      }
    `;
    (document.head || document.documentElement).appendChild(style);
  }

  function refreshKnownCardWords(force = false) {
    chrome.runtime.sendMessage({ type: 'getCardWords', force }, (res) => {
      if (chrome.runtime.lastError || !res || !res.ok || !Array.isArray(res.words)) return;
      knownCardWords = new Set(res.words.map((w) => String(w).toLowerCase()));
    });
  }

  function isKnownCardWord(word) {
    if (!knownCardWords.size) return false;
    const lower = word.toLowerCase();
    if (knownCardWords.has(lower)) return true;
    if (lower.length > 4) {
      if (lower.endsWith('s') && knownCardWords.has(lower.slice(0, -1))) return true;
      if (lower.endsWith('es') && knownCardWords.has(lower.slice(0, -2))) return true;
      if (lower.endsWith('ed') && knownCardWords.has(lower.slice(0, -2))) return true;
      if (lower.endsWith('ing') && knownCardWords.has(lower.slice(0, -3))) return true;
    }
    return false;
  }

  function showYouTubeHud(message) {
    const player = getYouTubePlayer();
    if (!player) return;
    ensureYouTubeStyles();
    let hud = player.querySelector('.lx-yt-hud');
    if (!hud) {
      hud = document.createElement('div');
      hud.className = 'lx-yt-hud';
      player.appendChild(hud);
    }
    hud.textContent = message;
    hud.style.opacity = '1';
    if (ytHudTimer) clearTimeout(ytHudTimer);
    ytHudTimer = setTimeout(() => {
      if (hud.isConnected) hud.style.opacity = '0';
    }, 1800);
  }

  function setYouTubeBilingualText(text) {
    const player = getYouTubePlayer();
    if (!player) return;
    let el = player.querySelector('.lx-yt-bilingual');
    if (!text) {
      if (el) el.remove();
      return;
    }
    ensureYouTubeStyles();
    if (!el) {
      el = document.createElement('div');
      el.className = 'lx-yt-bilingual';
      player.appendChild(el);
    }
    if (el.textContent !== text) {
      el.textContent = text;
    }
  }

  async function updateYouTubeBilingual(text) {
    if (!ytBilingual || !text) {
      setYouTubeBilingualText('');
      return;
    }
    const cached = ytTranslationCache.get(text);
    if (cached) {
      setYouTubeBilingualText(cached);
      return;
    }
    let translated = null;
    try {
      translated = await translateWithChromeBuiltIn(text);
    } catch (_) {
      translated = null;
    }
    if (!translated) {
      const remote = await translateWithLingoX(text);
      if (remote && remote.translation) {
        translated = remote.translation;
      }
    }
    if (!translated) return;
    if (ytTranslationCache.size >= 100) {
      const firstKey = ytTranslationCache.keys().next().value;
      ytTranslationCache.delete(firstKey);
    }
    ytTranslationCache.set(text, translated);
    if (ytBilingual && ytLastCaptionText === text) {
      setYouTubeBilingualText(translated);
    }
  }

  function seekYouTubeTo(video, timeSec) {
    ytInternalSeek = true;
    video.currentTime = Math.max(0, timeSec);
    setTimeout(() => {
      ytInternalSeek = false;
    }, 120);
  }

  function bindYouTubeVideoEvents() {
    const video = getYouTubeVideo();
    if (!video || video === ytBoundVideo) return;
    ytBoundVideo = video;
    video.addEventListener('timeupdate', () => {
      if (ytLoop && video.currentTime >= ytLoop.end) {
        seekYouTubeTo(video, ytLoop.start);
      }
    });
    video.addEventListener('play', () => {
      ytPausedByLingoX = false;
    });
    video.addEventListener('seeking', () => {
      if (ytInternalSeek || !ytLoop) return;
      if (video.currentTime < ytLoop.start - 0.5 || video.currentTime > ytLoop.end + 0.5) {
        ytLoop = null;
        syncYouTubeControls();
        showYouTubeHud('单句循环已取消');
      }
    });
  }

  function resetYouTubeVideoState() {
    if (ytRecording) {
      ytRecording.stop();
    }
    ytLastUrl = location.href;
    ytCues = [];
    ytLastCaptionText = '';
    ytLoop = null;
    ytPausedByLingoX = false;
    setYouTubeBilingualText('');
    const player = getYouTubePlayer();
    if (player) {
      player.classList.toggle('lx-yt-blind', ytBlindMode);
    }
    if (isYouTube() && settings.ytCaptions) {
      refreshKnownCardWords();
      const vid = getYouTubeVideoId();
      if (vid && vid !== ytSentencesVideoId) {
        ytSentences = [];
        ytSentencesVideoId = '';
        ytSentencesPromise = null;
        void ensureYouTubeSentences();
      }
    }
    syncYouTubeControls();
  }

  function extractJsonArrayAfter(text, marker) {
    const idx = text.indexOf(marker);
    if (idx < 0) return null;
    const start = text.indexOf('[', idx + marker.length);
    if (start < 0) return null;
    let depth = 0;
    let inStr = false;
    let escape = false;
    for (let i = start; i < text.length; i++) {
      const ch = text[i];
      if (inStr) {
        if (escape) {
          escape = false;
        } else if (ch === '\\') {
          escape = true;
        } else if (ch === '"') {
          inStr = false;
        }
        continue;
      }
      if (ch === '"') {
        inStr = true;
      } else if (ch === '[') {
        depth += 1;
      } else if (ch === ']') {
        depth -= 1;
        if (depth === 0) {
          try {
            return JSON.parse(text.slice(start, i + 1));
          } catch (_) {
            return null;
          }
        }
      }
    }
    return null;
  }

  function pickEnglishCaptionTrack(tracks) {
    if (!Array.isArray(tracks) || tracks.length === 0) return null;
    return (
      tracks.find((t) => t && String(t.languageCode || '').startsWith('en') && t.kind !== 'asr') ||
      tracks.find((t) => t && String(t.languageCode || '').startsWith('en')) ||
      tracks[0]
    );
  }

  const ABBR_RE = /^(?:Mr|Mrs|Ms|Dr|Prof|Sr|Jr|St|vs|etc|e\.g|i\.e|U\.S|U\.K)\.$/i;

  function pushTimedTextWithMidSplit(tokens, text, startSec, endSec) {
    if (!text) return;
    if (/^\[[^\]]+\]$|^\([^)]+\)$/.test(text)) return;
    const parts = [];
    const re = /[^.?!]+(?:[.?!]+["')\]]*|$)/g;
    let m;
    while ((m = re.exec(text)) !== null) {
      const part = m[0].trim();
      if (part) parts.push(part);
    }
    if (parts.length <= 1) {
      tokens.push({ text, startSec, endSec });
      return;
    }
    const merged = [];
    for (const p of parts) {
      if (merged.length > 0) {
        const prev = merged[merged.length - 1];
        const prevLast = prev.split(/\s+/).pop() || '';
        if (ABBR_RE.test(prevLast)) {
          merged[merged.length - 1] = `${prev} ${p}`;
          continue;
        }
      }
      merged.push(p);
    }
    const totalChars = merged.reduce((sum, p) => sum + p.length, 0) || 1;
    const totalDur = Math.max(0.2, endSec - startSec);
    let cursor = startSec;
    for (let i = 0; i < merged.length; i++) {
      const p = merged[i];
      const dur = i === merged.length - 1 ? endSec - cursor : (totalDur * p.length) / totalChars;
      const nextCursor = Math.min(endSec, cursor + Math.max(0.15, dur));
      tokens.push({ text: p, startSec: cursor, endSec: Math.max(cursor + 0.15, nextCursor) });
      cursor = nextCursor;
    }
  }

  function groupTokensToSentences(tokens) {
    if (tokens.length === 0) return [];
    const hasPunctuation = tokens.some((t) => {
      const lw = t.text.split(/\s+/).pop() || '';
      return /[.?!]["')\]]*$/.test(lw) && !ABBR_RE.test(lw);
    });
    const sentences = [];
    let buf = [];
    let sentStart = 0;
    let lastEnd = 0;

    const flush = (endSec) => {
      if (buf.length === 0) return;
      const joined = buf.join(' ').replace(/\s+/g, ' ').trim();
      if (joined) {
        sentences.push({
          text: joined,
          startSec: sentStart,
          endSec: Math.max(sentStart + 0.5, endSec),
        });
      }
      buf = [];
    };

    for (let i = 0; i < tokens.length; i++) {
      const tok = tokens[i];
      if (buf.length > 0) {
        const gap = tok.startSec - lastEnd;
        const wordCount = buf.join(' ').split(/\s+/).filter(Boolean).length;
        const prevText = buf[buf.length - 1];
        const prevClauseEnd = /[,;:—–-]["')\]]*$/.test(prevText);
        if (hasPunctuation) {
          const hitRunOn =
            wordCount >= 45 ||
            tok.startSec - sentStart >= 20 ||
            (wordCount >= 32 && (prevClauseEnd || gap >= 0.7));
          if (hitRunOn) {
            flush(Math.min(lastEnd + 0.25, tok.startSec));
          }
        } else if ((gap >= 0.8 && wordCount >= 5) || wordCount >= 30 || tok.startSec - sentStart >= 14) {
          flush(Math.min(lastEnd + 0.25, tok.startSec));
        }
      }
      if (buf.length === 0) {
        sentStart = tok.startSec;
      }
      buf.push(tok.text);
      lastEnd = tok.endSec;

      const lastWord = tok.text.split(/\s+/).pop() || '';
      if (/[.?!]["')\]]*$/.test(lastWord) && !ABBR_RE.test(lastWord)) {
        const nextTok = tokens[i + 1];
        const endSec = nextTok ? Math.min(tok.endSec, nextTok.startSec) : tok.endSec;
        flush(endSec);
      }
    }
    flush(lastEnd);
    return sentences;
  }

  function parseJson3Sentences(data) {
    const events = data && Array.isArray(data.events) ? data.events : [];
    const tokens = [];
    for (const ev of events) {
      if (!ev || !Array.isArray(ev.segs) || typeof ev.tStartMs !== 'number') continue;
      const baseMs = ev.tStartMs;
      const evDurMs = typeof ev.dDurationMs === 'number' ? ev.dDurationMs : 0;
      const segs = ev.segs;
      for (let i = 0; i < segs.length; i++) {
        const seg = segs[i];
        const raw = seg && typeof seg.utf8 === 'string' ? seg.utf8.replace(/\n/g, ' ') : '';
        const text = raw.replace(/\s+/g, ' ').trim();
        if (!text) continue;
        const offsetMs = typeof seg.tOffsetMs === 'number' ? seg.tOffsetMs : 0;
        const startSec = Math.max(0, (baseMs + offsetMs) / 1000);
        let endSec = startSec + 0.45;
        if (i + 1 < segs.length && typeof segs[i + 1]?.tOffsetMs === 'number') {
          endSec = Math.max(startSec + 0.15, (baseMs + segs[i + 1].tOffsetMs) / 1000);
        } else if (evDurMs > offsetMs) {
          const words = text.split(/\s+/).filter(Boolean).length;
          const spokenCapMs = Math.max(400, words * 420);
          const durMs = Math.min(evDurMs - offsetMs, spokenCapMs);
          endSec = Math.max(startSec + 0.15, (baseMs + offsetMs + durMs) / 1000);
        }
        pushTimedTextWithMidSplit(tokens, text, startSec, endSec);
      }
    }
    return groupTokensToSentences(tokens);
  }

  function parseXmlTimedtextSentences(xmlText) {
    try {
      const doc = new DOMParser().parseFromString(xmlText, 'text/xml');
      const nodes = doc.querySelectorAll('p, text');
      const tokens = [];
      for (const node of nodes) {
        const text = (node.textContent || '').replace(/\s+/g, ' ').trim();
        if (!text) continue;
        let startSec = 0;
        let durSec = 2.0;
        if (node.hasAttribute('t')) {
          startSec = Math.max(0, Number(node.getAttribute('t')) / 1000);
          durSec = Math.max(0.3, (Number(node.getAttribute('d')) || 2000) / 1000);
        } else if (node.hasAttribute('start')) {
          startSec = Math.max(0, Number(node.getAttribute('start')));
          durSec = Math.max(0.3, Number(node.getAttribute('dur')) || 2.0);
        } else {
          continue;
        }
        if (!Number.isFinite(startSec) || !Number.isFinite(durSec)) continue;
        pushTimedTextWithMidSplit(tokens, text, startSec, startSec + durSec);
      }
      return groupTokensToSentences(tokens);
    } catch (_) {
      return [];
    }
  }

  window.addEventListener('message', (e) => {
    if (e.source !== window || !e.data || e.data.source !== 'lingox-yt' || e.data.type !== 'timedtext') {
      return;
    }
    if (!isYouTube()) return;
    const rawUrl = String(e.data.url || '');
    const body = String(e.data.body || '').trim();
    if (!body) return;
    const curVid = getYouTubeVideoId();
    try {
      const u = new URL(rawUrl, location.origin);
      const v = u.searchParams.get('v') || '';
      if (v && curVid && v !== curVid) return;
      const lang = (u.searchParams.get('lang') || '').toLowerCase();
      if (lang && !lang.startsWith('en') && ytSentences.length > 0) return;
    } catch (_) {}

    let parsed = [];
    if (body.startsWith('{')) {
      try {
        parsed = parseJson3Sentences(JSON.parse(body));
      } catch (_) {
        parsed = [];
      }
    } else if (body.startsWith('<')) {
      parsed = parseXmlTimedtextSentences(body);
    }
    if (parsed.length > 0) {
      ytSentences = parsed;
      ytSentencesVideoId = curVid;
    }
  });

  async function ensureYouTubeSentences() {
    if (!isYouTube()) return [];
    const videoId = getYouTubeVideoId();
    if (!videoId) return [];
    if (ytSentencesVideoId === videoId && ytSentences.length > 0) {
      return ytSentences;
    }
    if (ytSentencesVideoId === videoId && ytSentencesPromise) {
      return ytSentencesPromise;
    }
    ytSentencesVideoId = videoId;
    ytSentencesPromise = (async () => {
      try {
        const pageRes = await fetch(location.href, { credentials: 'include' });
        if (!pageRes.ok) return [];
        const html = await pageRes.text();
        const tracks = extractJsonArrayAfter(html, '"captionTracks":');
        const track = pickEnglishCaptionTrack(tracks);
        if (!track || !track.baseUrl) return [];
        const trackUrl = new URL(track.baseUrl);
        trackUrl.searchParams.set('fmt', 'json3');
        const subRes = await fetch(trackUrl.toString(), { credentials: 'include' });
        if (!subRes.ok) return [];
        const json = await subRes.json();
        const parsed = parseJson3Sentences(json);
        if (getYouTubeVideoId() === videoId) {
          ytSentences = parsed;
        }
        return parsed;
      } catch (_) {
        return [];
      }
    })();
    return ytSentencesPromise;
  }

  function findSentenceIndexAt(timeSec) {
    if (ytSentences.length === 0) return -1;
    let lastBefore = -1;
    for (let i = 0; i < ytSentences.length; i++) {
      const s = ytSentences[i];
      if (timeSec >= s.startSec - 0.1 && timeSec <= s.endSec + 0.1) {
        return i;
      }
      if (s.startSec <= timeSec) {
        lastBefore = i;
      } else {
        break;
      }
    }
    return lastBefore;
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

    ensureYouTubeStyles();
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
      if (isKnownCardWord(word)) {
        span.dataset.lxKnown = '1';
      }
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
    if (ytLastUrl !== location.href) {
      resetYouTubeVideoState();
    }
    bindYouTubeVideoEvents();
    syncYouTubeControls();
    const segments = document.querySelectorAll('.ytp-caption-window-container .ytp-caption-segment');
    for (const seg of segments) {
      decorateCaptionSegment(seg);
    }
    const captionText = getCurrentCaptionText();
    const video = getYouTubeVideo();
    if (captionText && captionText !== ytLastCaptionText && video) {
      ytLastCaptionText = captionText;
      const cueStart = Math.max(0, video.currentTime - 0.35);
      const prevCue = ytCues[ytCues.length - 1];
      if (prevCue && isRollingContinuation(prevCue.text, captionText, video.currentTime - prevCue.startTime)) {
        prevCue.text = captionText;
        prevCue.endTime = video.currentTime;
      } else if (!prevCue || prevCue.text !== captionText) {
        if (prevCue && prevCue.endTime < video.currentTime) {
          prevCue.endTime = video.currentTime;
        }
        ytCues.push({
          text: captionText,
          startTime: Math.max(0, video.currentTime - 0.6),
          endTime: video.currentTime,
        });
        if (ytCues.length > 120) ytCues.shift();
      }
      if (ytRecording && typeof ytRecording.onCaption === 'function') {
        ytRecording.onCaption(captionText);
      }
      if (ytLoop && ytLoop.pendingEnd && video.currentTime > ytLoop.start + 0.6) {
        ytLoop.end = video.currentTime;
        ytLoop.pendingEnd = false;
      }
      if (ytBilingual) {
        void updateYouTubeBilingual(captionText);
      }
    } else if (!captionText && ytBilingual) {
      setYouTubeBilingualText('');
    }
  }

  function syncYouTubeObserver() {
    if (!isYouTube()) return;
    if (!settings.ytCaptions) {
      if (ytObserver) {
        ytObserver.disconnect();
        ytObserver = null;
      }
      ytLoop = null;
      ytBlindMode = false;
      ytBilingual = false;
      setYouTubeBilingualText('');
      const player = getYouTubePlayer();
      if (player) player.classList.remove('lx-yt-blind');
      syncYouTubeControls();
      return;
    }
    ensureYouTubeStyles();
    refreshKnownCardWords();
    void ensureYouTubeSentences();
    if (!ytObserver) {
      ytObserver = new MutationObserver(scheduleYouTubeScan);
      ytObserver.observe(document.documentElement, {
        childList: true,
        subtree: true,
        characterData: true,
      });
    }
    scanYouTubeCaptions();
  }

  function scheduleYouTubeScan() {
    if (ytScanScheduled) return;
    ytScanScheduled = true;
    requestAnimationFrame(() => {
      ytScanScheduled = false;
      scanYouTubeCaptions();
    });
  }

  window.addEventListener('yt-navigate-finish', resetYouTubeVideoState);

  window.addEventListener('focus', () => {
    if (!isYouTube() || !settings.ytCaptions || !ytPausedByLingoX) return;
    const video = getYouTubeVideo();
    ytPausedByLingoX = false;
    if (video && video.paused) {
      video.play().catch(() => {});
      showYouTubeHud('已继续播放');
    }
  });

  function ytPrevCue(video) {
    if (!video) return;
    const now = video.currentTime;
    if (ytSentences.length > 0) {
      const idx = findSentenceIndexAt(now);
      if (idx >= 0) {
        const cur = ytSentences[idx];
        const targetIdx = now - cur.startSec > 1.2 ? idx : Math.max(0, idx - 1);
        seekYouTubeTo(video, Math.max(0, ytSentences[targetIdx].startSec - 0.1));
        showYouTubeHud('上一句');
        return;
      }
    }
    const lastCue = ytCues[ytCues.length - 1];
    const prevCue = ytCues.length >= 2 ? ytCues[ytCues.length - 2] : null;
    let targetTime = Math.max(0, now - 3);
    if (lastCue && now - lastCue.startTime > 1.2) {
      targetTime = lastCue.startTime;
    } else if (prevCue) {
      targetTime = prevCue.startTime;
    }
    seekYouTubeTo(video, targetTime);
    showYouTubeHud('上一句');
  }

  function ytToggleLoop(video) {
    if (!video) return;
    if (ytLoop) {
      ytLoop = null;
      showYouTubeHud('单句循环已关闭');
    } else {
      const idx = findSentenceIndexAt(video.currentTime);
      if (idx >= 0) {
        const sent = ytSentences[idx];
        const start = Math.max(0, sent.startSec - 0.1);
        const end = sent.endSec + 0.2;
        ytLoop = { start, end, pendingEnd: false };
        seekYouTubeTo(video, start);
      } else {
        const lastCue = ytCues[ytCues.length - 1];
        const start = lastCue && video.currentTime - lastCue.startTime < 12
          ? lastCue.startTime
          : Math.max(0, video.currentTime - 3);
        ytLoop = { start, end: video.currentTime + 4, pendingEnd: true };
        seekYouTubeTo(video, start);
      }
      if (video.paused) video.play().catch(() => {});
      showYouTubeHud('单句循环已开启');
    }
    syncYouTubeControls();
  }

  function ytNextCue(video) {
    if (!video) return;
    if (ytSentences.length > 0) {
      const next = ytSentences.find((s) => s.startSec > video.currentTime + 0.3);
      if (next) {
        seekYouTubeTo(video, Math.max(0, next.startSec - 0.1));
        showYouTubeHud('下一句');
        return;
      }
    }
    const nextCue = ytCues.find((c) => c.startTime > video.currentTime + 0.3);
    seekYouTubeTo(video, nextCue ? nextCue.startTime : video.currentTime + 3);
    showYouTubeHud('下一句');
  }

  function ytToggleBlind() {
    ytBlindMode = !ytBlindMode;
    ensureYouTubeStyles();
    const player = getYouTubePlayer();
    if (player) player.classList.toggle('lx-yt-blind', ytBlindMode);
    syncYouTubeControls();
    showYouTubeHud(ytBlindMode ? '盲听模式：隐藏字幕' : '盲听模式：显示字幕');
  }

  function ytToggleBilingual() {
    ytBilingual = !ytBilingual;
    if (ytBilingual) {
      const cur = getCurrentCaptionText();
      if (cur) void updateYouTubeBilingual(cur);
      showYouTubeHud('双语字幕已开启');
    } else {
      setYouTubeBilingualText('');
      showYouTubeHud('双语字幕已关闭');
    }
    syncYouTubeControls();
  }

  function ytCaptureSentence(video) {
    if (!video) return;
    const sentence = getCurrentCaptionText() || (ytCues[ytCues.length - 1]?.text ?? '');
    if (!sentence) {
      showYouTubeHud('当前无字幕可收藏');
      return;
    }
    if (!video.paused) {
      video.pause();
      ytPausedByLingoX = true;
    }
    openNativePopup({
      text: sentence,
      context: sentence,
      url: youtubeTimestampUrl(),
      title: document.title,
      app: 'YouTube',
    });
    showYouTubeHud('已发送整句到 LingoX');
  }

  function encodeMonoWav16k(audioBuffer) {
    const samples = audioBuffer.getChannelData(0);
    const dataLen = samples.length * 2;
    const buffer = new ArrayBuffer(44 + dataLen);
    const view = new DataView(buffer);
    const writeStr = (offset, str) => {
      for (let i = 0; i < str.length; i++) view.setUint8(offset + i, str.charCodeAt(i));
    };
    writeStr(0, 'RIFF');
    view.setUint32(4, 36 + dataLen, true);
    writeStr(8, 'WAVE');
    writeStr(12, 'fmt ');
    view.setUint32(16, 16, true);
    view.setUint16(20, 1, true);
    view.setUint16(22, 1, true);
    view.setUint32(24, 16000, true);
    view.setUint32(28, 32000, true);
    view.setUint16(32, 2, true);
    view.setUint16(34, 16, true);
    writeStr(36, 'data');
    view.setUint32(40, dataLen, true);
    let offset = 44;
    for (let i = 0; i < samples.length; i++) {
      const s = Math.max(-1, Math.min(1, samples[i]));
      view.setInt16(offset, s < 0 ? s * 0x8000 : s * 0x7fff, true);
      offset += 2;
    }
    const bytes = new Uint8Array(buffer);
    let bin = '';
    for (let i = 0; i < bytes.length; i += 0x8000) {
      bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    }
    return btoa(bin);
  }

  async function blobToWavBase64(blob) {
    try {
      const Ctx = window.AudioContext || window.webkitAudioContext;
      const OfflineCtx = window.OfflineAudioContext || window.webkitOfflineAudioContext;
      if (!Ctx || !OfflineCtx) return null;
      const ctx = new Ctx();
      try {
        const raw = await ctx.decodeAudioData(await blob.arrayBuffer());
        const targetLen = Math.max(1, Math.ceil(raw.duration * 16000));
        const offline = new OfflineCtx(1, targetLen, 16000);
        const src = offline.createBufferSource();
        src.buffer = raw;
        src.connect(offline.destination);
        src.start(0);
        const resampled = await offline.startRendering();
        return encodeMonoWav16k(resampled);
      } finally {
        void ctx.close();
      }
    } catch (_) {
      return null;
    }
  }

  function isRollingContinuation(prevText, nextText, elapsedSec) {
    if (!prevText || !nextText || elapsedSec > 10) return false;
    const prevLower = prevText.toLowerCase();
    const nextLower = nextText.toLowerCase();
    if (nextLower.startsWith(prevLower)) return true;
    const prevWords = prevLower.split(/\s+/).filter(Boolean);
    const nextWords = nextLower.split(/\s+/).filter(Boolean);
    return (
      prevWords.length >= 2 &&
      nextWords.length >= 2 &&
      prevWords[0] === nextWords[0] &&
      prevWords[1] === nextWords[1]
    );
  }

  function formatYtTime(sec) {
    const s = Math.max(0, Math.floor(sec));
    const m = Math.floor(s / 60);
    const r = s % 60;
    return `${String(m).padStart(2, '0')}:${String(r).padStart(2, '0')}`;
  }

  async function ytRecordListening(video) {
    if (!video) return;
    if (ytRecording) {
      ytRecording.stop();
      return;
    }
    await ensureYouTubeSentences();
    const hasLoop = Boolean(ytLoop && !ytLoop.pendingEnd);
    const sentIdx = findSentenceIndexAt(hasLoop ? ytLoop.start + 0.2 : video.currentTime);
    const matchedSentence = sentIdx >= 0 ? ytSentences[sentIdx] : null;

    const initialCaption =
      (matchedSentence ? matchedSentence.text : '') ||
      getCurrentCaptionText() ||
      (ytCues[ytCues.length - 1]?.text ?? '');
    if (!initialCaption) {
      showYouTubeHud('当前无字幕可录制');
      return;
    }
    const nextSent = sentIdx >= 0 && sentIdx + 1 < ytSentences.length ? ytSentences[sentIdx + 1] : null;
    const lastCue = ytCues[ytCues.length - 1];
    const useWideAlignMargin = Boolean(settings.listeningAlignerReady && matchedSentence && !hasLoop);
    const start = hasLoop
      ? ytLoop.start
      : matchedSentence
      ? Math.max(0, matchedSentence.startSec - (useWideAlignMargin ? 1.2 : 0.4))
      : Math.max(0, (lastCue ? lastCue.startTime : video.currentTime - 3) - 0.35);
    const autoEnd = hasLoop
      ? ytLoop.end + 0.1
      : useWideAlignMargin
      ? matchedSentence.endSec + 1.2
      : matchedSentence
      ? Math.max(
          start + 0.8,
          nextSent
            ? Math.min(matchedSentence.endSec, nextSent.startSec - 0.1)
            : matchedSentence.endSec,
        )
      : null;
    const urlObj = new URL(location.href);
    if (start > 0) urlObj.searchParams.set('t', `${Math.floor(start)}s`);
    const url = urlObj.toString();

    const recordedSegments = [initialCaption];
    const collectCaption = (text) => {
      if (matchedSentence || !text) return;
      const last = recordedSegments[recordedSegments.length - 1];
      if (last && isRollingContinuation(last, text, 10)) {
        recordedSegments[recordedSegments.length - 1] = text;
      } else if (last !== text) {
        recordedSegments.push(text);
      }
    };

    const sendCard = async (audioBase64) => {
      const sentence = recordedSegments.join(' ').replace(/\s+/g, ' ').trim() || initialCaption;
      let translation = '';
      try {
        translation = (await translateWithChromeBuiltIn(sentence)) || '';
      } catch (_) {}
      chrome.runtime.sendMessage(
        {
          type: 'saveListeningCard',
          payload: {
            text: sentence,
            translation,
            url,
            title: document.title,
            audioBase64: audioBase64 || '',
            audioExt: 'wav',
          },
        },
        (res) => {
          if (chrome.runtime.lastError || !res || !res.ok) {
            showYouTubeHud('保存失败：请确认 LingoX 桌面端已启动');
            return;
          }
          showYouTubeHud(
            res.aligned
              ? '已加入听力练习（智能对齐裁剪）'
              : res.hasAudio
              ? '已加入听力练习（含原声）'
              : '已加入听力练习（TTS）',
          );
        },
      );
    };

    const stream = typeof video.captureStream === 'function'
      ? video.captureStream()
      : (typeof video.mozCaptureStream === 'function' ? video.mozCaptureStream() : null);
    const audioTracks = stream ? stream.getAudioTracks() : [];
    if (audioTracks.length === 0 || typeof MediaRecorder === 'undefined') {
      void sendCard(null);
      return;
    }

    let recorder;
    try {
      recorder = new MediaRecorder(new MediaStream(audioTracks));
    } catch (_) {
      void sendCard(null);
      return;
    }

    const chunks = [];
    const wasPaused = video.paused;
    let safetyTimer = null;
    let seekFallbackTimer = null;
    let hudInterval = null;
    let tailTimer = null;
    let warmupTimer = null;
    let rafId = null;
    let started = false;
    let stopping = false;
    let recordStartedAt = 0;

    const watchEnd = () => {
      if (!started || stopping || !ytRecording || autoEnd === null) return;
      if (video.currentTime >= autoEnd) {
        ytRecording.stop(true);
        return;
      }
      rafId = requestAnimationFrame(watchEnd);
    };

    const cleanupListeners = () => {
      if (safetyTimer) clearTimeout(safetyTimer);
      if (seekFallbackTimer) clearTimeout(seekFallbackTimer);
      if (hudInterval) clearInterval(hudInterval);
      if (tailTimer) clearTimeout(tailTimer);
      if (warmupTimer) clearTimeout(warmupTimer);
      if (rafId !== null) {
        cancelAnimationFrame(rafId);
        rafId = null;
      }
    };

    const finishRecorder = () => {
      if (recorder.state !== 'inactive') recorder.stop();
    };

    ytRecording = {
      onCaption: collectCaption,
      stop: (immediate = false) => {
        if (stopping) return;
        if (!started) {
          cleanupListeners();
          ytRecording = null;
          syncYouTubeControls();
          return;
        }
        stopping = true;
        if (immediate) {
          finishRecorder();
        } else {
          tailTimer = setTimeout(finishRecorder, 180);
        }
      },
    };
    syncYouTubeControls();
    showYouTubeHud(
      autoEnd !== null
        ? `正在录制整句 ${formatYtTime(start)} - ${formatYtTime(autoEnd)}`
        : `从 ${formatYtTime(start)} 开始录制（听完点「停止」或按 Q）`,
    );

    recorder.ondataavailable = (ev) => {
      if (ev.data && ev.data.size > 0) chunks.push(ev.data);
    };
    recorder.onstop = async () => {
      cleanupListeners();
      ytRecording = null;
      syncYouTubeControls();
      if (wasPaused && !video.paused) {
        video.pause();
      }
      const blob = new Blob(chunks, { type: recorder.mimeType || 'audio/webm' });
      const wavBase64 = await blobToWavBase64(blob);
      await sendCard(wavBase64);
    };

    const beginCapture = () => {
      if (started || !ytRecording) return;
      started = true;
      recordStartedAt = Date.now();
      if (seekFallbackTimer) clearTimeout(seekFallbackTimer);
      if (autoEnd === null) {
        hudInterval = setInterval(() => {
          if (!ytRecording || stopping) return;
          const sec = Math.max(1, Math.round((Date.now() - recordStartedAt) / 1000));
          showYouTubeHud(`正在录制 ${sec}s（听完点「停止」或按 Q 保存）`);
        }, 1000);
      }
      safetyTimer = setTimeout(
        () => {
          if (ytRecording) ytRecording.stop(true);
        },
        autoEnd !== null ? Math.max(4000, Math.round((autoEnd - start) * 2000 + 2500)) : 25000,
      );
      recorder.start();
      warmupTimer = setTimeout(() => {
        if (!ytRecording || stopping) return;
        if (video.paused) video.play().catch(() => {});
        if (autoEnd !== null) rafId = requestAnimationFrame(watchEnd);
      }, 100);
    };

    const onSeeked = () => {
      video.removeEventListener('seeked', onSeeked);
      beginCapture();
    };
    video.addEventListener('seeked', onSeeked);
    seekFallbackTimer = setTimeout(() => {
      video.removeEventListener('seeked', onSeeked);
      beginCapture();
    }, 600);

    if (!video.paused) video.pause();
    seekYouTubeTo(video, start);
  }

  function syncYouTubeControls() {
    const controls = document.querySelector('.html5-video-player .ytp-right-controls');
    if (!controls) return;
    const existing = controls.querySelector('.lx-yt-bar');
    if (!settings.ytCaptions || !isYouTube()) {
      if (existing) existing.remove();
      return;
    }
    ensureYouTubeStyles();
    let bar = existing;
    if (!bar) {
      bar = document.createElement('div');
      bar.className = 'lx-yt-bar';
      const specs = [
        { label: '上一句', title: '上一句 / 重听 (A)', onClick: () => ytPrevCue(getYouTubeVideo()) },
        { label: '循环', title: '单句 A-B 循环 (S)', action: 'loop', onClick: () => ytToggleLoop(getYouTubeVideo()) },
        { label: '盲听', title: '盲听模式：隐藏/显示字幕 (B)', action: 'blind', onClick: () => ytToggleBlind() },
        { label: '双语', title: '双语字幕开关 (R)', action: 'bilingual', onClick: () => ytToggleBilingual() },
        { label: '收句', title: '收藏当前整句到 LingoX (E)', onClick: () => ytCaptureSentence(getYouTubeVideo()) },
        { label: '录听力', title: '录制当前句原声加入听力练习 (Q)', action: 'record', onClick: () => ytRecordListening(getYouTubeVideo()) },
      ];
      for (const spec of specs) {
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'lx-yt-btn';
        btn.textContent = spec.label;
        btn.title = spec.title;
        if (spec.action) btn.dataset.lxAction = spec.action;
        btn.addEventListener('click', (e) => {
          e.preventDefault();
          e.stopPropagation();
          spec.onClick();
        });
        bar.appendChild(btn);
      }
      controls.insertBefore(bar, controls.firstChild);
    }
    const loopBtn = bar.querySelector('[data-lx-action="loop"]');
    const blindBtn = bar.querySelector('[data-lx-action="blind"]');
    const bilingualBtn = bar.querySelector('[data-lx-action="bilingual"]');
    const recBtn = bar.querySelector('[data-lx-action="record"]');
    if (loopBtn) loopBtn.classList.toggle('is-active', Boolean(ytLoop));
    if (blindBtn) blindBtn.classList.toggle('is-active', ytBlindMode);
    if (bilingualBtn) bilingualBtn.classList.toggle('is-active', ytBilingual);
    if (recBtn) {
      recBtn.classList.toggle('is-recording', Boolean(ytRecording));
      const nextLabel = ytRecording ? '停止' : '录听力';
      if (recBtn.textContent !== nextLabel) recBtn.textContent = nextLabel;
    }
  }

  function handleYouTubeShortcut(e) {
    if (!isYouTube() || !settings.ytCaptions) return false;
    if (e.ctrlKey || e.metaKey || e.altKey || e.shiftKey || e.repeat) return false;
    if (isEditableTarget(e.target)) return false;
    const video = getYouTubeVideo();
    if (!video) return false;

    const key = e.key.toLowerCase();
    if (key === 'a') {
      ytPrevCue(video);
      return true;
    }
    if (key === 's') {
      ytToggleLoop(video);
      return true;
    }
    if (key === 'd') {
      ytNextCue(video);
      return true;
    }
    if (key === 'b') {
      ytToggleBlind();
      return true;
    }
    if (key === 'r') {
      ytToggleBilingual();
      return true;
    }
    if (key === 'e') {
      ytCaptureSentence(video);
      return true;
    }
    if (key === 'q') {
      ytRecordListening(video);
      return true;
    }

    return false;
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

      const video = getYouTubeVideo();
      if (video && !video.paused) {
        video.pause();
        ytPausedByLingoX = true;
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

  function captureWordAtPoint(x, y) {
    const hit = wordAtPoint(x, y);
    if (!hit) return false;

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
    return true;
  }

  let suppressNextAltKeyup = false;

  document.addEventListener(
    'click',
    (e) => {
      if (e.button !== 0 || e.shiftKey || e.metaKey) return;
      if (e.target && e.target.closest && e.target.closest('[data-lx-word]')) return;

      const isCtrlClick = settings.wordTrigger === 'ctrl_click' && e.ctrlKey && !e.altKey;
      const isAltClick = settings.wordTrigger === 'alt_click' && e.altKey && !e.ctrlKey;
      if (!isCtrlClick && !isAltClick) return;

      if (!captureWordAtPoint(e.clientX, e.clientY)) return;

      if (isAltClick) {
        suppressNextAltKeyup = true;
      }
      e.preventDefault();
      e.stopPropagation();
    },
    true,
  );

  // --- Single Shift tap: bilingual paragraph translation & single Ctrl tap: word capture ---
  let lastMouse = null;
  let shiftTapPending = false;
  let ctrlTapPending = false;
  const translatorCache = new Map();
  const TRANSLATION_STYLE_ID = 'lingox-translation-style';

  function ensureTranslationStyles() {
    if (document.getElementById(TRANSLATION_STYLE_ID)) return;
    const style = document.createElement('style');
    style.id = TRANSLATION_STYLE_ID;
    style.textContent = `
      button.lx-split-card-btn {
        display: inline-flex !important;
        align-items: center !important;
        gap: 4px !important;
        margin: 0 !important;
        padding: 2px 10px 2px 8px !important;
        border: 1px solid currentColor !important;
        border-color: color-mix(in srgb, currentColor 24%, transparent) !important;
        border-radius: 999px !important;
        background: transparent !important;
        background: color-mix(in srgb, currentColor 8%, transparent) !important;
        color: inherit !important;
        font: inherit !important;
        font-size: 0.78em !important;
        font-weight: 500 !important;
        line-height: 1.6 !important;
        letter-spacing: 0.01em !important;
        white-space: nowrap !important;
        cursor: pointer !important;
        opacity: 0.9;
        transition: background-color 0.15s ease, border-color 0.15s ease, opacity 0.15s ease, transform 0.1s ease;
        -webkit-appearance: none !important;
        appearance: none !important;
        box-shadow: none !important;
      }
      button.lx-split-card-btn:hover {
        background: color-mix(in srgb, currentColor 16%, transparent) !important;
        border-color: color-mix(in srgb, currentColor 40%, transparent) !important;
        opacity: 1;
      }
      button.lx-split-card-btn:active {
        transform: scale(0.97);
      }
      button.lx-split-card-btn:focus-visible {
        outline: 2px solid color-mix(in srgb, currentColor 45%, transparent);
        outline-offset: 2px;
      }
      .lx-split-card-btn svg {
        width: 12px;
        height: 12px;
        flex: none;
        display: block;
      }
    `;
    (document.head || document.documentElement).appendChild(style);
  }

  function createSplitCardButton(onClick) {
    const splitBtn = document.createElement('button');
    splitBtn.type = 'button';
    splitBtn.className = 'lx-split-card-btn';
    splitBtn.title = '提炼生词、短语和句型，生成复习卡片';

    const iconNs = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(iconNs, 'svg');
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('fill', 'none');
    svg.setAttribute('stroke', 'currentColor');
    svg.setAttribute('stroke-width', '2');
    svg.setAttribute('stroke-linecap', 'round');
    svg.setAttribute('stroke-linejoin', 'round');
    svg.setAttribute('aria-hidden', 'true');
    svg.style.cssText = 'width:12px;height:12px;flex:none;display:block;';
    const starPath = document.createElementNS(iconNs, 'path');
    starPath.setAttribute('d', 'M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9L12 3z');
    const sparkPath = document.createElementNS(iconNs, 'path');
    sparkPath.setAttribute('d', 'M19 15l.8 2.2L22 18l-2.2.8L19 21l-.8-2.2L16 18l2.2-.8L19 15z');
    svg.append(starPath, sparkPath);

    const label = document.createElement('span');
    label.textContent = 'AI 拆卡';
    label.style.cssText = 'display:inline-block;line-height:1;';

    splitBtn.append(svg, label);
    splitBtn.addEventListener('click', onClick);
    ensureTranslationStyles();
    return splitBtn;
  }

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
      ctrlTapPending = false;
    },
    true,
  );

  document.addEventListener(
    'wheel',
    () => {
      ctrlTapPending = false;
    },
    { passive: true, capture: true },
  );

  window.addEventListener('blur', () => {
    shiftTapPending = false;
    ctrlTapPending = false;
    suppressNextAltKeyup = false;
  });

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
      'padding: 2px 0 2px 10px',
      'border-left: 2px solid rgba(59, 130, 246, 0.55)',
      'font-size: 0.94em',
      'line-height: 1.55',
      'color: inherit',
    ].join(';');
    const textEl = document.createElement('div');
    textEl.style.cssText = 'white-space: pre-wrap; opacity: 0.86;';
    textEl.textContent = '翻译中…';
    box.appendChild(textEl);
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
      textEl.textContent = translated;
      const meta = document.createElement('div');
      meta.style.cssText = [
        'display: flex',
        'align-items: center',
        'gap: 8px',
        'margin-top: 5px',
        'white-space: normal',
      ].join(';');
      if (engineLabel) {
        const badge = document.createElement('span');
        badge.textContent = engineLabel;
        badge.style.cssText = [
          'font-size: 0.72em',
          'line-height: 1.5',
          'opacity: 0.55',
          'padding: 1px 6px',
          'border-radius: 999px',
          'background: rgba(127, 127, 127, 0.16)',
          'background: color-mix(in srgb, currentColor 8%, transparent)',
        ].join(';');
        meta.appendChild(badge);
      }
      const splitBtn = createSplitCardButton((ev) => {
        ev.preventDefault();
        ev.stopPropagation();
        chrome.runtime.sendMessage(
          {
            type: 'openQuery',
            payload: {
              text:
                '请从下面这段英文中提取 2-4 个最值得识记的独立知识点（核心生词、地道短语/固定搭配或实用句型结构）生成复习卡片。\n' +
                '要求：不要出填空题/挖空题（不要出现下划线），也不要整句或整段翻译题；每张卡片的 question 直接写英文知识点本身（如单词、短语或简短句型框架），answer 写中文释义、简明用法要点及一句来自原文的例句，typingAnswer 填该英文知识点。\n\n' +
                '原文：\n' +
                paragraph,
            },
          },
          () => {
            void chrome.runtime.lastError;
          },
        );
      });
      meta.appendChild(splitBtn);
      box.appendChild(meta);
    } else {
      box.style.opacity = '0.65';
      textEl.textContent = '翻译失败：当前浏览器未开启内置翻译且 LingoX AI 未配置';
    }
  }

  function isShiftEvent(e) {
    return e.key === 'Shift' || e.code === 'ShiftLeft' || e.code === 'ShiftRight';
  }

  function isCtrlEvent(e) {
    return e.key === 'Control' || e.code === 'ControlLeft' || e.code === 'ControlRight';
  }

  function isAltEvent(e) {
    return e.key === 'Alt' || e.code === 'AltLeft' || e.code === 'AltRight';
  }

  document.addEventListener(
    'keydown',
    (e) => {
      if (handleYouTubeShortcut(e)) {
        e.preventDefault();
        e.stopPropagation();
        return;
      }
      if (isShiftEvent(e) && !e.repeat && !e.ctrlKey && !e.altKey && !e.metaKey) {
        shiftTapPending = true;
      } else {
        shiftTapPending = false;
      }
      if (isCtrlEvent(e) && !e.repeat && !e.shiftKey && !e.altKey && !e.metaKey) {
        ctrlTapPending = true;
      } else {
        ctrlTapPending = false;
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
      if (isAltEvent(e) && suppressNextAltKeyup) {
        suppressNextAltKeyup = false;
        e.preventDefault();
        e.stopPropagation();
        return;
      }

      if (isCtrlEvent(e) && ctrlTapPending) {
        ctrlTapPending = false;
        if (settings.wordTrigger !== 'ctrl_hover') return;
        if (isEditableTarget(document.activeElement)) return;
        if (lastMouse) {
          captureWordAtPoint(lastMouse.x, lastMouse.y);
        }
        return;
      }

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
