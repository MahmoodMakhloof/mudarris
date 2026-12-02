// Mudarris key screens: theme + state from the query string, so the gallery can frame
// each screen in light and dark (?theme=light|dark&frame=1&state=empty|confirm).
// Loaded synchronously in <head> so the theme is set before first paint.
(function () {
  var root = document.documentElement;
  var q = new URLSearchParams(location.search);
  var theme = q.get('theme');
  if (theme === 'light' || theme === 'dark') root.setAttribute('data-theme', theme);
  if (q.has('frame')) root.setAttribute('data-frame', '');
  var state = q.get('state');
  if (state) root.setAttribute('data-state', state);

  function isDark() {
    var t = root.getAttribute('data-theme');
    return t ? t === 'dark' : matchMedia('(prefers-color-scheme: dark)').matches;
  }

  // Deterministic QR-like placeholder: 25x25 modules, three finder squares, seeded fill.
  function qr(el) {
    var n = 25, seed = 0, txt = el.getAttribute('data-qr') || 'mudarris';
    for (var i = 0; i < txt.length; i++) seed = (seed * 31 + txt.charCodeAt(i)) >>> 0;
    function rnd() { seed = (seed * 1664525 + 1013904223) >>> 0; return seed / 4294967296; }
    function finder(x, y) { return (x >= 0 && x < 7 && y >= 0 && y < 7); }
    var out = '';
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        var fx = [0, n - 7, 0], fy = [0, 0, n - 7], on = false, inF = false;
        for (var k = 0; k < 3; k++) {
          var lx = x - fx[k], ly = y - fy[k];
          if (finder(lx, ly)) { inF = true; on = lx === 0 || ly === 0 || lx === 6 || ly === 6 || (lx >= 2 && lx <= 4 && ly >= 2 && ly <= 4); }
          else if (lx >= -1 && lx <= 7 && ly >= -1 && ly <= 7) inF = true;
        }
        if (!inF) on = rnd() < 0.48;
        if (on) out += '<rect x="' + x + '" y="' + y + '" width="1" height="1"/>';
      }
    }
    el.innerHTML = '<svg viewBox="0 0 ' + n + ' ' + n + '" shape-rendering="crispEdges" role="img" aria-label="رمز QR">' + out + '</svg>';
  }

  document.addEventListener('DOMContentLoaded', function () {
    document.querySelectorAll('[data-qr]').forEach(qr);
    var btn = document.querySelector('[data-theme-toggle]');
    if (!btn) return;
    function label() {
      var dark = isDark();
      btn.setAttribute('aria-pressed', String(dark));
      btn.textContent = dark ? 'الوضع الفاتح' : 'الوضع الداكن';
    }
    label();
    btn.addEventListener('click', function () {
      root.setAttribute('data-theme', isDark() ? 'light' : 'dark');
      label();
    });
  });
})();
