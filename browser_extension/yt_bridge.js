(() => {
  if (window.__lxYtBridgeInstalled) return;
  window.__lxYtBridgeInstalled = true;

  function emitTimedtext(url, bodyText) {
    if (!url || !bodyText) return;
    const s = String(url);
    if (!s.includes('/api/timedtext')) return;
    window.postMessage(
      { source: 'lingox-yt', type: 'timedtext', url: s, body: bodyText },
      '*',
    );
  }

  const origFetch = window.fetch;
  if (typeof origFetch === 'function') {
    window.fetch = function (...args) {
      const req = args[0];
      const url = typeof req === 'string' ? req : req && req.url ? req.url : '';
      return origFetch.apply(this, args).then((res) => {
        if (url && String(url).includes('/api/timedtext') && res && typeof res.clone === 'function') {
          res.clone().text().then((text) => emitTimedtext(url, text)).catch(() => {});
        }
        return res;
      });
    };
  }

  const origOpen = XMLHttpRequest.prototype.open;
  const origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function (method, url, ...rest) {
    this._lxUrl = url ? String(url) : '';
    return origOpen.call(this, method, url, ...rest);
  };
  XMLHttpRequest.prototype.send = function (...args) {
    if (this._lxUrl && this._lxUrl.includes('/api/timedtext')) {
      this.addEventListener('load', function () {
        if (typeof this.responseText === 'string' && this.responseText) {
          emitTimedtext(this._lxUrl, this.responseText);
        }
      });
    }
    return origSend.apply(this, args);
  };
})();
