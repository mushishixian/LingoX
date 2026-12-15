const DEFAULT_SETTINGS = {
  ytCaptions: true,
  altClick: true,
  shiftTranslate: true,
  autoSelect: false,
  autoReload: true,
};

const LABELS = [
  ['ytCaptions', 'YouTube 字幕点词'],
  ['altClick', 'Alt + 点击取词'],
  ['shiftTranslate', '按 Shift 双语翻译段落'],
  ['autoSelect', '划词自动弹窗'],
  ['autoReload', '开发自动热重载'],
];

const statusEl = document.getElementById('status');
const summaryEl = document.getElementById('summary');
const reloadBtn = document.getElementById('reloadBtn');

function renderSummary(settings) {
  const s = { ...DEFAULT_SETTINGS, ...(settings || {}) };
  summaryEl.textContent = '';
  for (const [key, label] of LABELS) {
    const li = document.createElement('li');
    const nameSpan = document.createElement('span');
    nameSpan.textContent = label;
    const valSpan = document.createElement('span');
    const on = Boolean(s[key]);
    valSpan.textContent = on ? '已开启' : '已关闭';
    valSpan.className = on ? 'badge-on' : 'badge-off';
    li.appendChild(nameSpan);
    li.appendChild(valSpan);
    summaryEl.appendChild(li);
  }
}

chrome.storage.local.get(DEFAULT_SETTINGS, (stored) => {
  renderSummary(stored);
});

chrome.runtime.sendMessage({ type: 'checkHealth' }, (res) => {
  if (chrome.runtime.lastError || !res || !res.ok) {
    statusEl.textContent = '未连接 LingoX';
    statusEl.className = 'status err';
    return;
  }
  statusEl.textContent = '已连接';
  statusEl.className = 'status ok';
  if (res.data && res.data.settings) {
    renderSummary(res.data.settings);
  }
});

reloadBtn.addEventListener('click', () => {
  chrome.runtime.sendMessage({ type: 'reloadNow' });
});
