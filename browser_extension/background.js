const BRIDGE_BASE = 'http://127.0.0.1:47831';
const ALARM_NAME = 'lingox-hot-reload';
const DEFAULT_SETTINGS = {
  ytCaptions: true,
  altClick: true,
  autoSelect: false,
  autoReload: true,
};

let lastVersion = null;
let autoReloadEnabled = true;

async function getSettings() {
  const stored = await chrome.storage.local.get(DEFAULT_SETTINGS);
  return { ...DEFAULT_SETTINGS, ...stored };
}

async function fetchHealth() {
  const res = await fetch(`${BRIDGE_BASE}/health`, { cache: 'no-store' });
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return await res.json();
}

async function checkHotReload() {
  if (!autoReloadEnabled) return;
  try {
    const data = await fetchHealth();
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

chrome.storage.onChanged.addListener((changes, area) => {
  if (area === 'local' && changes.autoReload) {
    autoReloadEnabled = Boolean(changes.autoReload.newValue);
    if (autoReloadEnabled) checkHotReload();
  }
});

chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === ALARM_NAME) {
    checkHotReload();
  }
});

// Fast poll while Service Worker is awake during active development.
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
