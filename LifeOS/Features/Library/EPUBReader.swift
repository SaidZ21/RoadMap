import SwiftUI
import SwiftData
import WebKit

/// Скрипт, внедряемый в каждую главу: оформление, отслеживание позиции и выделения,
/// наложение сохранённых подсветок по смещениям в тексте главы.
private let epubScript = #"""
(function () {
  if (window.lifeosReady) { return; }
  window.lifeosReady = true;
  var post = function (m) { try { window.webkit.messageHandlers.lifeos.postMessage(m); } catch (e) {} };
  var head = document.head || document.getElementsByTagName('head')[0] || document.documentElement;
  var meta = document.createElement('meta');
  meta.setAttribute('name', 'viewport');
  meta.setAttribute('content', 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no');
  head.appendChild(meta);
  var style = document.createElement('style');
  head.appendChild(style);

  window.lifeosSetTheme = function (bg, fg, link, force, scale) {
    var css = 'html{-webkit-text-size-adjust:' + scale + '% !important;background:' + bg + ' !important;}' +
      'body{background:' + bg + ' !important;color:' + fg + ' !important;margin:0 auto !important;' +
      'padding:16px 22px 220px 22px !important;line-height:1.65 !important;word-wrap:break-word;' +
      'overflow-wrap:break-word;max-width:44em !important;width:auto !important;height:auto !important;' +
      '-webkit-column-count:auto !important;-webkit-user-select:text;font-family:ui-serif,"New York",Georgia,serif;}' +
      'p{text-indent:1.6em !important;margin-top:0 !important;margin-bottom:0.35em !important;}' +
      'h1+p,h2+p,h3+p,h4+p,blockquote p,li p,td p{text-indent:0 !important;}' +
      'img,svg,video{max-width:100% !important;height:auto !important;}' +
      'pre{white-space:pre-wrap;}table{max-width:100%;}' +
      'a{color:' + link + ' !important;}' +
      '::selection{background:rgba(181,89,60,0.28);}' +
      '.lifeos-hl{border-radius:3px;cursor:pointer;}';
    if (force) {
      css += 'body *:not(.lifeos-hl):not(a){color:' + fg + ' !important;background-color:transparent !important;}';
    }
    style.textContent = css;
  };

  // Только для автоматических скриншотов: выделяет начало первого длинного абзаца.
  window.lifeosDemoSelect = function () {
    var ps = document.getElementsByTagName('p');
    for (var i = 0; i < ps.length; i++) {
      var node = ps[i].firstChild;
      if (node && node.nodeType === 3 && node.data.length > 70) {
        var r = document.createRange();
        r.setStart(node, 0);
        r.setEnd(node, Math.min(node.data.length, 96));
        var sel = window.getSelection();
        sel.removeAllRanges();
        sel.addRange(r);
        post({ type: 'selection', info: selectionInfo() });
        return;
      }
    }
  };

  function maxScroll() { return document.documentElement.scrollHeight - window.innerHeight; }
  function fraction() {
    var max = maxScroll();
    return max <= 4 ? 1 : Math.min(1, Math.max(0, window.scrollY / max));
  }
  window.lifeosReport = function () { post({ type: 'scroll', fraction: fraction() }); };
  window.lifeosScrollTo = function (f) { lastFraction = f; window.scrollTo(0, Math.max(0, maxScroll()) * f); };
  window.lifeosScrollToHighlight = function (id) {
    var el = document.querySelector('[data-hid="' + id + '"]');
    if (el) { el.scrollIntoView({ block: 'center' }); }
  };
  window.lifeosScrollToAnchor = function (id) {
    var el = document.getElementById(id) || document.getElementsByName(id)[0];
    if (el) { el.scrollIntoView(); }
  };

  // При повороте экрана высота страницы меняется: место чтения восстанавливается по доле прокрутки.
  var lastFraction = 0, resizing = false, resizeTimer = null;
  window.addEventListener('resize', function () {
    resizing = true;
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(function () { window.lifeosScrollTo(lastFraction); resizing = false; window.lifeosReport(); }, 200);
  });

  var scrollTimer = null;
  window.addEventListener('scroll', function () {
    if (!resizing) { lastFraction = fraction(); }
    if (scrollTimer) { return; }
    scrollTimer = setTimeout(function () { scrollTimer = null; window.lifeosReport(); }, 250);
  }, { passive: true });

  function selectionInfo() {
    var s = window.getSelection();
    if (!s || s.isCollapsed || s.rangeCount === 0) { return null; }
    var r = s.getRangeAt(0);
    var text = r.toString();
    if (!text || !text.trim()) { return null; }
    var pre = document.createRange();
    pre.selectNodeContents(document.body);
    pre.setEnd(r.startContainer, r.startOffset);
    var start = pre.toString().length;
    return { start: start, end: start + text.length, text: text };
  }
  var selectionTimer = null;
  document.addEventListener('selectionchange', function () {
    clearTimeout(selectionTimer);
    selectionTimer = setTimeout(function () { post({ type: 'selection', info: selectionInfo() }); }, 200);
  });
  window.lifeosClearSelection = function () { var s = window.getSelection(); if (s) { s.removeAllRanges(); } };

  window.lifeosApply = function (h) {
    PACE.dirty = true;
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null);
    var pos = 0, node, targets = [];
    while ((node = walker.nextNode())) {
      var len = node.data.length, ns = pos, ne = pos + len;
      if (ne > h.start && ns < h.end) {
        targets.push({ node: node, from: Math.max(0, h.start - ns), to: Math.min(len, h.end - ns) });
      }
      pos = ne;
      if (pos >= h.end) { break; }
    }
    targets.forEach(function (t) {
      var n = t.node;
      if (t.to < n.data.length) { n.splitText(t.to); }
      if (t.from > 0) { n = n.splitText(t.from); }
      var span = document.createElement('span');
      span.className = 'lifeos-hl';
      span.setAttribute('data-hid', h.id);
      span.style.setProperty('background-color', h.color, 'important');
      n.parentNode.insertBefore(span, n);
      span.appendChild(n);
    });
  };
  window.lifeosApplyAll = function (list) { list.forEach(window.lifeosApply); };
  window.lifeosRemove = function (id) {
    PACE.dirty = true;
    var spans = document.querySelectorAll('[data-hid="' + id + '"]');
    for (var i = 0; i < spans.length; i++) {
      var span = spans[i], parent = span.parentNode;
      while (span.firstChild) { parent.insertBefore(span.firstChild, span); }
      parent.removeChild(span);
      parent.normalize();
    }
  };
  // ----- Честное чтение: абзац засчитывается, только если пробыл на экране столько, сколько нужно на его чтение.
  var blocks = [], blockWords = [], visibleBlocks = {}, readSet = {}, totalWords = 0;
  var credit = 0, activeSeconds = 0, lastActive = Date.now(), tick = 0, observer = null;
  function collectBlocks() {
    var list = document.body.querySelectorAll('p,li,blockquote,h1,h2,h3,h4,h5,h6,pre,dd,dt');
    blocks = []; blockWords = []; totalWords = 0; visibleBlocks = {};
    if (observer) { observer.disconnect(); }
    observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        var i = entry.target.lifeosIndex;
        var enough = entry.intersectionRatio >= 0.6 || entry.intersectionRect.height >= window.innerHeight * 0.6;
        if (entry.isIntersecting && enough) { visibleBlocks[i] = true; } else { delete visibleBlocks[i]; }
      });
    }, { threshold: [0, 0.3, 0.6, 1] });
    for (var i = 0; i < list.length; i++) {
      var el = list[i];
      if (el.querySelector('p,li,blockquote')) { continue; }
      var text = (el.textContent || '').trim();
      if (!text) { continue; }
      var w = text.split(/\s+/).length;
      var cjk = (text.match(/[\u3400-\u9fff]/g) || []).length;
      if (cjk > w) { w = Math.ceil(cjk / 1.5); }
      el.lifeosIndex = blocks.length;
      blocks.push(el); blockWords.push(Math.max(1, w)); totalWords += Math.max(1, w);
      observer.observe(el);
    }
  }
  function reportRead() {
    var read = 0, indexes = [];
    for (var k in readSet) { indexes.push(Number(k)); read += blockWords[k] || 0; }
    post({ type: 'read', indexes: indexes, readWords: read, totalWords: totalWords, seconds: activeSeconds });
    activeSeconds = 0;
  }
  window.lifeosSetRead = function (indexes) {
    collectBlocks();
    readSet = {};
    indexes.forEach(function (i) { if (i < blocks.length) { readSet[i] = true; } });
    reportRead();
  };
  ['scroll', 'touchstart', 'touchmove'].forEach(function (name) {
    window.addEventListener(name, function () { lastActive = Date.now(); }, { passive: true });
  });
  setInterval(function () {
    if (document.hidden || !blocks.length || Date.now() - lastActive > 120000) { return; }
    activeSeconds += 1;
    credit += 8; // не быстрее 480 слов в минуту
    var pending = Object.keys(visibleBlocks).map(Number).filter(function (i) { return !readSet[i]; }).sort(function (a, b) { return a - b; });
    var changed = false;
    for (var n = 0; n < pending.length; n++) {
      var i = pending[n];
      if (credit < blockWords[i]) { break; }
      credit -= blockWords[i];
      readSet[i] = true;
      changed = true;
    }
    if (!pending.length) { credit = 0; }
    tick += 1;
    if (changed || tick % 10 === 0) { reportRead(); }
  }, 1000);

  // Ведущая подсветка как телесуфлёр: текущая строка держится на одном уровне экрана и мягко подсвечена,
  // по ней непрерывно скользит заливка до конца текущего слова; при переходе на новую строку
  // текст плавно уезжает вверх на одну строку. DOM книги не меняется (CSS Custom Highlight API
  // и отдельный слой поверх текста), поэтому смещения сохранённых выделений остаются верными.
  var paceStyle = document.createElement('style');
  head.appendChild(paceStyle);
  var paceMarkStyle = document.createElement('style');
  head.appendChild(paceMarkStyle);
  var CJK = '㐀-鿿豈-﫿぀-ヿ';
  var WORD_RE = new RegExp('[' + CJK + ']|[^\\s' + CJK + ']+', 'g');
  var CJK_RE = new RegExp('[' + CJK + ']');
  var PACE_ANCHOR = 0.33;
  var PACE = { words: null, idx: -1, timer: null, running: false, wpm: 200, dirty: true,
               line: null, fill: null, scrollAnim: 0, mark: -1, markOn: false, flag: null };

  function paceSupported() { return !!(window.CSS && CSS.highlights && window.Highlight); }

  function paceBuild() {
    var words = [], offset = 0, node;
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
      acceptNode: function (n) {
        var p = n.parentNode ? n.parentNode.nodeName : '';
        return (p === 'SCRIPT' || p === 'STYLE' || p === 'NOSCRIPT' || p === 'TITLE') ? 2 : 1;
      }
    });
    while ((node = walker.nextNode())) {
      var text = node.data, m;
      WORD_RE.lastIndex = 0;
      while ((m = WORD_RE.exec(text))) {
        words.push({ node: node, start: m.index, end: m.index + m[0].length, text: m[0], offset: offset + m.index });
      }
      offset += text.length;
    }
    // После перестройки (DOM менялся из-за выделений) позиция восстанавливается по смещению в тексте.
    if (PACE.words && PACE.idx >= 0 && PACE.idx < PACE.words.length) {
      var target = PACE.words[PACE.idx].offset, found = 0;
      for (var i = 0; i < words.length; i++) { if (words[i].offset <= target) { found = i; } else { break; } }
      PACE.idx = found;
    }
    PACE.words = words;
    PACE.dirty = false;
    PACE.line = null;
  }

  function paceRange(w) {
    var r = document.createRange();
    r.setStart(w.node, w.start);
    r.setEnd(w.node, w.end);
    return r;
  }
  function paceRect(i) {
    var rect = paceRange(PACE.words[i]).getBoundingClientRect();
    return (rect.width > 0 && rect.height > 0) ? rect : null;
  }
  function sameLine(a, b) {
    return a && b && Math.abs((a.top + a.bottom) / 2 - (b.top + b.bottom) / 2) < Math.min(a.height, b.height) * 0.6;
  }

  function paceDuration(w) {
    var base = 60000 / Math.max(PACE.wpm, 30);
    var len = w.text.length, f;
    f = CJK_RE.test(w.text) ? 0.55 : Math.min(1.8, Math.max(0.6, 0.55 + len * 0.075));
    var last = w.text.charAt(len - 1);
    if ('.!?…。！？'.indexOf(last) >= 0) { f += 0.9; } else if (',;:—–，；：、)'.indexOf(last) >= 0) { f += 0.35; }
    return base * f;
  }

  // Строка текущего слова: границы в координатах документа (не зависят от прокрутки).
  function paceLine(i, rect) {
    var words = PACE.words, first = i, last = i, k, top = rect.top, bottom = rect.bottom, left = rect.left, right = rect.right;
    for (k = i - 1; k >= 0 && k > i - 80; k--) {
      var rk = paceRect(k);
      if (!rk) { continue; }
      if (!sameLine(rk, rect)) { break; }
      first = k; left = Math.min(left, rk.left); top = Math.min(top, rk.top); bottom = Math.max(bottom, rk.bottom);
    }
    for (k = i + 1; k < words.length && k < i + 80; k++) {
      var rn = paceRect(k);
      if (!rn) { continue; }
      if (!sameLine(rn, rect)) { break; }
      last = k; right = Math.max(right, rn.right); top = Math.min(top, rn.top); bottom = Math.max(bottom, rn.bottom);
    }
    var sx = window.scrollX, sy = window.scrollY;
    return { first: first, last: last, left: left + sx, right: right + sx, top: top + sy, bottom: bottom + sy };
  }

  function paceFillEl() {
    if (!PACE.fill || !PACE.fill.parentNode) {
      var f = document.createElement('div');
      f.id = 'lifeos-pace-fill';
      f.setAttribute('aria-hidden', 'true');
      document.documentElement.appendChild(f);
      PACE.fill = f;
    }
    return PACE.fill;
  }

  // Плавная прокрутка своим циклом кадров: одинаково ведёт себя во всех версиях WebKit.
  function paceScrollTo(y, ms) {
    cancelAnimationFrame(PACE.scrollAnim);
    var max = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
    y = Math.max(0, Math.min(max, y));
    var from = window.scrollY, delta = y - from, t0 = null;
    if (Math.abs(delta) < 1) { return; }
    function frame(t) {
      if (t0 === null) { t0 = t; }
      var p = Math.min(1, (t - t0) / ms);
      var e = p < 0.5 ? 2 * p * p : 1 - Math.pow(-2 * p + 2, 2) / 2;
      window.scrollTo(0, from + delta * e);
      if (p < 1) { PACE.scrollAnim = requestAnimationFrame(frame); }
    }
    PACE.scrollAnim = requestAnimationFrame(frame);
  }

  function paceEnterLine(i, rect) {
    var line = paceLine(i, rect), words = PACE.words;
    PACE.line = line;
    paceReport();
    var band = document.createRange();
    band.setStart(words[line.first].node, words[line.first].start);
    band.setEnd(words[line.last].node, words[line.last].end);
    CSS.highlights.set('lifeos-pace-line', new Highlight(band));
    // Заливка начинается от начала строки (при продолжении с середины — от начала текущего слова).
    var f = paceFillEl(), pad = 2;
    f.style.transition = 'none';
    f.style.display = 'block';
    f.style.left = line.left + 'px';
    f.style.top = (line.top - pad) + 'px';
    f.style.height = (line.bottom - line.top + pad * 2) + 'px';
    f.style.width = Math.max(0, rect.left + window.scrollX - line.left) + 'px';
    void f.offsetWidth;
    // Строка встаёт на постоянный уровень экрана; сдвиг — обычно ровно на одну строку.
    paceScrollTo(line.top - window.innerHeight * PACE_ANCHOR, 380);
  }

  function paceClear() {
    cancelAnimationFrame(PACE.scrollAnim);
    if (paceSupported()) {
      CSS.highlights.delete('lifeos-pace-line');
      CSS.highlights.delete('lifeos-pace-word');
    }
    if (PACE.fill) { PACE.fill.style.transition = 'none'; PACE.fill.style.display = 'none'; PACE.fill.style.width = '0'; }
    PACE.line = null;
  }

  function paceFreeze() {
    cancelAnimationFrame(PACE.scrollAnim);
    var f = PACE.fill;
    if (!f) { return; }
    var w = getComputedStyle(f).width;
    f.style.transition = 'none';
    f.style.width = w;
  }

  function paceStep() {
    if (!PACE.running) { return; }
    if (PACE.dirty || !PACE.words) { paceBuild(); }
    var words = PACE.words, rect = null;
    while (PACE.idx < words.length && !(rect = paceRect(PACE.idx))) { PACE.idx++; }
    if (PACE.idx >= words.length) {
      PACE.running = false;
      paceClear();
      post({ type: 'pace', state: 'end' });
      return;
    }
    var line = PACE.line;
    if (!line || PACE.idx < line.first || PACE.idx > line.last) { paceEnterLine(PACE.idx, rect); line = PACE.line; }
    var d = paceDuration(words[PACE.idx]);
    // Край заливки за время слова доходит до его конца: движение непрерывное, со скоростью чтения.
    var f = PACE.fill;
    f.style.transition = 'width ' + Math.round(d) + 'ms linear';
    f.style.width = Math.max(0, rect.right + window.scrollX - line.left) + 'px';
    PACE.timer = setTimeout(function () { PACE.idx++; paceStep(); }, d);
  }

  // Первое слово, видимое сверху экрана (слова идут сверху вниз — бинарный поиск).
  function paceFirstVisible() {
    var words = PACE.words, lo = 0, hi = words.length - 1, ans = words.length;
    while (lo <= hi) {
      var mid = (lo + hi) >> 1, j = mid, rect = null;
      while (j <= hi && !(rect = paceRect(j))) { j++; }
      if (!rect) { hi = mid - 1; continue; }
      if (rect.bottom > 8) { ans = j; hi = mid - 1; } else { lo = j + 1; }
    }
    return ans;
  }

  // ----- Метка места остановки: где подсветка встала на паузу или была выключена.
  // Место — смещение слова в тексте главы (по тем же словам, что и подсветка), поэтому переживает
  // смену шрифта и темы. Отображается подчёркнутой строкой и полосой на поле слева.
  function paceReport() {
    var w = (PACE.words && PACE.idx >= 0 && PACE.idx < PACE.words.length) ? PACE.words[PACE.idx] : null;
    if (w) { post({ type: 'paceMark', offset: w.offset, word: w.text }); }
  }
  function paceIndexAt(offset) {
    if (PACE.dirty || !PACE.words) { paceBuild(); }
    var words = PACE.words, lo = 0, hi = words.length - 1, ans = Math.max(0, words.length - 1);
    while (lo <= hi) {
      var mid = (lo + hi) >> 1;
      if (words[mid].offset >= offset) { ans = mid; hi = mid - 1; } else { lo = mid + 1; }
    }
    return ans;
  }
  function paceFlagEl() {
    if (!PACE.flag || !PACE.flag.parentNode) {
      var f = document.createElement('div');
      f.id = 'lifeos-pace-flag';
      f.setAttribute('aria-hidden', 'true');
      document.documentElement.appendChild(f);
      PACE.flag = f;
    }
    return PACE.flag;
  }
  function paceHideMark() {
    if (paceSupported()) { CSS.highlights.delete('lifeos-pace-mark'); }
    if (PACE.flag) { PACE.flag.style.display = 'none'; }
  }
  function paceShowMark() {
    if (!PACE.markOn || PACE.mark < 0 || PACE.running || !paceSupported()) { paceHideMark(); return null; }
    var i = paceIndexAt(PACE.mark), words = PACE.words, rect = null;
    while (i < words.length && !(rect = paceRect(i))) { i++; }
    if (!rect) { paceHideMark(); return null; }
    var line = paceLine(i, rect);
    var band = document.createRange();
    band.setStart(words[line.first].node, words[line.first].start);
    band.setEnd(words[line.last].node, words[line.last].end);
    CSS.highlights.set('lifeos-pace-mark', new Highlight(band));
    var f = paceFlagEl();
    f.style.display = 'block';
    f.style.left = Math.max(2, line.left - 12) + 'px';
    f.style.top = (line.top - 2) + 'px';
    f.style.height = (line.bottom - line.top + 4) + 'px';
    return line;
  }
  window.lifeosPaceMarkStyle = function (band, accent) {
    paceMarkStyle.textContent = '::highlight(lifeos-pace-mark){background-color:' + band + ';' +
      'text-decoration:underline;text-decoration-color:' + accent + ';text-decoration-thickness:2px;}' +
      '#lifeos-pace-flag{position:absolute;display:none;width:4px;border-radius:2px;pointer-events:none;' +
      'z-index:2147483000;background:' + accent + ';}';
    if (PACE.markOn) { paceShowMark(); }
  };
  window.lifeosPaceSetMark = function (offset, show) {
    PACE.mark = offset;
    PACE.markOn = !!show;
    paceShowMark();
  };
  window.lifeosPaceClearMark = function () {
    PACE.mark = -1;
    PACE.markOn = false;
    paceHideMark();
  };
  window.lifeosPaceScrollToMark = function () {
    var line = paceShowMark();
    if (line) { window.scrollTo(0, Math.max(0, line.top - window.innerHeight * PACE_ANCHOR)); }
  };
  window.lifeosPaceStartAt = function (wpm, offset) {
    if (!paceSupported()) { post({ type: 'pace', state: 'unsupported' }); return; }
    clearTimeout(PACE.timer);
    paceFreeze();
    paceHideMark();
    PACE.wpm = wpm;
    PACE.idx = paceIndexAt(offset);
    PACE.line = null;
    PACE.running = true;
    post({ type: 'pace', state: 'running' });
    paceStep();
  };

  window.lifeosPaceStyle = function (lineColor, wordColor, dark) {
    paceStyle.textContent = '::highlight(lifeos-pace-line){background-color:' + lineColor + ';}' +
      '#lifeos-pace-fill{position:absolute;display:none;width:0;pointer-events:none;border-radius:4px;' +
      'z-index:2147483000;background:' + wordColor + ';mix-blend-mode:' + (dark ? 'screen' : 'multiply') + ';}';
    PACE.line = null;  // шрифт или тема могли изменить раскладку строк
  };
  window.lifeosPaceStart = function (wpm, fromTop) {
    if (!paceSupported()) { post({ type: 'pace', state: 'unsupported' }); return; }
    clearTimeout(PACE.timer);
    paceFreeze();
    PACE.wpm = wpm;
    if (PACE.dirty || !PACE.words) { paceBuild(); }
    paceHideMark();
    if (fromTop) {
      PACE.idx = 0;
    } else {
      // Продолжить с текущего слова, если оно на экране; иначе — с первого видимого.
      var rect = (PACE.idx >= 0 && PACE.idx < PACE.words.length) ? paceRect(PACE.idx) : null;
      if (!rect || rect.bottom < 0 || rect.top > window.innerHeight) { PACE.idx = paceFirstVisible(); PACE.line = null; }
    }
    PACE.running = true;
    post({ type: 'pace', state: 'running' });
    paceStep();
  };
  window.lifeosPacePause = function () {
    clearTimeout(PACE.timer);
    paceFreeze();
    if (PACE.running) { PACE.running = false; paceReport(); post({ type: 'pace', state: 'paused' }); }
  };
  window.lifeosPaceStop = function () {
    clearTimeout(PACE.timer);
    var wasActive = PACE.running || PACE.line !== null;
    PACE.running = false;
    paceClear();
    // Выключили подсветку — на её месте остаётся метка, чтобы знать, откуда продолжить.
    if (wasActive && PACE.words && PACE.idx >= 0 && PACE.idx < PACE.words.length) {
      paceReport();
      PACE.mark = PACE.words[PACE.idx].offset;
      paceShowMark();
    }
  };
  window.lifeosPaceSpeed = function (wpm) { PACE.wpm = wpm; };
  // Для автоматических проверок: текущее слово и строка.
  window.lifeosPaceDebug = function () {
    var w = (PACE.words && PACE.idx >= 0 && PACE.idx < PACE.words.length) ? PACE.words[PACE.idx] : null;
    return { word: w ? w.text : null, idx: PACE.idx, running: PACE.running,
             line: PACE.line ? { first: PACE.line.first, last: PACE.line.last, top: PACE.line.top } : null };
  };
  window.addEventListener('resize', function () { PACE.line = null; });
  // Касание экрана во время чтения ставит подсветку на паузу (пользователь листает или выделяет).
  document.addEventListener('touchstart', function () {
    if (PACE.running) { window.lifeosPacePause(); }
  }, { passive: true });

  document.addEventListener('click', function (e) {
    var el = e.target;
    while (el && el !== document.body) {
      if (el.getAttribute && el.getAttribute('data-hid')) {
        post({ type: 'tap', id: el.getAttribute('data-hid') });
        return;
      }
      el = el.parentNode;
    }
  });
})();
"""#

/// WKWebView с дополнительными пунктами в системном меню выделенного текста.
final class ReaderWebView: WKWebView {
    var onMenuAction: ((String) -> Void)?

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        builder.insertChild(ReaderMenu.make { [weak self] in self?.onMenuAction?($0) }, atStartOfMenu: .standardEdit)
    }
}

/// Фон страницы при чтении.
enum ReaderTheme: String, CaseIterable {
    case auto, light, white, sepia, gray, green, blue, dark, black

    var title: String {
        switch self {
        case .auto: "Авто"
        case .light: "Бумага"
        case .white: "Белый"
        case .sepia: "Сепия"
        case .gray: "Серый"
        case .green: "Зелёный"
        case .blue: "Голубой"
        case .dark: "Ночь"
        case .black: "Чёрный"
        }
    }

    func resolved(_ scheme: ColorScheme) -> ReaderTheme {
        self == .auto ? (scheme == .dark ? .dark : .light) : self
    }

    /// Фон, текст, ссылки (hex).
    private var colors: (bg: String, fg: String, link: String) {
        switch self {
        case .auto, .light: ("#FCF9F3", "#2D2722", "#B5593C")
        case .white: ("#FFFFFF", "#1C1C1E", "#B5593C")
        case .sepia: ("#F1E6CC", "#3B2F20", "#9A4A2F")
        case .gray: ("#E4E2DD", "#2A2927", "#9A4A2F")
        case .green: ("#DCE8D5", "#23301F", "#7A4A2A")
        case .blue: ("#DDE7F0", "#1F2A36", "#8A4A30")
        case .dark: ("#1B1916", "#E9E3D8", "#E0906F")
        case .black: ("#000000", "#D8D8D8", "#E0906F")
        }
    }

    var isDark: Bool { self == .dark || self == .black }

    /// Аргументы для lifeosSetTheme: цвета и нужно ли перекрашивать собственные цвета книги.
    var scriptArguments: String {
        let c = colors
        let force = self != .light && self != .white && self != .auto
        return "'\(c.bg)', '\(c.fg)', '\(c.link)', \(force)"
    }

    var background: UIColor {
        let hex = colors.bg.dropFirst()
        let value = UInt32(hex, radix: 16) ?? 0xFFFFFF
        return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}

/// Настройки чтения: цвет фона и размер шрифта.
struct ReaderSettingsSheet: View {
    @Binding var themeSetting: String
    @Binding var fontScale: Int
    @AppStorage(PaceMarkStore.settingKey) private var rememberPlace = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Цвет фона").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 14) {
                        ForEach(ReaderTheme.allCases, id: \.self) { theme in
                            let selected = themeSetting == theme.rawValue
                            Button {
                                themeSetting = theme.rawValue
                                Haptics.tap()
                            } label: {
                                VStack(spacing: 6) {
                                    ZStack {
                                        if theme == .auto {
                                            Circle().fill(LinearGradient(colors: [Color(uiColor: ReaderTheme.light.background), Color(uiColor: ReaderTheme.dark.background)],
                                                                         startPoint: .leading, endPoint: .trailing))
                                        } else {
                                            Circle().fill(Color(uiColor: theme.background))
                                        }
                                        Text("Аа").font(.callout.weight(.medium)).fontDesign(.serif)
                                            .foregroundStyle(theme.isDark ? Color.white : Color.black)
                                            .opacity(theme == .auto ? 0 : 1)
                                    }
                                    .frame(width: 48, height: 48)
                                    .overlay { Circle().strokeBorder(selected ? Brand.accent : Color.secondary.opacity(0.3), lineWidth: selected ? 3 : 1) }
                                    Text(theme.title).font(.caption2).foregroundStyle(Color.primary).lineLimit(1).minimumScaleFactor(0.8)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Фон: \(theme.title)")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Размер шрифта").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button { fontScale = max(fontScale - 10, 70) } label: {
                            Text("А").font(.callout).frame(maxWidth: .infinity).padding(.vertical, 12)
                        }
                        .accessibilityLabel("Мельче")
                        Text("\(fontScale)%").font(.subheadline.monospacedDigit()).frame(width: 56)
                        Button { fontScale = min(fontScale + 10, 220) } label: {
                            Text("А").font(.title2).frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                        .accessibilityLabel("Крупнее")
                    }
                    .buttonStyle(.bordered)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: $rememberPlace) {
                        Label("Запоминать, где остановился", systemImage: "bookmark")
                    }
                    .tint(Brand.accent)
                    Text("Ведущая подсветка оставит метку там, где вы её остановили, а «Продолжить» запустит её с этого места.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle("Настройки чтения")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
        .presentationDetents([.height(500), .large])
    }
}

struct EPUBSelection: Equatable {
    var start: Int
    var end: Int
    var text: String
}

enum EPUBPending {
    case fraction(Double)
    case highlight(UUID)
    case anchor(String)
}

@MainActor
private final class EPUBBridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    weak var owner: EPUBReaderController?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        owner?.handle(body)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        owner?.didFinishLoading()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        owner?.isLoading = false
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            owner?.follow(url)
            return .cancel
        }
        return .allow
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        owner?.reload()
    }
}

/// Управляет показом EPUB: одна глава — одна страница WKWebView с вертикальной прокруткой.
/// Позиция хранится как номер главы и доля прокрутки, выделения — как смещения в тексте главы.
@MainActor
@Observable
final class EPUBReaderController {
    let webView: ReaderWebView
    private let bridge = EPUBBridge()
    @ObservationIgnored private var manifest = EPUBManifest(spine: [], sizes: [], toc: [])
    @ObservationIgnored private var root = URL(fileURLWithPath: "/")
    @ObservationIgnored private var pending = EPUBPending.fraction(0)
    @ObservationIgnored private var theme = ReaderTheme.light
    @ObservationIgnored private var fontScale = 100
    @ObservationIgnored var highlightsProvider: ((Int) -> [Highlight])?
    @ObservationIgnored var onTapHighlight: ((UUID) -> Void)?
    /// Уже прочитанные абзацы главы (для восстановления) и отчёт о новых.
    @ObservationIgnored var readProvider: ((Int) -> [Int])?
    @ObservationIgnored var onRead: ((Int, [Int], Int, Int, Int) -> Void)?

    var spineIndex = 0
    var fraction = 0.0
    var selection: EPUBSelection?
    var isLoading = true
    private(set) var isConfigured = false
    var paceState = PaceState.off
    var paceUnsupported = false
    @ObservationIgnored private var paceWPM = 200.0
    @ObservationIgnored private var paceColor = PaceColor.mint
    /// Продолжить подсветку с начала следующей главы после её загрузки.
    @ObservationIgnored private var paceContinueOnLoad = false
    /// Место остановки подсветки и настройка «Запоминать, где остановился».
    var paceMark: PaceMark?
    @ObservationIgnored var rememberPlace = true
    @ObservationIgnored var onPaceMark: ((PaceMark) -> Void)?
    /// Запустить подсветку с этого смещения, когда загрузится глава с меткой.
    @ObservationIgnored private var paceStartOffsetOnLoad: Int?

    init() {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(
            WKUserScript(source: epubScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        webView = ReaderWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground
        webView.allowsLinkPreview = false
        configuration.userContentController.add(bridge, name: "lifeos")
        webView.navigationDelegate = bridge
        bridge.owner = self
    }

    func configure(root: URL, manifest: EPUBManifest, theme: ReaderTheme, fontScale: Int) {
        self.root = root.resolvingSymlinksInPath()
        self.manifest = manifest
        self.theme = theme
        self.fontScale = fontScale
        applyBackground()
        isConfigured = true
    }

    private func applyBackground() {
        webView.backgroundColor = theme.background
        webView.scrollView.backgroundColor = theme.background
        webView.underPageBackgroundColor = theme.background
    }

    #if DEBUG
    func demoSelect() { run("lifeosDemoSelect()") }
    #endif

    func teardown() {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "lifeos")
        webView.stopLoading()
    }

    var chapterCount: Int { manifest.spine.count }
    var chapterTitle: String { manifest.title(forSpine: spineIndex) }
    var progress: Double { manifest.progress(spineIndex: spineIndex, fraction: fraction) }

    func open(_ index: Int, then pending: EPUBPending = .fraction(0)) {
        guard manifest.spine.indices.contains(index) else { return }
        spineIndex = index
        if case .fraction(let value) = pending { fraction = value } else { fraction = 0 }
        selection = nil
        isLoading = true
        self.pending = pending
        webView.loadFileURL(root.appendingPathComponent(manifest.spine[index]), allowingReadAccessTo: root)
    }

    func reload() {
        open(spineIndex, then: .fraction(fraction))
    }

    func open(_ entry: TOCEntry) {
        guard let index = manifest.spine.firstIndex(of: entry.path) else { return }
        if index == spineIndex, !isLoading {
            run(entry.fragment.isEmpty ? "lifeosScrollTo(0)" : "lifeosScrollToAnchor(\(Self.quote(entry.fragment)))")
        } else {
            open(index, then: entry.fragment.isEmpty ? .fraction(0) : .anchor(entry.fragment))
        }
    }

    func show(_ highlight: Highlight) {
        if highlight.spineIndex == spineIndex, !isLoading {
            run("lifeosScrollToHighlight(\(Self.quote(highlight.uid.uuidString)))")
        } else {
            open(highlight.spineIndex, then: .highlight(highlight.uid))
        }
    }

    func setTheme(_ theme: ReaderTheme, fontScale: Int) {
        self.theme = theme
        self.fontScale = fontScale
        applyBackground()
        // Смена размера шрифта меняет высоту страницы — позиция восстанавливается по доле.
        // Во время ведущей подсветки прокруткой управляет она сама.
        let scroll = paceState == .running ? "" : "lifeosScrollTo(\(fraction));"
        run("lifeosSetTheme(\(theme.scriptArguments), \(fontScale)); \(paceStyleScript)\(markScript)\(scroll)")
    }

    // MARK: Ведущая подсветка

    func paceConfigure(wpm: Double, color: PaceColor) {
        paceWPM = wpm
        paceColor = color
        run(paceStyleScript + "lifeosPaceSpeed(\(wpm));")
    }

    func paceStart() {
        guard !isLoading else { return }
        clearSelection()
        run(paceStyleScript + "lifeosPaceStart(\(paceWPM), false);")
    }

    func pacePause() {
        run("lifeosPacePause();")
    }

    /// Продолжить с места остановки: в этой главе — сразу, в другой — после её загрузки.
    func paceResume() {
        guard let mark = paceMark, !isLoading else { return }
        clearSelection()
        if mark.spine == spineIndex {
            run(paceStyleScript + "lifeosPaceStartAt(\(paceWPM), \(mark.offset));")
        } else {
            paceStartOffsetOnLoad = mark.offset
            open(mark.spine)
        }
    }

    func setRememberPlace(_ on: Bool) {
        rememberPlace = on
        run(on ? markScript : "lifeosPaceClearMark();")
    }

    func clearPaceMark() {
        paceMark = nil
        run("lifeosPaceClearMark();")
    }

    /// Показать метку, если она в открытой главе.
    private var markScript: String {
        let dark = theme.isDark
        var script = "lifeosPaceMarkStyle(\(Self.quote(PaceMarkStore.bandCSS(dark: dark))), \(Self.quote(PaceMarkStore.accentCSS(dark: dark))));"
        if rememberPlace, let mark = paceMark, mark.spine == spineIndex {
            script += "lifeosPaceSetMark(\(mark.offset), true);"
        } else if rememberPlace {
            // Метки в этой главе нет, но запоминание включено: метка появится, когда подсветку выключат.
            script += "lifeosPaceSetMark(-1, true);"
        } else {
            script += "lifeosPaceClearMark();"
        }
        return script
    }

    func paceStop() {
        paceContinueOnLoad = false
        paceStartOffsetOnLoad = nil
        paceState = .off
        // Метку на месте остановки рисует сам скрипт, если запоминание включено.
        run("lifeosPaceStop();" + (rememberPlace ? "" : "lifeosPaceClearMark();"))
    }

    private var paceStyleScript: String {
        let dark = theme.isDark
        return "lifeosPaceStyle(\(Self.quote(paceColor.lineCSS(dark: dark))), \(Self.quote(paceColor.wordCSS(dark: dark))), \(dark));"
    }

    func apply(_ highlight: Highlight) {
        run("lifeosApply(\(Self.json(Self.payload(highlight))))")
    }

    func remove(_ highlight: Highlight) {
        run("lifeosRemove(\(Self.quote(highlight.uid.uuidString)))")
    }

    func clearSelection() {
        selection = nil
        run("lifeosClearSelection()")
    }

    // MARK: События из WebView

    fileprivate func didFinishLoading() {
        var script = "lifeosSetTheme(\(theme.scriptArguments), \(fontScale));"
        let highlights = (highlightsProvider?(spineIndex) ?? []).map(Self.payload)
        script += "lifeosApplyAll(\(Self.json(highlights)));"
        switch pending {
        case .fraction(let value): script += "lifeosScrollTo(\(value));"
        case .highlight(let id): script += "lifeosScrollToHighlight(\(Self.quote(id.uuidString)));"
        case .anchor(let name): script += "lifeosScrollToAnchor(\(Self.quote(name)));"
        }
        script += "lifeosReport();"
        script += "lifeosSetRead(\(Self.json(readProvider?(spineIndex) ?? [])));"
        script += paceStyleScript
        script += markScript
        if paceContinueOnLoad {
            paceContinueOnLoad = false
            script += "lifeosPaceStart(\(paceWPM), true);"
        } else if let offset = paceStartOffsetOnLoad {
            paceStartOffsetOnLoad = nil
            script += "lifeosPaceStartAt(\(paceWPM), \(offset));"
        } else if paceState != .off {
            paceState = .off
        }
        isLoading = false
        run(script)
    }

    fileprivate func handle(_ body: [String: Any]) {
        guard let type = body["type"] as? String else { return }
        switch type {
        case "scroll":
            guard !isLoading, let value = (body["fraction"] as? NSNumber)?.doubleValue else { return }
            fraction = value
        case "selection":
            if let info = body["info"] as? [String: Any],
               let start = (info["start"] as? NSNumber)?.intValue,
               let end = (info["end"] as? NSNumber)?.intValue,
               let text = info["text"] as? String, end > start {
                selection = EPUBSelection(start: start, end: end, text: text)
            } else {
                selection = nil
            }
        case "read":
            let indexes = (body["indexes"] as? [NSNumber])?.map(\.intValue) ?? []
            let read = (body["readWords"] as? NSNumber)?.intValue ?? 0
            let total = (body["totalWords"] as? NSNumber)?.intValue ?? 0
            let seconds = (body["seconds"] as? NSNumber)?.intValue ?? 0
            onRead?(spineIndex, indexes, read, total, seconds)
        case "tap":
            if let id = (body["id"] as? String).flatMap(UUID.init(uuidString:)) { onTapHighlight?(id) }
        case "pace":
            handlePace(body["state"] as? String)
        case "paceMark":
            guard rememberPlace, let offset = (body["offset"] as? NSNumber)?.intValue else { return }
            let mark = PaceMark(spine: spineIndex, offset: offset, word: body["word"] as? String ?? "")
            paceMark = mark
            onPaceMark?(mark)
        default:
            break
        }
    }

    private func handlePace(_ state: String?) {
        switch state {
        case "running": paceState = .running
        case "paused": paceState = .paused
        case "unsupported":
            paceState = .off
            paceUnsupported = true
        case "end":
            // Глава дочитана — переходим к следующей и продолжаем с её начала.
            if spineIndex < chapterCount - 1 {
                paceContinueOnLoad = true
                open(spineIndex + 1)
            } else {
                paceState = .off
            }
        default: break
        }
    }

    /// Внутренние ссылки книги ведут к главам, внешние открываются в браузере.
    fileprivate func follow(_ url: URL) {
        guard url.isFileURL else {
            if url.scheme?.hasPrefix("http") == true { UIApplication.shared.open(url) }
            return
        }
        let path = url.resolvingSymlinksInPath().path
        let base = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard path.hasPrefix(base) else { return }
        let relative = String(path.dropFirst(base.count))
        open(TOCEntry(title: "", path: relative, fragment: url.fragment ?? "", level: 0))
    }

    private func run(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private static func payload(_ highlight: Highlight) -> [String: Any] {
        ["id": highlight.uid.uuidString, "start": highlight.startOffset, "end": highlight.endOffset,
         "color": Palette.highlightCSS(highlight.colorKey)]
    }

    private static func json(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let string = String(data: data, encoding: .utf8) else { return "null" }
        return string
    }

    private static func quote(_ string: String) -> String {
        let encoded = json([string])
        return String(encoded.dropFirst().dropLast())
    }
}

private struct EPUBWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct WordPick: Identifiable {
    let id = UUID()
    let hanzi: String
}

struct EPUBReaderView: View {
    @Bindable var book: Book
    let manifest: EPUBManifest
    let target: ReaderTarget?
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("epubFontScale") private var fontScale = 100
    @AppStorage("epubTheme") private var themeSetting = ReaderTheme.auto.rawValue
    @AppStorage("readerHintSeen") private var hintSeen = false
    @State private var toast: String?
    @State private var showSettings = false
    @State private var wordToAdd: WordPick?
    @State private var log = ReadingLog()
    @State private var honestProgress = 0.0
    @State private var controller = EPUBReaderController()
    @State private var tracker = ReadingUnitTracker()
    @State private var showPanel = false
    @State private var editing: Highlight?
    @AppStorage("paceSpeed") private var paceSpeed = 1.0
    @AppStorage("paceColor") private var paceColorKey = PaceColor.mint.rawValue
    @AppStorage("paceBaseWPM") private var paceBase = PaceSettings.defaultBase
    @AppStorage(PaceMarkStore.settingKey) private var rememberPlace = true

    private var theme: ReaderTheme {
        (ReaderTheme(rawValue: themeSetting) ?? .auto).resolved(colorScheme)
    }

    private var currentBookmark: Bookmark? {
        book.bookmarkList.first { $0.spineIndex == controller.spineIndex && abs($0.scroll - controller.fraction) < 0.02 }
    }

    // Тело разбито на части: длинную цепочку модификаторов компилятор не успевает проверить.
    var body: some View {
        withLifecycle
    }

    private var readerContent: some View {
        ZStack {
            Color(uiColor: theme.background).ignoresSafeArea()
            EPUBWebView(webView: controller.webView)
            if controller.isLoading { ProgressView() }
        }
        .overlay(alignment: .bottomTrailing) { startOverlay }
    }

    /// «Запуск», а если есть место остановки — «Продолжить» с него и «Отсюда».
    @ViewBuilder private var startOverlay: some View {
        if controller.paceState == .off, controller.selection == nil, !controller.isLoading {
            Group {
                if rememberPlace, let mark = controller.paceMark {
                    PaceResumeButtons(word: mark.word, onResume: { controller.paceResume() },
                                      onStartHere: { controller.paceStart() }, onClear: clearMark)
                } else {
                    PaceStartButton { controller.paceStart() }
                }
            }
            .padding(.trailing, 16)
            .padding(.bottom, 12)
            .transition(.scale.combined(with: .opacity))
        }
    }

    private func clearMark() {
        controller.clearPaceMark()
        PaceMarkStore.clear(book.uid, .text)
        Haptics.tap()
    }

    private var withChrome: some View {
        readerContent
            .navigationTitle(controller.chapterTitle.isEmpty ? book.title : controller.chapterTitle)
            .toolbar { toolbarItems }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .toast($toast)
            .animation(.spring(duration: 0.3), value: controller.selection != nil)
            .animation(.spring(duration: 0.3), value: controller.paceState)
    }

    private var withSheets: some View {
        withChrome
            .sheet(item: $wordToAdd) { pick in
                if let words = AppStores.words {
                    QuickWordSheet(hanzi: pick.hanzi).modelContainer(words)
                }
            }
            .sheet(isPresented: $showSettings) {
                ReaderSettingsSheet(themeSetting: $themeSetting, fontScale: $fontScale)
            }
            .sheet(isPresented: $showPanel) { panel }
            .sheet(item: $editing) { highlightSheet($0) }
            .alert("Ведущая подсветка недоступна", isPresented: $controller.paceUnsupported) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Для неё нужна iOS 18 или новее.")
            }
    }

    private var withLifecycle: some View {
        withSheets
            .onAppear(perform: start)
            .onDisappear(perform: close)
            .onChange(of: theme) { _, value in controller.setTheme(value, fontScale: fontScale) }
            .onChange(of: fontScale) { _, scale in controller.setTheme(theme, fontScale: scale) }
            .onChange(of: controller.fraction) { _, _ in savePosition() }
            .onChange(of: controller.spineIndex) { _, _ in chapterChanged() }
            .onChange(of: controller.paceState) { _, _ in paceStateChanged() }
            .onChange(of: paceKey) { _, _ in configurePace() }
            .onChange(of: rememberPlace) { _, on in controller.setRememberPlace(on) }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { showSettings = true } label: { Image(systemName: "textformat.size") }
                .accessibilityLabel("Цвет фона и размер шрифта")
            Button(action: toggleBookmark) {
                Image(systemName: currentBookmark == nil ? "bookmark" : "bookmark.fill")
            }
            .accessibilityLabel(currentBookmark == nil ? "Добавить закладку" : "Убрать закладку")
            Button { showPanel = true } label: { Image(systemName: "list.bullet") }
                .accessibilityLabel("Оглавление, закладки и выделения")
        }
    }

    @ViewBuilder private var bottomBar: some View {
        if controller.paceState != .off {
            PaceBar(state: controller.paceState, speed: $paceSpeed, colorKey: $paceColorKey, baseWPM: $paceBase,
                    rememberPlace: $rememberPlace, onToggle: togglePace, onStop: { controller.paceStop() })
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if controller.selection != nil {
            SelectionBar(onHighlight: { makeHighlight(color: $0) },
                         onQuote: { makeHighlight(color: "yellow", favorite: true) },
                         onComment: { makeHighlight(color: "yellow", edit: true) },
                         onCopy: {
                             UIPasteboard.general.string = controller.selection?.text
                             controller.clearSelection()
                         },
                         onWord: (controller.selection?.text.count ?? 0) <= 40 ? { addWord() } : nil)
        } else {
            VStack(spacing: 0) {
                if !hintSeen { ReaderHint { withAnimation { hintSeen = true } } }
                ReadingUnitBar(tracker: tracker)
                chapterBar
            }
        }
    }

    private var panel: some View {
        ReaderPanel(book: book,
                    toc: manifest.toc.enumerated().map { ReaderTOCItem(id: $0.offset, title: $0.element.title, level: $0.element.level) },
                    onTOC: { controller.open(manifest.toc[$0.id]) },
                    onBookmark: { controller.open($0.spineIndex, then: .fraction($0.scroll)) },
                    onHighlight: { controller.show($0) })
    }

    private func highlightSheet(_ highlight: Highlight) -> some View {
        HighlightSheet(highlight: highlight,
                       onColorChange: {
                           controller.remove(highlight)
                           controller.apply(highlight)
                       },
                       onDelete: {
                           controller.remove(highlight)
                           DataService.delete(highlight, context)
                       })
    }

    // MARK: Ведущая подсветка

    private var paceKey: String { "\(paceSpeed)|\(paceBase)|\(paceColorKey)" }

    private func configurePace() {
        controller.paceConfigure(wpm: Double(paceBase) * paceSpeed, color: PaceColor(rawValue: paceColorKey) ?? .mint)
    }

    private func togglePace() {
        if controller.paceState == .running { controller.pacePause() } else { controller.paceStart() }
    }

    /// Пока идёт подсветка, экран не гаснет.
    private func paceStateChanged() {
        let running: Bool = controller.paceState == .running
        UIApplication.shared.isIdleTimerDisabled = running
    }

    private func chapterChanged() {
        savePosition()
        syncUnit()
    }

    private func close() {
        controller.paceStop()
        UIApplication.shared.isIdleTimerDisabled = false
        savePosition(force: true)
        tracker.close()
        controller.teardown()
    }

    private var chapterBar: some View {
        HStack {
            Button { controller.open(controller.spineIndex - 1) } label: {
                Image(systemName: "chevron.left").padding(8)
            }
            .disabled(controller.spineIndex == 0)
            .accessibilityLabel("Предыдущая глава")
            Spacer()
            VStack(spacing: 4) {
                Text("Раздел \(controller.spineIndex + 1) из \(controller.chapterCount) · прочитано \(Int((honestProgress * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                ProgressBar(progress: honestProgress, height: 3).frame(width: 160)
            }
            Spacer()
            Button { controller.open(controller.spineIndex + 1) } label: {
                Image(systemName: "chevron.right").padding(8)
            }
            .disabled(controller.spineIndex >= controller.chapterCount - 1)
            .accessibilityLabel("Следующая глава")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func start() {
        guard !controller.isConfigured else { return }
        controller.configure(root: book.contentURL, manifest: manifest, theme: theme, fontScale: fontScale)
        configurePace()
        // Место остановки подсветки: метка появится в своей главе, «Продолжить» запустит с неё.
        controller.rememberPlace = rememberPlace
        controller.paceMark = PaceMarkStore.load(book.uid, .text)
        let uid = book.uid
        controller.onPaceMark = { PaceMarkStore.save($0, uid, .text) }
        controller.highlightsProvider = { index in
            book.highlightList.filter { $0.pageIndex < 0 && $0.spineIndex == index }
        }
        controller.onTapHighlight = { id in
            editing = book.highlightList.first { $0.uid == id }
        }
        log = ReadingLog.load(book.directory)
        honestProgress = log.progress(manifest)
        tracker.configure(book: book, units: ReadingUnits.epub(manifest, chapters: book.format == .epub), sizes: manifest.sizes)
        controller.readProvider = { index in log.chapter(index).read }
        controller.onRead = { spine, indexes, read, total, seconds in
            record(spine: spine, indexes: indexes, read: read, total: total, seconds: seconds)
        }
        controller.webView.onMenuAction = { action in
            switch action {
            case "word": addWord()
            case "favorite": makeHighlight(color: "yellow", favorite: true)
            case "comment": makeHighlight(color: "yellow", edit: true)
            default: makeHighlight(color: "yellow")
            }
        }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "demoSelect") {
            Task {
                try? await Task.sleep(for: .seconds(3))
                controller.demoSelect()
                if UserDefaults.standard.bool(forKey: "demoFavorite") {
                    try? await Task.sleep(for: .seconds(1))
                    makeHighlight(color: "yellow", favorite: true)
                }
            }
        }
        #endif
        switch target {
        case .highlight(let highlight):
            controller.open(highlight.spineIndex, then: .highlight(highlight.uid))
        case .bookmark(let bookmark):
            controller.open(bookmark.spineIndex, then: .fraction(bookmark.scroll))
        case nil:
            controller.open(min(book.spineIndex, manifest.spine.count - 1), then: .fraction(book.spineScroll))
        }
    }

    /// Позиция пишется в базу не на каждое событие прокрутки, а при заметном сдвиге и при закрытии книги:
    /// иначе экраны под ридером перерисовываются несколько раз в секунду.
    private func savePosition(force: Bool = false) {
        guard !controller.isLoading else { return }
        let moved = book.spineIndex != controller.spineIndex
            || abs(book.spineScroll - controller.fraction) >= 0.03
            || (controller.fraction >= 0.999 && book.spineScroll < 0.999)
        guard force || moved else { return }
        book.spineIndex = controller.spineIndex
        book.spineScroll = controller.fraction
    }

    /// Отчёт читалки: какие абзацы главы засчитаны как прочитанные и сколько секунд шло активное чтение.
    /// Единица чтения (глава или раздел), в которой сейчас читатель: её прогресс — честно прочитанная доля.
    private func syncUnit() {
        tracker.moveEPUB(spineIndex: controller.spineIndex) { log.chapter($0).fraction }
    }

    private func record(spine: Int, indexes: [Int], read: Int, total: Int, seconds: Int) {
        defer { syncUnit() }
        ReadingTracker.isTracking = true
        ReadingTracker.activeSeconds += seconds
        var chapter = log.chapter(spine)
        guard total > 0, indexes.count != chapter.read.count || chapter.totalWords != total else { return }
        chapter.read = indexes
        chapter.readWords = read
        chapter.totalWords = total
        log.chapters[String(spine)] = chapter
        log.save(book.directory)
        honestProgress = log.progress(manifest)
        book.updateProgress(honestProgress)
    }

    private func addWord() {
        let text = (controller.selection?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= (Chinese.containsHanzi(text) ? 12 : 40) else {
            toast = "Выделите одно слово или короткую фразу"
            return
        }
        controller.clearSelection()
        wordToAdd = WordPick(hanzi: text)
    }

    private func toggleBookmark() {
        if let bookmark = currentBookmark {
            context.delete(bookmark)
        } else {
            let title = controller.chapterTitle.isEmpty ? "Раздел \(controller.spineIndex + 1)" : controller.chapterTitle
            let bookmark = Bookmark(title: "\(title) · \(Int((controller.fraction * 100).rounded()))%", book: book)
            bookmark.spineIndex = controller.spineIndex
            bookmark.scroll = controller.fraction
            context.insert(bookmark)
        }
        try? context.save()
        Haptics.tap()
    }

    private func makeHighlight(color: String, favorite: Bool = false, edit: Bool = false) {
        guard let selection = controller.selection else { return }
        let text = selection.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let highlight = Highlight(text: text, colorKey: color, book: book)
        highlight.pageIndex = -1
        highlight.spineIndex = controller.spineIndex
        highlight.startOffset = selection.start
        highlight.endOffset = selection.end
        highlight.chapter = controller.chapterTitle
        highlight.isFavorite = favorite
        context.insert(highlight)
        controller.apply(highlight)
        controller.clearSelection()
        try? context.save()
        hintSeen = true
        if favorite {
            Haptics.success()
            toast = "Цитата сохранена в избранное"
        } else {
            Haptics.tap()
        }
        if edit { editing = highlight }
    }
}
