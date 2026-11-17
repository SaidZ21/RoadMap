import SwiftUI
import SwiftData
import WebKit

/// Скрипт, внедряемый в каждую главу: оформление и раскладка (лента или страницы), отслеживание позиции
/// и выделения, наложение сохранённых подсветок по смещениям в тексте главы, ведущая подсветка, сноски.
private let epubScript = #"""
(function () {
  if (window.lifeosReady) { return; }
  window.lifeosReady = true;
  var post = function (m) { try { window.webkit.messageHandlers.lifeos.postMessage(m); } catch (e) {} };
  var head = document.head || document.getElementsByTagName('head')[0] || document.documentElement;
  var meta = document.createElement('meta');
  meta.setAttribute('name', 'viewport');
  meta.setAttribute('content', 'width=device-width, initial-scale=1, minimum-scale=1, maximum-scale=1, user-scalable=no');
  head.appendChild(meta);
  var style = document.createElement('style');
  head.appendChild(style);
  // Раскладка страницами — отдельным стилем после основного: его правила перекрывают ленту.
  var layoutStyle = document.createElement('style');
  head.appendChild(layoutStyle);

  // ----- Раскладка: «лента» (вертикальная прокрутка главы) или «страницы» (колонки CSS, листание по горизонтали).
  // Страница — ровно ширина экрана: на телефоне одна колонка, на широком экране две. В страницах прокрутку
  // ведёт только скрипт (собственная прокрутка WebView выключена): свайп тянет страницу за пальцем и
  // доводит до соседней, касание края листает. Длинная глава делится на части (~15 страниц): раскладывается
  // только текущая часть, остальные скрыты — так листание не тормозит и на романе в одном файле.
  var LAYOUT = { paged: false, bottom: 64, W: 0, H: 0, cols: 1, side: 22, top: 20, pages: 1, part: 0,
                 anchor: -1, touching: false, hadSelection: false, anim: 0, animTarget: -1, deferred: false };

  // Перенос слов работает, только если известен язык текста.
  function ensureLang() {
    var root = document.documentElement;
    if (root.getAttribute('lang') || root.getAttribute('xml:lang') || !document.body) { return; }
    var sample = (document.body.textContent || '').slice(0, 4000);
    if (/[а-яё]/i.test(sample)) { root.setAttribute('lang', 'ru'); }
    else if (/[a-z]{3}/i.test(sample)) { root.setAttribute('lang', 'en'); }
  }

  window.lifeosSetTheme = function (bg, fg, link, force, scale) {
    var anchor = LAYOUT.anchor;
    var css = 'html{-webkit-text-size-adjust:' + scale + '% !important;background:' + bg + ' !important;}' +
      'body{background:' + bg + ' !important;color:' + fg + ' !important;margin:0 auto !important;' +
      'padding:16px 22px 220px 22px !important;line-height:1.65 !important;word-wrap:break-word;' +
      'overflow-wrap:break-word;max-width:44em !important;width:auto !important;height:auto !important;' +
      '-webkit-column-count:auto !important;-webkit-user-select:text;font-family:ui-serif,"New York",Georgia,serif;}' +
      'p{text-indent:1.6em !important;margin-top:0 !important;margin-bottom:0.35em !important;' +
      'text-align:justify;-webkit-hyphens:auto;hyphens:auto;}' +
      'h1+p,h2+p,h3+p,h4+p,blockquote p,li p,td p{text-indent:0 !important;}' +
      'img,svg,video{max-width:100% !important;height:auto !important;}' +
      'pre{white-space:pre-wrap;}table{max-width:100%;}' +
      'a{color:' + link + ' !important;}' +
      '::selection{background:rgba(181,89,60,0.28);}' +
      '.lifeos-hl{border-radius:3px;cursor:pointer;}' +
      '.lifeos-hidden{display:none !important;}';
    if (force) {
      css += 'body *:not(.lifeos-hl):not(a){color:' + fg + ' !important;background-color:transparent !important;}';
    }
    style.textContent = css;
    ensureLang();
    relayout(anchor);
  };

  // Вид листания и нижнее поле страницы (под кнопкой запуска подсветки).
  window.lifeosSetLayout = function (paged, bottom) {
    var anchor = LAYOUT.anchor;
    LAYOUT.paged = !!paged;
    LAYOUT.bottom = bottom;
    relayout(anchor);
  };

  function relayout(anchor) {
    if (!document.body) { return; }
    cancelAnimationFrame(LAYOUT.anim);
    LAYOUT.animTarget = -1;
    buildUnits();
    PART_PAGES = {};
    if (LAYOUT.paged) {
      var W = document.documentElement.clientWidth || window.innerWidth, H = window.innerHeight;
      var cols = W >= 700 ? 2 : 1, side = W >= 700 ? 36 : 22, top = LAYOUT.top, bottom = LAYOUT.bottom;
      LAYOUT.W = W; LAYOUT.H = H; LAYOUT.cols = cols; LAYOUT.side = side;
      var columnHeight = Math.max(120, H - top - bottom);
      layoutStyle.textContent =
        'html{height:' + H + 'px !important;overflow:hidden !important;}' +
        'body{display:block !important;box-sizing:border-box !important;width:' + W + 'px !important;' +
        'max-width:none !important;min-width:0 !important;height:' + H + 'px !important;margin:0 !important;' +
        'padding:' + top + 'px ' + side + 'px ' + bottom + 'px ' + side + 'px !important;overflow:visible !important;' +
        '-webkit-column-count:' + cols + ' !important;column-count:' + cols + ' !important;' +
        '-webkit-column-gap:' + (2 * side) + 'px !important;column-gap:' + (2 * side) + 'px !important;' +
        '-webkit-column-fill:auto !important;column-fill:auto !important;}' +
        'img,svg,video{max-height:' + columnHeight + 'px !important;object-fit:contain;}' +
        'h1,h2,h3,h4,h5,h6{-webkit-column-break-after:avoid;break-after:avoid;}' +
        'img,figure,tr{-webkit-column-break-inside:avoid;break-inside:avoid;}' +
        'p{orphans:2;widows:2;}';
      var part = anchor >= 0 ? partOfOffset(anchor) : Math.min(LAYOUT.part, PARTS.length - 1);
      showPart(part, true);
    } else {
      showAll();
      layoutStyle.textContent = '';
      document.documentElement.style.minWidth = '';
      LAYOUT.W = document.documentElement.clientWidth || window.innerWidth;
      LAYOUT.H = window.innerHeight;
      LAYOUT.pages = 1;
    }
    PACE.line = null;
    // Слои подсветки стоят в координатах прежней раскладки: заливка скрывается до следующего слова,
    // метка остановки встаёт на новое место.
    if (PACE.fill && !PACE.running) { PACE.fill.style.display = 'none'; }
    if (anchor >= 0) { revealOffset(anchor); keepAnchor(anchor); }
    if (PACE.markOn) { paceShowMark(); }
  }
  // После перестройки (шрифт, поворот, вид листания) опорой остаётся то же слово, пока читатель
  // не перелистнул: иначе при нескольких сменах подряд место сползало бы к началу страницы.
  function placeKey() { return LAYOUT.paged ? LAYOUT.part + ':' + currentPage() : 'y' + Math.round(window.scrollY); }
  function keepAnchor(offset) { LAYOUT.anchor = offset; LAYOUT.kept = placeKey(); }

  // ----- Части главы. Единица — элемент верхнего уровня текста (абзац, заголовок, таблица…): большие
  // обёртки раскрываются до их детей. Смещения в тексте главы (выделения, метки, место чтения) общие
  // для всех частей: скрытые элементы остаются в документе.
  var UNITS = null, PARTS = [], TOTAL = 0, PART_PAGES = {};
  var UNIT_MAX = 6000, PART_TARGET = 24000, PART_MIN = 40000;
  function buildUnits() {
    if (UNITS || !document.body) { return; }
    UNITS = [];
    var skip = /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE)$/;
    var atomic = /^(P|LI|OL|TABLE|PRE|H[1-6]|IMG|SVG|FIGURE|DL|TR)$/;
    function visit(parent) {
      var child = parent.firstChild;
      while (child) {
        var next = child.nextSibling;
        if (child.nodeType === 3) {
          if (/\S/.test(child.data)) {
            // Свободный текст в обёртке — в отдельный span, чтобы его можно было скрыть вместе с частью.
            var span = document.createElement('span');
            parent.insertBefore(span, child);
            span.appendChild(child);
            UNITS.push({ el: span });
          }
        } else if (child.nodeType === 1 && child.id !== 'lifeos-end' && !skip.test(String(child.nodeName).toUpperCase())) {
          var name = String(child.nodeName).toUpperCase();
          if (!atomic.test(name) && child.firstChild && (child.textContent || '').length > UNIT_MAX) { visit(child); }
          else { UNITS.push({ el: child }); }
        }
        child = next;
      }
    }
    visit(document.body);
    UNITS.forEach(function (u, i) { u.el.lifeosUnit = i; u.start = -1; u.end = -1; });
    // Смещения единиц — по тем же текстовым узлам, что у выделений (все узлы body по порядку).
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null), node, pos = 0;
    while ((node = walker.nextNode())) {
      var unit = unitIndexOf(node);
      if (unit >= 0) {
        if (UNITS[unit].start < 0) { UNITS[unit].start = pos; }
        UNITS[unit].end = pos + node.data.length;
      }
      pos += node.data.length;
    }
    TOTAL = pos;
    var last = 0;
    UNITS.forEach(function (u) {
      if (u.start < 0) { u.start = last; u.end = last; }
      last = u.end;
      u.heading = /^H[1-6]$/.test(String(u.el.nodeName).toUpperCase());
      u.weight = Math.max(u.end - u.start, (u.el.querySelector && u.el.querySelector('img,svg')) || /^(IMG|SVG)$/i.test(u.el.nodeName) ? 600 : 0);
    });
    buildParts();
  }
  function buildParts() {
    PARTS = [];
    var n = UNITS.length;
    function add(from, to) {
      PARTS.push({ from: from, to: to, start: from === 0 ? 0 : UNITS[from].start, end: to + 1 < n ? UNITS[to + 1].start : TOTAL });
    }
    if (TOTAL < PART_MIN || n < 2) { add(0, Math.max(0, n - 1)); return; }
    var from = 0, size = 0;
    for (var i = 0; i < n; i++) {
      // Новая часть — перед заголовком, если набралась половина, или как только набралась целая.
      if (i > from && (size >= PART_TARGET || (UNITS[i].heading && size >= PART_TARGET / 2))) {
        add(from, i - 1);
        from = i;
        size = 0;
      }
      size += UNITS[i].weight;
    }
    // Короткий хвост присоединяется к предыдущей части.
    if (PARTS.length && size < PART_TARGET / 4) { var prev = PARTS.pop(); from = prev.from; }
    add(from, n - 1);
  }
  function unitIndexOf(node) {
    while (node && node !== document.body) {
      if (node.lifeosUnit !== undefined) { return node.lifeosUnit; }
      node = node.parentNode;
    }
    return -1;
  }
  function partOfOffset(offset) {
    var lo = 0, hi = PARTS.length - 1, ans = 0;
    while (lo <= hi) {
      var mid = (lo + hi) >> 1;
      if (PARTS[mid].start <= offset) { ans = mid; lo = mid + 1; } else { hi = mid - 1; }
    }
    return ans;
  }
  function partOfNode(node) {
    var u = unitIndexOf(node);
    if (u < 0) { return LAYOUT.part; }
    for (var k = 0; k < PARTS.length; k++) { if (u >= PARTS[k].from && u <= PARTS[k].to) { return k; } }
    return LAYOUT.part;
  }
  // Показать часть k (в страницах): остальные единицы скрываются, страницы пересчитываются.
  function showPart(k, force) {
    k = Math.max(0, Math.min(PARTS.length - 1, k));
    if (!force && k === LAYOUT.part && LAYOUT.shown === k) { return false; }
    if (PARTS.length > 1) {
      var p = PARTS[k];
      for (var i = 0; i < UNITS.length; i++) {
        var hide = i < p.from || i > p.to;
        if (hide !== !!UNITS[i].hidden) {
          UNITS[i].hidden = hide;
          if (hide) { UNITS[i].el.classList.add('lifeos-hidden'); } else { UNITS[i].el.classList.remove('lifeos-hidden'); }
        }
      }
    }
    LAYOUT.part = k;
    LAYOUT.shown = k;
    PACE.line = null;
    measureAndTame();
    return true;
  }
  function showAll() {
    if (!UNITS) { return; }
    UNITS.forEach(function (u) { if (u.hidden) { u.hidden = false; u.el.classList.remove('lifeos-hidden'); } });
    LAYOUT.shown = -1;
  }

  // Число страниц — по пустому маркеру в конце главы: номер колонки, в которую он попал.
  function endMarker() {
    var el = document.getElementById('lifeos-end');
    if (!el) {
      el = document.createElement('div');
      el.id = 'lifeos-end';
      el.setAttribute('aria-hidden', 'true');
      el.style.cssText = 'display:block;height:0;margin:0;padding:0;border:0;';
    }
    if (el.parentNode !== document.body || el.nextSibling) { document.body.appendChild(el); }
    return el;
  }
  function measure() {
    if (!LAYOUT.paged || !document.body || !LAYOUT.W) { return; }
    var r = endMarker().getBoundingClientRect();
    var step = LAYOUT.W / LAYOUT.cols;
    var column = Math.max(0, Math.round((r.left + window.scrollX - LAYOUT.side) / step));
    // Маркер в начале пустой страницы (текст закончился ровно в конце предыдущей) — такой страницы нет.
    if (column > 0 && column % LAYOUT.cols === 0 && r.top <= LAYOUT.top + 1) { column -= 1; }
    LAYOUT.pages = Math.floor(column / LAYOUT.cols) + 1;
    PART_PAGES[LAYOUT.part] = LAYOUT.pages;
    document.documentElement.style.minWidth = (LAYOUT.pages * LAYOUT.W) + 'px';
    if (window.scrollX > (LAYOUT.pages - 1) * LAYOUT.W) { window.scrollTo((LAYOUT.pages - 1) * LAYOUT.W, 0); }
  }
  // Широкие элементы (оглавления-таблицы с отточиями из неразрывных пробелов, блоки с заданной шириной)
  // вылезали бы на соседние страницы. Блоки ужимаются до ширины колонки, широкая таблица обрезается
  // по краю колонки (overflow-x: clip не мешает делить её по страницам). Текст не меняется.
  function tameOverflow() {
    var limit = LAYOUT.W / LAYOUT.cols - 2 * LAYOUT.side + 2;
    var all = document.body.getElementsByTagName('*'), wide = [], fixed = 0, i;
    for (i = 0; i < all.length; i++) { if (all[i].offsetWidth > limit) { wide.push(all[i]); } }
    wide.forEach(function (el) {
      var display = getComputedStyle(el).display;
      if (display === 'table' || display === 'inline-table') {
        el.style.setProperty('display', 'block', 'important');
      } else if (!/^(block|flex|grid|list-item|inline-block|flow-root)$/.test(display) || (el.closest && el.closest('table'))) {
        return;
      }
      el.style.setProperty('max-width', '100%', 'important');
      el.style.setProperty('overflow-x', 'clip', 'important');
      fixed += 1;
    });
    return fixed;
  }
  function measureAndTame() {
    measure();
    if (document.documentElement.scrollWidth > LAYOUT.pages * LAYOUT.W + 1 && tameOverflow() > 0) { measure(); }
  }
  var measureTimer = null;
  function scheduleMeasure() {
    if (!LAYOUT.paged) { return; }
    clearTimeout(measureTimer);
    measureTimer = setTimeout(function () {
      measureAndTame();
      window.lifeosReport();
    }, 120);
  }
  document.addEventListener('load', function (e) {
    if (e.target && e.target.tagName && e.target.tagName.toUpperCase() === 'IMG') { scheduleMeasure(); }
  }, true);
  window.addEventListener('load', scheduleMeasure);
  if (document.fonts && document.fonts.ready) { document.fonts.ready.then(scheduleMeasure); }

  function currentPage() {
    if (!LAYOUT.W) { return 0; }
    // Во время перелистывания страница — та, на которую листаем.
    var x = LAYOUT.animTarget >= 0 ? LAYOUT.animTarget : window.scrollX;
    return Math.max(0, Math.min(LAYOUT.pages - 1, Math.round(x / LAYOUT.W)));
  }
  function pageOfX(x) { return Math.max(0, Math.min(LAYOUT.pages - 1, Math.floor((x + 1) / LAYOUT.W))); }
  function goPage(page, ms) {
    page = Math.max(0, Math.min(LAYOUT.pages - 1, page));
    var x = page * LAYOUT.W;
    // Уже листается на эту страницу — анимация не начинается заново.
    if (ms && LAYOUT.animTarget === x) { return; }
    cancelAnimationFrame(LAYOUT.anim);
    LAYOUT.animTarget = -1;
    if (!ms || Math.abs(window.scrollX - x) < 1) { window.scrollTo(x, 0); return; }
    var from = window.scrollX, delta = x - from, t0 = null;
    LAYOUT.animTarget = x;
    function frame(t) {
      if (t0 === null) { t0 = t; }
      var p = Math.min(1, (t - t0) / ms);
      var e = 1 - Math.pow(1 - p, 3);
      window.scrollTo(from + delta * e, 0);
      if (p < 1) { LAYOUT.anim = requestAnimationFrame(frame); } else { LAYOUT.animTarget = -1; window.lifeosReport(); }
    }
    LAYOUT.anim = requestAnimationFrame(frame);
  }
  // Перелистнуть на страницу текущей части; за её краем — соседняя часть, за краем главы — соседняя глава.
  function turnTo(target, animated) {
    var page = currentPage();
    if (target > LAYOUT.pages - 1) {
      if (LAYOUT.part < PARTS.length - 1) {
        showPart(LAYOUT.part + 1);
        goPage(0, 0);
        window.lifeosReport();
      } else {
        goPage(LAYOUT.pages - 1, animated ? 200 : 0);
        post({ type: 'edge', delta: 1 });
      }
      return;
    }
    if (target < 0) {
      if (LAYOUT.part > 0) {
        showPart(LAYOUT.part - 1);
        goPage(LAYOUT.pages - 1, 0);
        window.lifeosReport();
      } else {
        goPage(0, animated ? 200 : 0);
        post({ type: 'edge', delta: -1 });
      }
      return;
    }
    goPage(target, animated && target !== page ? 260 : (animated ? 160 : 0));
  }
  window.lifeosTurn = function (delta) { if (LAYOUT.paged) { turnTo(currentPage() + delta, true); } };

  // Показать место в тексте: в ленте — прокруткой, в страницах — открыть часть и страницу с ним.
  function revealRect(rect, center) {
    if (!rect) { return; }
    if (LAYOUT.paged) {
      goPage(pageOfX(rect.left + window.scrollX), 0);
    } else if (center) {
      window.scrollTo(0, Math.max(0, rect.top + window.scrollY - window.innerHeight / 2 + rect.height / 2));
    } else {
      window.scrollTo(0, Math.max(0, rect.top + window.scrollY - 12));
    }
  }
  function revealElement(el, center) {
    if (!el) { return; }
    buildUnits();
    if (LAYOUT.paged) { showPart(partOfNode(el)); }
    var rects = el.getClientRects();
    revealRect(rects.length ? rects[0] : el.getBoundingClientRect(), center);
  }

  // ----- Место в тексте главы (смещение символа) ↔ точка на экране.
  // Смещение считается внутри своей единицы — без обхода всей главы.
  function offsetOfPosition(container, offset) {
    buildUnits();
    var u = unitIndexOf(container), root = u >= 0 ? UNITS[u].el : document.body, base = u >= 0 ? UNITS[u].start : 0;
    var r = document.createRange();
    r.selectNodeContents(root);
    r.setEnd(container, offset);
    return base + r.toString().length;
  }
  function positionOfOffset(offset) {
    buildUnits();
    var lo = 0, hi = UNITS.length - 1, u = -1;
    while (lo <= hi) {
      var mid = (lo + hi) >> 1;
      if (UNITS[mid].start <= offset) { u = mid; lo = mid + 1; } else { hi = mid - 1; }
    }
    while (u > 0 && UNITS[u].end <= UNITS[u].start) { u--; }
    var root = u >= 0 ? UNITS[u].el : document.body, pos = u >= 0 ? UNITS[u].start : 0, node, last = null;
    var walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, null);
    while ((node = walker.nextNode())) {
      if (pos + node.data.length > offset) { return { node: node, offset: Math.max(0, offset - pos) }; }
      pos += node.data.length;
      last = node;
    }
    return last ? { node: last, offset: last.data.length } : null;
  }
  // Первое слово на экране — по точке у левого верхнего угла текста.
  function firstVisibleOffset() {
    if (!document.body || !document.caretRangeFromPoint) { return LAYOUT.anchor; }
    var x, y;
    if (LAYOUT.paged) {
      x = LAYOUT.side + 2;
      y = LAYOUT.top + 2;
    } else {
      x = Math.max(0, document.body.getBoundingClientRect().left) + 24;
      y = 4;
    }
    for (var i = 0; i < 30; i++, y += 16) {
      if (y > window.innerHeight * 0.8) { break; }
      var r = document.caretRangeFromPoint(x, y);
      if (r && r.startContainer && r.startContainer.nodeType === 3 && document.body.contains(r.startContainer)) {
        var rects = r.getClientRects(), rect = rects.length ? rects[0] : r.getBoundingClientRect();
        // Точка могла попасть на строку соседней страницы или выше экрана — такая не годится.
        if (LAYOUT.paged && (rect.left < -2 || rect.left > LAYOUT.W)) { continue; }
        return offsetOfPosition(r.startContainer, r.startOffset);
      }
    }
    return LAYOUT.anchor;
  }
  function revealOffset(offset) {
    if (offset < 0 || !document.body) { return; }
    buildUnits();
    if (LAYOUT.paged) { showPart(partOfOffset(offset)); }
    var position = positionOfOffset(offset);
    if (!position) { return; }
    var r = document.createRange();
    r.setStart(position.node, position.offset);
    r.setEnd(position.node, Math.min(position.node.data.length, position.offset + 1));
    var rects = r.getClientRects();
    revealRect(rects.length ? rects[0] : r.getBoundingClientRect(), false);
  }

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
  // Доля пройденного в главе: в страницах — по страницам части и её месту в тексте главы.
  function fraction() {
    if (LAYOUT.paged) {
      var within = LAYOUT.pages <= 1 ? 1 : Math.min(1, Math.max(0, currentPage() / (LAYOUT.pages - 1)));
      if (PARTS.length <= 1 || TOTAL <= 0) { return within; }
      var p = PARTS[LAYOUT.part];
      return Math.min(1, Math.max(0, (p.start + (p.end - p.start) * within) / TOTAL));
    }
    var max = maxScroll();
    return max <= 4 ? 1 : Math.min(1, Math.max(0, window.scrollY / max));
  }
  // Номер страницы во всей главе: страницы пройденных частей известны, остальных — по длине текста.
  function pageInfo() {
    if (!LAYOUT.paged) { return { page: 0, pages: 0 }; }
    if (PARTS.length <= 1) { return { page: currentPage(), pages: LAYOUT.pages }; }
    var knownPages = 0, knownText = 0, k;
    for (k in PART_PAGES) { knownPages += PART_PAGES[k]; knownText += PARTS[k].end - PARTS[k].start; }
    var perChar = knownText > 0 ? knownPages / knownText : 0, before = 0, total = 0;
    for (k = 0; k < PARTS.length; k++) {
      var pages = PART_PAGES[k] !== undefined ? PART_PAGES[k] : Math.max(1, Math.round((PARTS[k].end - PARTS[k].start) * perChar));
      if (k < LAYOUT.part) { before += pages; }
      total += pages;
    }
    return { page: before + currentPage(), pages: Math.max(total, before + LAYOUT.pages) };
  }
  window.lifeosReport = function () {
    if (!resizing) {
      if (LAYOUT.kept && LAYOUT.kept === placeKey()) {
        // место не менялось после перестройки — опора прежняя
      } else {
        LAYOUT.kept = null;
        LAYOUT.anchor = firstVisibleOffset();
      }
    }
    var info = pageInfo();
    post({ type: 'scroll', fraction: fraction(), page: info.page, pages: info.pages, width: LAYOUT.W });
  };
  window.lifeosScrollTo = function (f) {
    f = Math.min(1, Math.max(0, f));
    lastFraction = f;
    if (LAYOUT.paged) {
      buildUnits();
      if (PARTS.length > 1 && TOTAL > 0) {
        var target = f * TOTAL, k = f >= 1 ? PARTS.length - 1 : partOfOffset(target), p = PARTS[k];
        showPart(k);
        var within = p.end > p.start ? Math.min(1, Math.max(0, (target - p.start) / (p.end - p.start))) : 0;
        goPage(Math.round(within * (LAYOUT.pages - 1)), 0);
      } else {
        goPage(Math.round(f * (LAYOUT.pages - 1)), 0);
      }
      return;
    }
    window.scrollTo(0, Math.max(0, maxScroll()) * f);
  };
  window.lifeosScrollToHighlight = function (id) {
    revealElement(document.querySelector('[data-hid="' + id + '"]'), true);
  };
  window.lifeosScrollToAnchor = function (id) {
    revealElement(document.getElementById(id) || document.getElementsByName(id)[0], false);
  };
  window.lifeosGoPage = function (page) { goPage(page, 0); window.lifeosReport(); };

  // При повороте экрана или смене высоты раскладка пересчитывается, а место чтения восстанавливается
  // по первому слову на экране (доля прокрутки после смены раскладки указывает на другой текст).
  var lastFraction = 0, resizing = false, resizeTimer = null, resizeAnchor = -1;
  window.addEventListener('resize', function () {
    if (!resizing) { resizeAnchor = LAYOUT.anchor; }
    resizing = true;
    PACE.line = null;
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(resized, 200);
  });
  function resized() {
    resizing = false;
    var W = document.documentElement.clientWidth || window.innerWidth, H = window.innerHeight;
    // В ленте смена высоты (панель снизу) текст не переносит заново — место чтения не трогается.
    if (W === LAYOUT.W && (!LAYOUT.paged || Math.abs(H - LAYOUT.H) < 2)) {
      LAYOUT.H = LAYOUT.paged ? LAYOUT.H : H;
      LAYOUT.deferred = false;
      window.lifeosReport();
      return;
    }
    // Пока выделен текст, страницы не перестраиваются: иначе выделение уехало бы на другую страницу.
    var s = window.getSelection();
    if (LAYOUT.paged && W === LAYOUT.W && s && !s.isCollapsed) { LAYOUT.deferred = true; return; }
    LAYOUT.deferred = false;
    var target = (PACE.running && PACE.words && PACE.idx >= 0 && PACE.idx < PACE.words.length)
      ? PACE.words[PACE.idx].offset : resizeAnchor;
    relayout(target);
    if (target < 0) { window.lifeosScrollTo(lastFraction); }
    window.lifeosReport();
  }

  var scrollTimer = null, endTimer = null;
  window.addEventListener('scroll', function () {
    if (!resizing) { lastFraction = fraction(); }
    clearTimeout(endTimer);
    endTimer = setTimeout(scrollEnded, 160);
    if (scrollTimer) { return; }
    scrollTimer = setTimeout(function () { scrollTimer = null; window.lifeosReport(); }, 250);
  }, { passive: true });
  // Страница могла остановиться не ровно (прерванное перелистывание) — выравнивается по ближайшей.
  function scrollEnded() {
    if (!LAYOUT.paged || LAYOUT.touching || resizing || LAYOUT.animTarget >= 0) { return; }
    var x = currentPage() * LAYOUT.W;
    if (Math.abs(window.scrollX - x) > 1 || window.scrollY !== 0) { window.scrollTo(x, 0); }
    window.lifeosReport();
  }

  // ----- Жесты в режиме страниц. Свайп по горизонтали тянет страницу за пальцем; отпустили —
  // соседняя страница, если палец прошёл пятую часть ширины или движение было быстрым, иначе — назад.
  // Касание левой трети — назад, правой — вперёд. Ссылки, выделения и сохранённые подсветки
  // обрабатываются как обычно; пока выделен текст, жесты не листают.
  var gesture = null;
  function inside(el, name) {
    while (el && el !== document.body && el.nodeType === 1) {
      if (el.localName === name) { return el; }
      el = el.parentNode;
    }
    return null;
  }
  function inHighlight(el) {
    while (el && el !== document.body) {
      if (el.getAttribute && el.getAttribute('data-hid')) { return true; }
      el = el.parentNode;
    }
    return false;
  }
  function selectionActive() {
    var s = window.getSelection();
    return !!(s && !s.isCollapsed);
  }
  document.addEventListener('touchstart', function (e) {
    LAYOUT.touching = true;
    LAYOUT.hadSelection = selectionActive();
    if (!e.touches || e.touches.length !== 1) { gesture = null; return; }
    var t = e.touches[0], now = Date.now();
    gesture = { x: t.clientX, y: t.clientY, time: now, target: e.target, mode: null,
                sx: window.scrollX, page: currentPage(), lastX: t.clientX, lastT: now, vx: 0 };
    if (LAYOUT.paged && LAYOUT.animTarget >= 0) {
      // Палец остановил перелистывание: страница — та, куда листали.
      cancelAnimationFrame(LAYOUT.anim);
      gesture.page = Math.round(LAYOUT.animTarget / LAYOUT.W);
      gesture.resume = true;
      LAYOUT.animTarget = -1;
    }
  }, { passive: true, capture: true });
  document.addEventListener('touchmove', function (e) {
    var g = gesture;
    if (!g || !e.touches || e.touches.length !== 1) { return; }
    var t = e.touches[0], dx = t.clientX - g.x, dy = t.clientY - g.y, now = Date.now();
    if (!g.mode) {
      if (Math.abs(dx) > 10 && Math.abs(dx) > Math.abs(dy) * 1.2) { g.mode = 'swipe'; }
      else if (Math.abs(dy) > 10 || Math.abs(dx) > 10) { g.mode = 'other'; }
    }
    if (g.mode !== 'swipe' || !LAYOUT.paged || LAYOUT.hadSelection) { return; }
    if (selectionActive()) { g.mode = 'other'; return; }
    var max = (LAYOUT.pages - 1) * LAYOUT.W, x = g.page * LAYOUT.W - dx;
    // За первой и последней страницей части страница тянется с сопротивлением.
    if (x < 0) { x *= 0.3; } else if (x > max) { x = max + (x - max) * 0.3; }
    window.scrollTo(x, 0);
    var dt = now - g.lastT;
    if (dt > 0) { g.vx = 0.7 * ((t.clientX - g.lastX) / dt) + 0.3 * g.vx; }
    g.lastX = t.clientX;
    g.lastT = now;
  }, { passive: true, capture: true });
  function touchEnded(e) {
    if (e.touches && e.touches.length) { return; }
    LAYOUT.touching = false;
    var g = gesture;
    gesture = null;
    if (g && g.mode === 'swipe' && LAYOUT.paged && !LAYOUT.hadSelection) {
      var last = (e.changedTouches && e.changedTouches[0]) ? e.changedTouches[0].clientX : g.lastX;
      var dx = last - g.x, idle = Date.now() - g.lastT > 120, vx = idle ? 0 : g.vx;
      var target = g.page;
      if (e.type === 'touchend') {
        if (dx < -LAYOUT.W * 0.2 || vx < -0.35) { target = g.page + 1; } else if (dx > LAYOUT.W * 0.2 || vx > 0.35) { target = g.page - 1; }
      }
      turnTo(target, true);
      return;
    }
    clearTimeout(endTimer);
    endTimer = setTimeout(scrollEnded, 160);
    if (g && g.resume && LAYOUT.paged) { goPage(g.page, 160); }
    if (e.type !== 'touchend' || !g || g.mode || !LAYOUT.paged || LAYOUT.hadSelection) { return; }
    if (Date.now() - g.time > 350) { return; }
    if (inside(g.target, 'a') || inHighlight(g.target) || selectionActive()) { return; }
    var w = window.innerWidth;
    if (g.x < w * 0.3) { turnTo(g.page - 1, true); } else if (g.x > w * 0.7) { turnTo(g.page + 1, true); }
  }
  document.addEventListener('touchend', touchEnded, { passive: true, capture: true });
  document.addEventListener('touchcancel', touchEnded, { passive: true, capture: true });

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
    selectionTimer = setTimeout(function () {
      var info = selectionInfo();
      post({ type: 'selection', info: info });
      // Выделение снято — отложенная перестройка страниц (высота экрана менялась под панелью).
      // Проверка — чуть позже: панель выделения ещё уезжает, и высота экрана возвращается к прежней.
      if (!info && LAYOUT.deferred) { clearTimeout(resizeTimer); resizeTimer = setTimeout(resized, 450); }
    }, 200);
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
      var cjk = (text.match(/[㐀-鿿]/g) || []).length;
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
  // текст плавно уезжает вверх на одну строку (в режиме страниц — перелистывается страница).
  // DOM книги не меняется (CSS Custom Highlight API и отдельный слой поверх текста),
  // поэтому смещения сохранённых выделений остаются верными.
  var paceStyle = document.createElement('style');
  head.appendChild(paceStyle);
  var paceMarkStyle = document.createElement('style');
  head.appendChild(paceMarkStyle);
  var CJK = '㐀-鿿豈-﫿぀-ヿ';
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
        var p = n.parentNode ? String(n.parentNode.nodeName).toUpperCase() : '';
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
  // Прямоугольник слова — его первая часть: слово с переносом лежит на двух строках (или страницах).
  function paceRect(i) {
    var rects = paceRange(PACE.words[i]).getClientRects();
    for (var k = 0; k < rects.length; k++) {
      if (rects[k].width > 0 && rects[k].height > 0) { return rects[k]; }
    }
    return null;
  }
  // Колонка, в которой лежит слово (в ленте всегда 0): строка не может переходить в соседнюю колонку.
  function columnOf(rect) {
    return LAYOUT.paged ? Math.floor((rect.left + rect.width / 2 + window.scrollX) / (LAYOUT.W / LAYOUT.cols)) : 0;
  }
  function sameLine(a, b) {
    return a && b && Math.abs((a.top + a.bottom) / 2 - (b.top + b.bottom) / 2) < Math.min(a.height, b.height) * 0.6;
  }
  // Слово на экране или после него (в ленте — ниже верха экрана, в страницах — на текущей странице или дальше).
  function atOrAfterScreen(rect) { return LAYOUT.paged ? rect.right > 2 : rect.bottom > 8; }
  function onScreen(rect) {
    return LAYOUT.paged ? (rect.right > 0 && rect.left < LAYOUT.W) : (rect.bottom > 0 && rect.top < window.innerHeight);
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
    var column = columnOf(rect);
    for (k = i - 1; k >= 0 && k > i - 80; k--) {
      var rk = paceRect(k);
      if (!rk) { continue; }
      if (!sameLine(rk, rect) || columnOf(rk) !== column) { break; }
      first = k; left = Math.min(left, rk.left); top = Math.min(top, rk.top); bottom = Math.max(bottom, rk.bottom);
    }
    for (k = i + 1; k < words.length && k < i + 80; k++) {
      var rn = paceRect(k);
      if (!rn) { continue; }
      if (!sameLine(rn, rect) || columnOf(rn) !== column) { break; }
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
    if (LAYOUT.paged) {
      // Строка на следующей странице — страница перелистывается.
      var page = pageOfX(line.left);
      if (page !== currentPage() || LAYOUT.animTarget >= 0) { goPage(page, 320); }
    } else {
      // Строка встаёт на постоянный уровень экрана; сдвиг — обычно ровно на одну строку.
      paceScrollTo(line.top - window.innerHeight * PACE_ANCHOR, 380);
    }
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
    while (PACE.idx < words.length) {
      // Слово в другой части главы — она показывается, подсветка идёт дальше.
      if (LAYOUT.paged && PARTS.length > 1) {
        var part = partOfOffset(words[PACE.idx].offset);
        if (part !== LAYOUT.part) { showPart(part); goPage(0, 0); }
      }
      if ((rect = paceRect(PACE.idx))) { break; }
      PACE.idx++;
    }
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

  // Первое слово, видимое на экране (слова идут по порядку — бинарный поиск).
  function paceFirstVisible() {
    var words = PACE.words, lo = 0, hi = words.length - 1, ans = words.length;
    if (LAYOUT.paged && PARTS.length > 1) {
      // Слова других частей скрыты — поиск только среди слов показанной части.
      var p = PARTS[LAYOUT.part];
      lo = paceIndexAt(p.start);
      hi = p.end >= TOTAL ? words.length - 1 : paceIndexAt(p.end) - 1;
      ans = Math.min(words.length, hi + 1);
    }
    while (lo <= hi) {
      var mid = (lo + hi) >> 1, j = mid, rect = null;
      while (j <= hi && !(rect = paceRect(j))) { j++; }
      if (!rect) { hi = mid - 1; continue; }
      if (atOrAfterScreen(rect)) { ans = j; hi = mid - 1; } else { lo = j + 1; }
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
    if (LAYOUT.paged && PARTS.length > 1 && partOfOffset(PACE.mark) !== LAYOUT.part) { paceHideMark(); return null; }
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
    if (LAYOUT.paged && PACE.mark >= 0) { buildUnits(); showPart(partOfOffset(PACE.mark)); }
    var line = paceShowMark();
    if (!line) { return; }
    if (LAYOUT.paged) { goPage(pageOfX(line.left), 0); }
    else { window.scrollTo(0, Math.max(0, line.top - window.innerHeight * PACE_ANCHOR)); }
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
      if (!rect || !onScreen(rect)) { PACE.idx = paceFirstVisible(); PACE.line = null; }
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
  // Для автоматических проверок: текущее слово и строка, раскладка страниц.
  window.lifeosPaceDebug = function () {
    var w = (PACE.words && PACE.idx >= 0 && PACE.idx < PACE.words.length) ? PACE.words[PACE.idx] : null;
    return { word: w ? w.text : null, idx: PACE.idx, running: PACE.running,
             line: PACE.line ? { first: PACE.line.first, last: PACE.line.last, top: PACE.line.top, left: PACE.line.left } : null };
  };
  window.lifeosLayoutDebug = function () {
    var info = pageInfo();
    return { paged: LAYOUT.paged, W: LAYOUT.W, H: LAYOUT.H, cols: LAYOUT.cols, pages: LAYOUT.pages, page: currentPage(),
             part: LAYOUT.part, parts: PARTS.length, globalPage: info.page, globalPages: info.pages, total: TOTAL,
             scrollX: window.scrollX, scrollY: window.scrollY, anchor: LAYOUT.anchor, fraction: fraction(),
             scrollWidth: document.documentElement.scrollWidth, scrollHeight: document.documentElement.scrollHeight };
  };
  // Касание экрана во время чтения ставит подсветку на паузу (пользователь листает или выделяет).
  document.addEventListener('touchstart', function () {
    if (PACE.running) { window.lifeosPacePause(); }
  }, { passive: true });

  // Сноска: текст примечания показывается поверх страницы, без перехода в конец книги.
  function noteText(a) {
    var direct = a.getAttribute('data-note');
    if (direct) { return direct; }
    var href = a.getAttribute('href') || '';
    if (href.charAt(0) !== '#' || href.length < 2) { return null; }
    var label = (a.textContent || '').trim();
    var type = a.getAttribute('epub:type') || '';
    var looksLikeNote = type.indexOf('noteref') >= 0 || /^[\[(]?[*\d]{1,4}[\])]?$/.test(label) ||
      (a.parentNode && String(a.parentNode.nodeName).toUpperCase() === 'SUP');
    if (!looksLikeNote) { return null; }
    var id = href.slice(1);
    try { id = decodeURIComponent(id); } catch (e) {}
    var target = document.getElementById(id);
    if (!target) { return null; }
    var el = target;
    while (el && el !== document.body && !/^(LI|P|ASIDE|DIV|SECTION|DD|TD)$/.test(String(el.nodeName).toUpperCase())) { el = el.parentNode; }
    if (!el || el === document.body) { el = target; }
    // Ссылка на раздел с заголовком — это переход по оглавлению, а не сноска.
    if (el.querySelector && el.querySelector('h1,h2,h3,h4,h5,h6')) { return null; }
    var text = el.textContent || '';
    text = text.replace(/\s+/g, ' ').replace(/^[\s↑^]+/, '').trim();
    return (text && text.length <= 4000) ? text : null;
  }

  document.addEventListener('click', function (e) {
    var el = e.target;
    while (el && el !== document.body) {
      if (el.getAttribute && el.getAttribute('data-hid')) {
        post({ type: 'tap', id: el.getAttribute('data-hid') });
        return;
      }
      el = el.parentNode;
    }
    var a = inside(e.target, 'a');
    if (a) {
      var note = noteText(a);
      if (note) {
        e.preventDefault();
        post({ type: 'note', label: (a.textContent || '').trim(), text: note });
      }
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

/// Настройки чтения: цвет фона, размер шрифта и вид листания.
struct ReaderSettingsSheet: View {
    @Binding var themeSetting: String
    @Binding var fontScale: Int
    /// Листание страницами или лентой (только для текстовой читалки).
    var paged: Binding<Bool>?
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
                if let paged {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Листание").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        Picker("Листание", selection: paged) {
                            Text("Страницы").tag(true)
                            Text("Лента").tag(false)
                        }
                        .pickerStyle(.segmented)
                        Text(paged.wrappedValue
                             ? "Как в бумажной книге: свайп или касание края экрана — следующая страница, в конце главы — следующая глава."
                             : "Глава прокручивается сверху вниз одной длинной страницей.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
        .presentationDetents([.height(paged == nil ? 500 : 620), .large])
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

/// Сноска, открытая из текста: показывается поверх страницы.
struct Footnote: Identifiable {
    let id = UUID()
    let label: String
    let text: String
}

struct FootnoteSheet: View {
    let note: Footnote
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(note.text)
                    .font(.body)
                    .fontDesign(.serif)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .navigationTitle(note.label.isEmpty ? "Примечание" : "Примечание \(note.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
        .presentationDetents([.fraction(0.4), .large])
    }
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

/// Управляет показом EPUB: одна глава — один документ WKWebView, который листается страницами
/// (колонки CSS во всю ширину экрана; жесты и перелистывание ведёт скрипт, длинная глава делится
/// на части) или прокручивается лентой. Позиция хранится как номер главы и доля пройденного в ней,
/// выделения — как смещения в тексте главы.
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
    /// Листание страницами (true) или лентой; страница главы и их число.
    private(set) var paged = true
    var page = 0
    var pageCount = 1
    /// Открытая сноска.
    var footnote: Footnote?
    @ObservationIgnored private var defaultInsetBehavior = UIScrollView.ContentInsetAdjustmentBehavior.automatic
    @ObservationIgnored private var defaultBounceVertical = false
    /// Нижнее поле страницы: на нём стоят кнопки ведущей подсветки, текст под ними не прячется.
    static let pageBottomInset = 68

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
        defaultInsetBehavior = webView.scrollView.contentInsetAdjustmentBehavior
        defaultBounceVertical = webView.scrollView.alwaysBounceVertical
        bridge.owner = self
    }

    func configure(root: URL, manifest: EPUBManifest, theme: ReaderTheme, fontScale: Int, paged: Bool) {
        self.root = root.resolvingSymlinksInPath()
        self.manifest = manifest
        self.theme = theme
        self.fontScale = fontScale
        self.paged = paged
        applyBackground()
        applyScrollStyle()
        isConfigured = true
    }

    /// Прокрутка WebView под вид листания. В страницах собственная прокрутка выключена: страницу
    /// за пальцем ведёт скрипт, поэтому вертикальный свайп или инерция не уводят с места.
    private func applyScrollStyle() {
        let scroll = webView.scrollView
        scroll.isPagingEnabled = false
        scroll.isScrollEnabled = !paged
        scroll.bounces = !paged
        scroll.contentInsetAdjustmentBehavior = paged ? .never : defaultInsetBehavior
        scroll.alwaysBounceHorizontal = false
        scroll.alwaysBounceVertical = paged ? false : defaultBounceVertical
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = !paged
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 1
    }

    func setPaged(_ on: Bool) {
        guard on != paged else { return }
        paged = on
        applyScrollStyle()
        if !on {
            page = 0
            pageCount = 1
        }
        run("lifeosSetLayout(\(on), \(Self.pageBottomInset)); lifeosReport();")
    }

    /// Край главы в режиме страниц (свайп или касание за последней/первой страницей): соседняя глава,
    /// назад — с её последней страницы.
    private func crossEdge(_ delta: Int) {
        guard paged, !isLoading else { return }
        if delta > 0, spineIndex < chapterCount - 1 {
            open(spineIndex + 1)
        } else if delta < 0, spineIndex > 0 {
            open(spineIndex - 1, then: .fraction(1))
        }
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
        // Смена размера шрифта меняет раскладку — место чтения скрипт восстанавливает сам,
        // по первому слову на экране.
        run("lifeosSetTheme(\(theme.scriptArguments), \(fontScale)); \(paceStyleScript)\(markScript) lifeosReport();")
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
        applyScrollStyle()
        var script = "lifeosSetLayout(\(paged), \(Self.pageBottomInset));"
        script += "lifeosSetTheme(\(theme.scriptArguments), \(fontScale));"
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
            let pages = max((body["pages"] as? NSNumber)?.intValue ?? 0, 1)
            let current = min(max((body["page"] as? NSNumber)?.intValue ?? 0, 0), pages - 1)
            if pageCount != pages { pageCount = pages }
            if page != current { page = current }
        case "edge":
            crossEdge((body["delta"] as? NSNumber)?.intValue ?? 0)
        case "note":
            if let text = body["text"] as? String, !text.isEmpty {
                footnote = Footnote(label: body["label"] as? String ?? "", text: text)
            }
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
    /// Листание страницами (по умолчанию) или лентой.
    @AppStorage("readerPaged") private var paged = true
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
        // В страницах закладка относится ровно к своей странице.
        let pages = controller.paged ? controller.pageCount : 0
        let tolerance = pages > 1 ? min(0.02, 0.5 / Double(pages - 1)) : 0.02
        return book.bookmarkList.first { $0.spineIndex == controller.spineIndex && abs($0.scroll - controller.fraction) < tolerance }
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
                    // В страницах кнопки стоят в ряд на нижнем поле, чтобы не закрывать текст.
                    PaceResumeButtons(word: mark.word, onResume: { controller.paceResume() },
                                      onStartHere: { controller.paceStart() }, onClear: clearMark,
                                      horizontal: controller.paged)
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
                ReaderSettingsSheet(themeSetting: $themeSetting, fontScale: $fontScale, paged: $paged)
            }
            .sheet(item: $controller.footnote) { FootnoteSheet(note: $0) }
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
            .onChange(of: paged) { _, on in controller.setPaged(on) }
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
                Text(positionText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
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

    /// Где читатель: страница главы (в режиме страниц), раздел и честно прочитанная доля книги.
    private var positionText: String {
        let percent = Int((honestProgress * 100).rounded())
        let section = controller.chapterCount > 1 ? " · раздел \(controller.spineIndex + 1) из \(controller.chapterCount)" : ""
        if controller.paged {
            return "Стр. \(controller.page + 1) из \(controller.pageCount)\(section) · \(percent)%"
        }
        return "Раздел \(controller.spineIndex + 1) из \(controller.chapterCount) · прочитано \(percent)%"
    }

    private func start() {
        guard !controller.isConfigured else { return }
        controller.configure(root: book.contentURL, manifest: manifest, theme: theme, fontScale: fontScale, paged: paged)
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
        tracker.configure(book: book, units: ReadingUnits.epub(manifest, chapters: book.format != .pdf), sizes: manifest.sizes)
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
