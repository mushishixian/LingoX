const DEFAULT_SETTINGS = {
  ytCaptions: true,
  altClick: true,
  autoSelect: false,
  autoReload: true,
};

const statusEl = document.getElementById('status');
const reloadBtn = document.getElementById('reloadBtn');
const keys = Object.keys(DEFAULT_SETTINGS);

chrome.storage.local.get(DEFAULT_SETTINGS, (stored) => {
  for (const k of keys) {
    const el = document.getElementById(k);
    if (!el) continue;
    el.checked = Boolean(stored[k]);
    el.addEventListener('change', () => {
      chrome.storage.local.set({ [k]: el.checked });
    });
  }
});

chrome.runtime.sendMessage({ type: 'checkHealth' }, (res) => {
  if (chrome.runtime.lastError || !res || !res.ok) {
    statusEl.textContent = '未连接 LingoX';
    statusEl.className = 'status err';
    return;
  }
  statusEl.textContent = '已连接';
  statusEl.className = 'status ok';
});

reloadBtn.addEventListener('click', () => {
  chrome.runtime.sendMessage({ type: 'reloadNow' });
});
