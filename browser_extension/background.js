const BRIDGE_BASE = 'http://127.0.0.1:38471';
const ALARM_NAME = 'lingox-hot-reload';
const VALID_WORD_TRIGGERS = new Set(['ctrl_hover', 'ctrl_click', 'alt_click', 'off']);
const DEFAULT_SETTINGS = {
  ytCaptions: true,
  wordTrigger: 'ctrl_hover',
  shiftTranslate: true,
  autoSelect: false,
  autoReload: true,
  listeningAlignerReady: false,
};

let lastVersion = null;
let autoReloadEnabled = true;
let syncedSettingsJson = '';
let cachedCardWords = [];
let cachedCardWordsAt = 0;

async function fetchCardWords(force = false) {
  const now = Date.now();
  if (!force && cachedCardWordsAt > 0 && now - cachedCardWordsAt < 60000) {
    return { ok: true, words: cachedCardWords };
  }
  const res = await fetch(`${BRIDGE_BASE}/cards/words`, { cache: 'no-store' });
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  const data = await res.json();
  cachedCardWords = Array.isArray(data.words) ? data.words : [];
  cachedCardWordsAt = now;
  return { ok: true, words: cachedCardWords };
}

async function getSettings() {
  const stored = await chrome.storage.local.get(DEFAULT_SETTINGS);
  return { ...DEFAULT_SETTINGS, ...stored };
}

async function syncSettingsFromHealth(remote) {
  if (!remote || typeof remote !== 'object') return;
  const next = {
    ytCaptions: remote.ytCaptions !== undefined ? Boolean(remote.ytCaptions) : DEFAULT_SETTINGS.ytCaptions,
    wordTrigger: VALID_WORD_TRIGGERS.has(remote.wordTrigger)
      ? remote.wordTrigger
      : DEFAULT_SETTINGS.wordTrigger,
    shiftTranslate: remote.shiftTranslate !== undefined ? Boolean(remote.shiftTranslate) : DEFAULT_SETTINGS.shiftTranslate,
    autoSelect: remote.autoSelect !== undefined ? Boolean(remote.autoSelect) : DEFAULT_SETTINGS.autoSelect,
    autoReload: remote.autoReload !== undefined ? Boolean(remote.autoReload) : DEFAULT_SETTINGS.autoReload,
    listeningAlignerReady: remote.listeningAlignerReady !== undefined ? Boolean(remote.listeningAlignerReady) : DEFAULT_SETTINGS.listeningAlignerReady,
  };
  autoReloadEnabled = next.autoReload;
  const json = JSON.stringify(next);
  if (json !== syncedSettingsJson) {
    syncedSettingsJson = json;
    await chrome.storage.local.set(next);
  }
}

async function fetchHealth() {
  const res = await fetch(`${BRIDGE_BASE}/health`, { cache: 'no-store' });
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  const data = await res.json();
  if (data && data.settings) {
    await syncSettingsFromHealth(data.settings);
  }
  return data;
}

async function checkHotReload() {
  try {
    const data = await fetchHealth();
    if (!autoReloadEnabled) return;
    const version = data && typeof data.version === 'string' ? data.version : null;
    if (!version || version === 'none' || version === 'err') return;
    if (lastVersion === null) {
      lastVersion = version;
      return;
    }
    if (version !== lastVersion) {
      lastVersion = version;
      chrome.runtime.reload();
    }
  } catch (_) {
    // LingoX desktop app may not be running yet; ignore quietly.
  }
}

async function initHotReload() {
  const settings = await getSettings();
  autoReloadEnabled = Boolean(settings.autoReload);
  await chrome.alarms.create(ALARM_NAME, { periodInMinutes: 1 });
  await checkHotReload();
}

function registerContextMenus() {
  if (!chrome.contextMenus) return;
  chrome.contextMenus.removeAll(() => {
    void chrome.runtime.lastError;
    chrome.contextMenus.create(
      {
        id: 'lingox-translate',
        title: '用 LingoX 翻译',
        contexts: ['selection'],
      },
      () => {
        void chrome.runtime.lastError;
      },
    );
  });
}

chrome.runtime.onInstalled.addListener(() => {
  initHotReload();
  registerContextMenus();
});

chrome.runtime.onStartup.addListener(() => {
  initHotReload();
  registerContextMenus();
});

if (chrome.contextMenus) {
  chrome.contextMenus.onClicked.addListener((info, tab) => {
    if (info.menuItemId !== 'lingox-translate') return;
    const fallbackText = (info.selectionText || '').trim();
    const sendFallback = () => {
      if (!fallbackText) return;
      fetch(`${BRIDGE_BASE}/popup`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          text: fallbackText,
          context: '',
          url: info.pageUrl || (tab && tab.url) || '',
          title: (tab && tab.title) || '',
          app: 'Browser',
        }),
      }).catch(() => {});
    };
    if (tab && typeof tab.id === 'number' && tab.id >= 0) {
      chrome.tabs.sendMessage(
        tab.id,
        { type: 'captureSelectionContext', fallbackText },
        (res) => {
          if (chrome.runtime.lastError || !res || !res.ok) {
            sendFallback();
          }
        },
      );
    } else {
      sendFallback();
    }
  });
}

registerContextMenus();

chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === ALARM_NAME) {
    checkHotReload();
  }
});

// Fast poll while Service Worker is awake: syncs LingoX settings & hot-reloads.
setInterval(() => {
  checkHotReload();
}, 3000);

initHotReload();

chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  if (!msg || typeof msg !== 'object') return false;

  if (msg.type === 'openPopup') {
    fetch(`${BRIDGE_BASE}/popup`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(msg.payload || {}),
    })
      .then((res) =>
        res.json().then((data) => {
          if (res.ok) cachedCardWordsAt = 0;
          return { ok: res.ok, data };
        }),
      )
      .then((result) => sendResponse(result))
      .catch((err) => sendResponse({ ok: false, error: String(err) }));
    return true;
  }

  if (msg.type === 'getCardWords') {
    fetchCardWords(Boolean(msg.force))
      .then((result) => sendResponse(result))
      .catch((err) => sendResponse({ ok: false, error: String(err) }));
    return true;
  }

  if (msg.type === 'translateText') {
    fetch(`${BRIDGE_BASE}/translate`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        text: msg.payload?.text || '',
        target: msg.payload?.target || 'auto',
      }),
    })
      .then((res) => res.json())
      .then((data) => sendResponse(data))
      .catch((err) => sendResponse({ ok: false, error: String(err) }));
    return true;
  }

  if (msg.type === 'openQuery') {
    fetch(`${BRIDGE_BASE}/query`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ text: msg.payload?.text || '' }),
    })
      .then((res) => res.json())
      .then((data) => sendResponse(data))
      .catch((err) => sendResponse({ ok: false, error: String(err) }));
    return true;
  }

  if (msg.type === 'saveListeningCard') {
    fetch(`${BRIDGE_BASE}/listening`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(msg.payload || {}),
    })
      .then((res) => res.json())
      .then((data) => sendResponse(data))
      .catch((err) => sendResponse({ ok: false, error: String(err) }));
    return true;
  }

  if (msg.type === 'checkHealth') {
    fetchHealth()
      .then((data) => sendResponse({ ok: true, data }))
      .catch((err) => sendResponse({ ok: false, error: String(err) }));
    return true;
  }

  if (msg.type === 'reloadNow') {
    chrome.runtime.reload();
    return false;
  }

  return false;
});
