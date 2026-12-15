const BRIDGE_BASE = 'http://127.0.0.1:38471';
const ALARM_NAME = 'lingox-hot-reload';
const DEFAULT_SETTINGS = {
  ytCaptions: true,
  altClick: true,
  shiftTranslate: true,
  autoSelect: false,
  autoReload: true,
};

let lastVersion = null;
let autoReloadEnabled = true;
let syncedSettingsJson = '';

async function getSettings() {
  const stored = await chrome.storage.local.get(DEFAULT_SETTINGS);
  return { ...DEFAULT_SETTINGS, ...stored };
}

async function syncSettingsFromHealth(remote) {
  if (!remote || typeof remote !== 'object') return;
  const next = {
    ytCaptions: remote.ytCaptions !== undefined ? Boolean(remote.ytCaptions) : DEFAULT_SETTINGS.ytCaptions,
    altClick: remote.altClick !== undefined ? Boolean(remote.altClick) : DEFAULT_SETTINGS.altClick,
    shiftTranslate: remote.shiftTranslate !== undefined ? Boolean(remote.shiftTranslate) : DEFAULT_SETTINGS.shiftTranslate,
    autoSelect: remote.autoSelect !== undefined ? Boolean(remote.autoSelect) : DEFAULT_SETTINGS.autoSelect,
    autoReload: remote.autoReload !== undefined ? Boolean(remote.autoReload) : DEFAULT_SETTINGS.autoReload,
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

chrome.runtime.onInstalled.addListener(() => {
  initHotReload();
});

chrome.runtime.onStartup.addListener(() => {
  initHotReload();
});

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
      .then((res) => res.json().then((data) => ({ ok: res.ok, data })))
      .then((result) => sendResponse(result))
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
