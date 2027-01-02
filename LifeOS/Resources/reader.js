// Скрипт читалки, внедряется в каждую главу: оформление и раскладка (лента или страницы), отслеживание позиции
// и выделения, подсветки по смещениям в тексте главы, ведущая подсветка, сноски. Вызывает его `EPUBReaderController`.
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
