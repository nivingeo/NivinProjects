/* Bridge between the PSO Timesheet app and PSOhub's own web page.
 * Reads the timesheet week grid and types hours into it, exactly as a person
 * would. It never presses a submit or approval button. */
(function () {
  /* The bridge's version. The check below and window.__pso.v both use it, so
     they can never disagree. When they did (1.9.14), every call from the app
     installed the bridge again, which threw away the running job, and the app
     got an empty answer. */
  var VERSION = 14;
  /* Watches PSOhub's own requests to its server. It counts them, so the app can
     tell when a list has finished loading, and keeps the last few list answers
     in this page's memory only, so the app can learn how PSOhub asks for a list
     and ask for the rest itself. Nothing is sent anywhere else, and sign-in
     requests are never kept. Installed once per page. */
  if (!window.__psoNet) {
    var NET = window.__psoNet = { live: {}, n: 0, starts: 0, last: Date.now(), log: [] };
    var SECRET = /login|logout|auth|token|password|session|sign/i;
    var begin = function () { var id = ++NET.n; NET.live[id] = Date.now(); NET.starts++; NET.last = Date.now(); return id; };
    var end = function (id) { if (NET.live[id]) { delete NET.live[id]; NET.last = Date.now(); } };
    var keep = function (rec) {
      if (!rec || SECRET.test(rec.url) || !rec.text || rec.text.length > 2000000) return;
      var c = rec.text.charAt(0);
      if (c !== '{' && c !== '[') return;
      NET.log.push(rec);
      if (NET.log.length > 40) NET.log.shift();
    };
    var abs = function (u) { try { return new URL(String(u), location.href).href; } catch (e) { return String(u); } };
    try {
      var XP = XMLHttpRequest.prototype, xopen = XP.open, xsend = XP.send, xhead = XP.setRequestHeader;
      XP.open = function (m, u) { this.__psoRec = { method: String(m || 'GET').toUpperCase(), url: abs(u), headers: {} }; return xopen.apply(this, arguments); };
      XP.setRequestHeader = function (k, v) { if (this.__psoRec) this.__psoRec.headers[k] = v; return xhead.apply(this, arguments); };
      XP.send = function (body) {
        var id = begin(), x = this, rec = x.__psoRec;
        if (rec && !x.__psoOwn) { rec.body = typeof body === 'string' ? body : null; rec.t0 = Date.now(); rec.cred = !!x.withCredentials; }
        var fin = function () {
          end(id);
          if (rec && !x.__psoOwn && x.status >= 200 && x.status < 300) {
            try {
              rec.t1 = Date.now(); rec.status = x.status;
              rec.text = (!x.responseType || x.responseType === 'text') ? x.responseText :
                (x.responseType === 'json' ? JSON.stringify(x.response) : '');
              keep(rec);
            } catch (e) {}
          }
        };
        x.addEventListener('loadend', fin);
        try { return xsend.apply(this, arguments); } catch (e) { fin(); throw e; }
      };
    } catch (e) {}
    try {
      if (window.fetch) {
        var f0 = window.fetch;
        window.fetch = function (input, init) {
          var id = begin();
          var rec = null;
          try {
            var req = input && typeof input === 'object' && input.url ? input : null;
            var hs = {};
            var h = (init && init.headers) || (req && req.headers);
            if (h && typeof h.forEach === 'function' && !Array.isArray(h)) h.forEach(function (v, k) { hs[k] = v; });
            else if (Array.isArray(h)) h.forEach(function (kv) { hs[kv[0]] = kv[1]; });
            else if (h) for (var k in h) hs[k] = h[k];
            rec = { method: String((init && init.method) || (req && req.method) || 'GET').toUpperCase(),
              url: abs(req ? req.url : input), headers: hs,
              body: init && typeof init.body === 'string' ? init.body : null,
              cred: !!(init && init.credentials === 'include'), fetch: true, t0: Date.now() };
          } catch (e) { rec = null; }
          try {
            var p = f0.apply(this, arguments);
            p.then(function (res) {
              end(id);
              if (rec && res && res.ok && !(init && init.__psoOwn)) {
                res.clone().text().then(function (t) { rec.t1 = Date.now(); rec.status = res.status; rec.text = t; keep(rec); }, function () {});
              }
            }, function () { end(id); });
            return p;
          } catch (e) { end(id); throw e; }
        };
      }
    } catch (e) {}
  }
  if (window.__pso && window.__pso.v === VERSION) return;

  var T = function (s) { return (s || '').replace(/\s+/g, ' ').trim(); };
  var MONTHS = ['january', 'february', 'march', 'april', 'may', 'june', 'july',
    'august', 'september', 'october', 'november', 'december'];
  var DAYS = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  function visible(el) {
    return !!(el && (el.offsetWidth || el.offsetHeight || el.getClientRects().length));
  }
  function textOf(el) { return T(el.innerText != null ? el.innerText : el.textContent); }
  /* Deepest visible elements whose whole text matches re. */
  function byText(selector, re) {
    var all = Array.prototype.slice.call(document.querySelectorAll(selector));
    var hits = all.filter(function (e) { return visible(e) && re.test(textOf(e)); });
    return hits.filter(function (e) {
      return !hits.some(function (o) { return o !== e && e.contains(o); });
    });
  }
  function clickEl(el) {
    try { el.scrollIntoView({ block: 'center' }); } catch (e) {}
    ['pointerdown', 'mousedown', 'pointerup', 'mouseup'].forEach(function (t) {
      el.dispatchEvent(new MouseEvent(t, { bubbles: true, cancelable: true, view: window }));
    });
    el.click();
  }
  /* Set a value on a React-controlled input so the page notices it. */
  function setNative(input, value) {
    var proto = input instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype
      : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, 'value').set.call(input, value);
    input.dispatchEvent(new Event('input', { bubbles: true }));
    input.dispatchEvent(new Event('change', { bubbles: true }));
  }
  function button(re) {
    var b = byText('button,[role=button],a', re);
    return b.length ? b[0] : null;
  }

  function weekLabel() {
    var e = byText('div,span,p,small', /^\d{1,2}\s*-\s*\d{1,2}\s+[A-Za-z]+\s+\d{4}$/);
    return e.length ? textOf(e[0]) : '';
  }
  function weekTitle() {
    var e = byText('div,span,p,h1,h2,h3,h4', /^Week \d+$/);
    return e.length ? textOf(e[0]) : '';
  }
  /* Monday of the week shown, as yyyy-mm-dd, from e.g. "30 - 4 December 2026". */
  function weekMonday(label) {
    var m = /(\d{1,2})\s*-\s*(\d{1,2})\s+([A-Za-z]+)\s+(\d{4})/.exec(label || '');
    if (!m) return null;
    var mi = MONTHS.indexOf(m[3].toLowerCase());
    if (mi < 0) return null;
    var end = new Date(Date.UTC(+m[4], mi, +m[2]));
    var dow = (end.getUTCDay() + 6) % 7; // Monday = 0
    end.setUTCDate(end.getUTCDate() - dow);
    return end;
  }

  function rows() {
    return Array.prototype.slice.call(document.querySelectorAll('[role="row"]')).filter(function (r) {
      return r.querySelectorAll('[role="gridcell"]').length >= 6 && r.querySelector('input');
    });
  }
  function cellsOf(r) {
    var all = Array.prototype.slice.call(r.querySelectorAll('[role="gridcell"]'));
    return all.filter(function (c) { return c.parentElement.closest('[role="gridcell"]') === null; });
  }
  function dayCells(r) {
    var c = cellsOf(r);
    // task, role, total, one cell per day, then the delete button.
    var withInput = c.slice(3).filter(function (x) { return x.querySelector('input'); });
    return withInput;
  }
  /* PSOhub's own delete button at the end of a line, or null. */
  function deleteButton(r) {
    var re = /delete|remove|trash|\bbin\b/i;
    var bs = Array.prototype.slice.call(r.querySelectorAll('button,[role=button]'));
    var named = bs.filter(function (b) {
      var bits = [b.getAttribute('aria-label'), b.getAttribute('title'), b.getAttribute('data-testid'),
        typeof b.className === 'string' ? b.className : (b.className && b.className.baseVal)];
      Array.prototype.forEach.call(b.querySelectorAll('svg,use,i,span,img'), function (x) {
        bits.push(x.getAttribute('data-testid'), x.getAttribute('class'), x.getAttribute('href'), x.getAttribute('xlink:href'), x.getAttribute('alt'));
      });
      return re.test(bits.filter(Boolean).join(' ')) || re.test(textOf(b));
    });
    if (named.length) return named[named.length - 1];
    var c = cellsOf(r), last = c[c.length - 1];
    if (last && c.length > 3 && !last.querySelector('input')) return last.querySelector('button,[role=button]');
    return null;
  }
  function buttonOff(b) { return !b || b.disabled || b.getAttribute('aria-disabled') === 'true'; }
  /* A line PSOhub has approved, invoiced or locked: a day with hours that can't be changed, or a status that says so. */
  function lineApproved(r, days) {
    if (days.some(function (d) { return d.locked && (parseHoursJs(d.value) || 0) > 0; })) return true;
    var c = cellsOf(r);
    return c.slice(2).some(function (x) { return !x.querySelector('input') && /\b(approved|invoiced)\b/i.test(textOf(x)); });
  }
  function parseHoursJs(v) {
    v = String(v || '').trim().replace(',', '.');
    var m = /^(\d+):(\d{1,2})$/.exec(v);
    if (m) return parseInt(m[1], 10) + parseInt(m[2], 10) / 60;
    var n = parseFloat(v);
    return isNaN(n) ? 0 : n;
  }

  /* The day's description button, which PSOhub shows when the pointer is over the cell. */
  /* On a day with hours PSOhub shows the button as a small icon with no name, right after the hours box;
     on an empty day it is named "Description empty" and shows on hover. */
  function descButton(cell) {
    var bs = Array.prototype.slice.call(cell.querySelectorAll('button,[role=button]'));
    var named = bs.filter(function (b) { return /^\s*(Edit )?Description/i.test(b.getAttribute('aria-label') || b.getAttribute('title') || textOf(b)); })[0];
    if (named) return named;
    var input = cell.querySelector('input');
    var plain = bs.filter(function (b) { return !T(textOf(b)) && !/delete|remove|trash/i.test((b.getAttribute('aria-label') || '') + ' ' + (b.getAttribute('title') || '') + ' ' + (b.className || '')); });
    if (input) {
      var after = plain.filter(function (b) { return input.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING; });
      if (after.length) return after[0];
    }
    return plain[0] || null;
  }
  /* The description PSOhub has for a day, as far as its button tells: '' when empty. */
  function descOf(cell) {
    var b = descButton(cell);
    if (!b) return '';
    var t = T(b.getAttribute('aria-label') || b.getAttribute('title') || textOf(b));
    if (/^Description\s*(empty)?$/i.test(t)) return '';
    return T(t.replace(/^(Edit )?Description\s*[:\-–]?\s*/i, ''));
  }
  function groupTitle(r) {
    var li = r.closest('li,[role="listitem"]');
    if (!li || !li.firstElementChild) return '';
    var head = li.firstElementChild;
    var first = T((head.innerText || head.textContent || '').split('\n')[0]);
    return first.replace(/\s*\d+[.,]\d{2}$/, '');
  }

  function readState() {
    var label = weekLabel();
    var monday = weekMonday(label);
    var groups = [], gIndex = {};
    var maxDays = 0;
    rows().forEach(function (r, i) {
      var c = cellsOf(r);
      var days = dayCells(r).map(function (cell) {
        var inp = cell.querySelector('input');
        return { value: inp ? inp.value : '', locked: !inp || inp.disabled || inp.readOnly, desc: descOf(cell) };
      });
      maxDays = Math.max(maxDays, days.length);
      var g = groupTitle(r);
      var task = c[0] ? textOf(c[0]) : '';
      /* Absence and holiday lines belong under their own heading, not the project above them. */
      var kindM = /^(Public Holiday|Holiday|Absence)\b/i.exec(task) || /^(Public Holiday|Holiday|Absence)\b/i.exec(c[1] ? textOf(c[1]) : '');
      if (kindM && g.toLowerCase().indexOf(kindM[1].toLowerCase()) !== 0) g = kindM[1].replace(/\b\w/g, function (x) { return x.toUpperCase(); });
      /* Don't repeat the heading at the start of the task. */
      if (g && task.length > g.length + 2 && task.toLowerCase().indexOf(g.toLowerCase()) === 0) task = task.slice(g.length).replace(/^[\s\-–:|·]+/, '') || task;
      if (!(g in gIndex)) { gIndex[g] = groups.length; groups.push({ title: g, lines: [] }); }
      groups[gIndex[g]].lines.push({
        row: i,
        task: task,
        role: c[1] ? textOf(c[1]) : '',
        total: c[2] ? textOf(c[2]) : '',
        days: days,
        approved: lineApproved(r, days),
        canDelete: !buttonOff(deleteButton(r))
      });
    });
    var dayLabels = [];
    for (var d = 0; d < (maxDays || 5); d++) {
      var lbl = DAYS[d];
      if (monday) {
        var x = new Date(monday.getTime()); x.setUTCDate(x.getUTCDate() + d);
        lbl += ' ' + x.getUTCDate();
      }
      dayLabels.push(lbl);
    }
    var totalEl = byText('div,span,p', /^Total Hours$/)[0];
    var total = '';
    if (totalEl && totalEl.parentElement) total = T(textOf(totalEl.parentElement).replace(/^Total Hours/i, ''));
    var path = location.pathname;
    return {
      url: location.href,
      login: !!document.querySelector('input[type="password"]'),
      app: byText('[role=menuitem],a,button,li,span,div', /^Time & Expenses$/).length > 0,
      timesheet: path.indexOf('/timesheets/') >= 0,
      list: /\/list\/?$/.test(path),
      dialog: !!document.querySelector('[role="dialog"]'),
      noLines: byText('div,span,p', /^No lines yet$/).length > 0,
      weekTitle: weekTitle(),
      weekLabel: label,
      weekMonday: monday ? monday.toISOString().slice(0, 10) : null,
      dayLabels: dayLabels,
      total: total,
      groups: groups,
      loginError: (function () {
        var e = byText('div,span,p,small', /(invalid|incorrect|wrong|not found|failed)/i);
        return e.length ? textOf(e[0]).slice(0, 160) : '';
      })()
    };
  }


  /* ---------------------------------------------------------------
   * "Add new line": PSOhub's small menu (Project, Internal, Absence,
   * Holiday, Public Holiday) and its form of react-select lists.
   * Only the app's own confirm leads to pressing Create.
   * ------------------------------------------------------------- */
  var KINDS = ['Project', 'Internal', 'Absence', 'Holiday', 'Public Holiday'];
  function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
  /* Requests still running, leaving out long ones such as live updates. */
  function netBusy() {
    var net = window.__psoNet, now = Date.now(), n = 0;
    if (!net) return 0;
    for (var k in net.live) { if (now - net.live[k] < 8000) n++; }
    return n;
  }
  function netStarts() { return window.__psoNet ? window.__psoNet.starts : 0; }
  function netIdle(ms) { var net = window.__psoNet; return netBusy() === 0 && (!net || Date.now() - net.last >= ms); }
  /* Waits until PSOhub has no request running, for at most ms. */
  async function settleNet(ms) {
    await sleep(60);
    await waitUntil(function () { return netIdle(180); }, ms || 2500);
  }
  function within(root, selector, re) {
    var all = Array.prototype.slice.call(root.querySelectorAll(selector));
    var hits = all.filter(function (e) { return visible(e) && re.test(textOf(e)); });
    return hits.filter(function (e) {
      return !hits.some(function (o) { return o !== e && e.contains(o); });
    });
  }
  function dialogs() {
    return Array.prototype.slice.call(document.querySelectorAll('[role="dialog"]')).filter(visible);
  }
  function lineForm() {
    return dialogs().filter(function (d) { return within(d, 'button', /^Create$/).length > 0; })[0] || null;
  }
  function menuItem(kind) {
    var re = new RegExp('^' + kind + '$');
    var boxes = dialogs().filter(function (d) { return within(d, 'button', /^Create$/).length === 0; })
      .concat(Array.prototype.slice.call(document.querySelectorAll('[role="menu"],[role="listbox"],[class*="opover"]')).filter(visible));
    for (var i = 0; i < boxes.length; i++) {
      var hit = within(boxes[i], 'li,[role=listitem],[role=menuitem],[role=option],button,a,div,span', re)[0];
      if (hit) return hit;
    }
    return null;
  }
  function fieldInputs(form) {
    return Array.prototype.slice.call(form.querySelectorAll('input')).filter(function (i) {
      return i.getAttribute('role') === 'combobox' || i.getAttribute('aria-autocomplete') ||
        /select/i.test(i.id || '') || (i.closest && i.closest('[class*="ontrol"]'));
    }).filter(function (i) { return i.type !== 'hidden'; });
  }
  function fieldName(inp) {
    var n = inp.getAttribute('aria-label');
    if (n) return T(n);
    var by = inp.getAttribute('aria-labelledby');
    if (by) {
      var t = by.split(/\s+/).map(function (id) { var e = document.getElementById(id); return e ? textOf(e) : ''; }).join(' ');
      if (T(t)) return T(t).replace(/\s*\*$/, '');
    }
    if (inp.id) {
      var l = document.querySelector('label[for="' + inp.id + '"]');
      if (l) return textOf(l).replace(/\s*\*$/, '');
    }
    var box = inp.parentElement;
    for (var k = 0; k < 8 && box; k++, box = box.parentElement) {
      var lab = box.querySelector('label');
      if (lab) return textOf(lab).replace(/\s*\*$/, '');
    }
    return '';
  }
  function controlOf(inp) {
    var c = inp.parentElement;
    for (var k = 0; k < 8 && c; k++, c = c.parentElement) {
      if (/(^|[-_\s])control/i.test(c.className || '') || /ontrol/.test(c.className || '')) return c;
    }
    return inp.parentElement;
  }
  function field(form, name) {
    var want = name.toLowerCase();
    return fieldInputs(form).filter(function (i) { return fieldName(i).toLowerCase() === want; })[0] || null;
  }
  function fieldValue(inp) {
    var c = controlOf(inp);
    var v = c.querySelector('[class*="ingleValue"],[class*="ingle-value"]');
    if (v) return textOf(v);
    return inp.value || '';
  }
  function fieldDisabled(inp) {
    var c = controlOf(inp);
    return !!(inp.disabled || /disabled/i.test(c.className || '') || c.getAttribute('aria-disabled') === 'true');
  }
  /* A list's message rather than a choice: "No companies found...", "Loading...", "Type to search". */
  var NOTICE_TEXT = /^(no\b.*\b(found|options|results)|loading|searching|type to search)/i;
  function isNotice(el) {
    var c = String(el.className || '');
    return /notice|NoOptions|no-options|oadingMessage|oading-message/i.test(c) || NOTICE_TEXT.test(textOf(el));
  }
  function openOptions() {
    var opts = Array.prototype.slice.call(document.querySelectorAll('[role="option"],[class*="-option"]')).filter(visible);
    opts = opts.filter(function (o) { return !isNotice(o) && textOf(o); });
    opts = opts.filter(function (o) { return !opts.some(function (x) { return x !== o && o.contains(x); }); });
    return opts;
  }
  function loadingOptions() {
    return Array.prototype.slice.call(document.querySelectorAll('[class*="oadingMessage"],[class*="oading-message"],[class*="oadingIndicator"],[class*="oading-indicator"]')).filter(visible).length > 0;
  }
  function menuShown() {
    return Array.prototype.slice.call(document.querySelectorAll('[class*="-menu"],[class*="__menu"],[class*="sel-menu"],[role="listbox"]')).filter(visible).length > 0;
  }
  function noticeShown() {
    return Array.prototype.slice.call(document.querySelectorAll('[class*="notice"],[class*="NoOptions"],[class*="menu"] div')).filter(function (e) {
      return visible(e) && isNotice(e);
    }).length > 0;
  }
  /* The arrow at the right of a list: PSOhub opens and fills its lists from it. */
  function indicatorOf(inp) {
    var c = controlOf(inp);
    var cands = Array.prototype.slice.call(c.querySelectorAll('[class*="ndicator"],[class*="arrow"],img,svg,i'));
    cands = cands.filter(function (e) { return !e.contains(inp) && !/clear|separator/i.test(String(e.className || '')); });
    return cands.length ? cands[cands.length - 1] : null;
  }
  function press(el) {
    el.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window, button: 0 }));
    el.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true, view: window, button: 0 }));
    el.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, view: window, button: 0 }));
  }
  /* Three ways to open a list, tried in turn: the arrow, the box, the keyboard. */
  function openField(inp, way) {
    way = way || 0;
    if (way === 0) {
      var ind = indicatorOf(inp);
      if (ind) { press(ind); return; }
      way = 1;
    }
    if (way === 1) {
      controlOf(inp).dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, view: window, button: 0 }));
      return;
    }
    inp.focus();
    inp.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowDown', code: 'ArrowDown', keyCode: 40, bubbles: true }));
  }
  /* Opens a list and waits for its choices, which PSOhub loads from the server.
     Returns false if PSOhub says the list is empty. When the app can see
     PSOhub's request finish, an empty list is known at once; otherwise it
     waits the full time, since the list may still be on its way. */
  var goodWay = 0;
  async function openAndWait(name) {
    var order = [goodWay, 0, 1, 2].filter(function (w, i, a) { return a.indexOf(w) === i; });
    for (var k = 0; k < order.length; k++) {
      var way = order[k];
      var inp = field(lineForm(), name);
      if (!inp) return false;
      var s0 = netStarts(), t0 = Date.now();
      openField(inp, way);
      var res = await waitUntil(function () {
        if (openOptions().length) return 'opts';
        var el = Date.now() - t0, asked = netStarts() > s0;
        if (asked && el > 400 && netIdle(350) && !loadingOptions() && menuShown()) return 'empty';
        /* No request at all: the list was already loaded, and is empty. Trusted only
           once the app has seen PSOhub's requests, so it knows it can see them. */
        if (!asked && netStarts() > 0 && el > 2000 && netIdle(1500) && !loadingOptions() && noticeShown()) return 'empty';
        if (!asked && !menuShown() && el > 2500) return 'nothing';
        return null;
      }, k === 0 ? 9000 : 6000);
      /* The list opened but stayed empty: another way of opening won't change that. */
      if (res === null && menuShown() && noticeShown()) res = 'empty';
      if (res === 'empty') {
        /* Give React one more moment to draw a list that just arrived. */
        res = await waitUntil(function () { return openOptions().length ? 'opts' : null; }, 500) || 'empty';
      }
      if (res === 'opts') {
        goodWay = way;
        /* Let a list that is still arriving finish. */
        var n = -1;
        for (var j = 0; j < 12; j++) {
          var now = openOptions().length;
          if (now === n && netIdle(150)) break;
          n = now;
          await sleep(150);
        }
        return true;
      }
      if (res === 'empty') { goodWay = way; return false; }
      closeField(field(lineForm(), name) || inp);
      await sleep(250);
    }
    return false;
  }
  function closeField(inp) {
    var name = fieldName(inp), form = lineForm();
    if (!inp.isConnected && form && name) inp = field(form, name) || inp;
    inp.blur();
    inp.dispatchEvent(new FocusEvent('blur', { bubbles: false }));
    inp.dispatchEvent(new FocusEvent('focusout', { bubbles: true }));
  }
  function readForm() {
    var form = lineForm();
    if (!form) return { open: false, fields: [] };
    var tabs = within(form, 'button,[role=tab]', /^(Project|Internal|Absence|Holiday)$/);
    var tab = '';
    tabs.forEach(function (b) {
      if (b.getAttribute('aria-selected') === 'true' || b.getAttribute('aria-pressed') === 'true' ||
        /(active|selected|Mui-selected)/i.test(b.className || '')) tab = textOf(b);
    });
    return {
      open: true,
      tab: tab,
      fields: fieldInputs(form).map(function (i) {
        return { name: fieldName(i), value: fieldValue(i), disabled: fieldDisabled(i) };
      }).filter(function (f) { return f.name; })
    };
  }

  async function waitUntil(test, ms) {
    var end = Date.now() + ms;
    while (Date.now() < end) {
      var v = test();
      if (v) return v;
      await sleep(100);
    }
    return test();
  }
  async function ensureForm(kind) {
    if (lineForm()) return lineForm();
    var item = menuItem(kind);
    if (!item) {
      var b = button(/^\W*(Add new line|Add first line)$/i);
      if (!b) throw new Error('PSOhub shows no Add new line button on this week');
      clickEl(b);
      item = await waitUntil(function () { return menuItem(kind); }, 4000);
    }
    if (!item) throw new Error('PSOhub\'s Add new line menu has no ' + kind + ' item');
    clickEl(item);
    var f = await waitUntil(lineForm, 6000);
    if (!f) throw new Error('PSOhub\'s Add new line form did not open');
    return f;
  }
  async function ensureTab(form, tab) {
    var b = within(form, 'button,[role=tab]', new RegExp('^' + tab + '$'))[0];
    if (!b) throw new Error('No ' + tab + ' tab in the form');
    if (readForm().tab !== tab) { clickEl(b); await sleep(250); await settleNet(2000); }
  }
  async function optionsOf(name) {
    var form = lineForm();
    var inp = form && field(form, name);
    if (!inp) return null;
    if (fieldDisabled(inp)) return [];
    var ok = await openAndWait(name);
    var list = ok ? openOptions().map(textOf).filter(function (t) { return t && !NOTICE_TEXT.test(t); }) : [];
    closeField(field(lineForm(), name) || inp);
    await sleep(120);
    return list;
  }
  async function choose(name, text) {
    var form = lineForm();
    var inp = form && field(form, name);
    if (!inp) throw new Error('No ' + name + ' list in the form');
    if (fieldValue(inp) === text) return;
    inp = await waitUntil(function () {
      var i = lineForm() && field(lineForm(), name); return i && !fieldDisabled(i) ? i : null;
    }, 6000);
    if (!inp) throw new Error(name + ' stays greyed out in PSOhub');
    await openAndWait(name);
    var opt = openOptions().filter(function (o) { return textOf(o) === text; })[0];
    if (!opt) {
      var seen = openOptions().map(textOf).slice(0, 5).join(', ');
      closeField(inp);
      throw new Error(name + ' "' + text + '" is not in PSOhub\'s list' + (seen ? ' (it shows ' + seen + ')' : ''));
    }
    clickEl(opt);
    await waitUntil(function () { var i = field(lineForm() || document, name); return i && fieldValue(i) === text; }, 4000);
    await settleNet(2500);
  }
  async function cancelForm() {
    await sleep(300);
    var form = lineForm();
    if (!form) return;
    var b = within(form, 'button', /^Cancel$/)[0];
    if (b) clickEl(b);
    await waitUntil(function () { return !lineForm(); }, 4000);
  }
  function lineCount() { return rows().length; }


  /* ---------------------------------------------------------------
   * Fast lists. PSOhub fills each list from a request to its own server.
   * After the app has opened a list once, it finds that request among the
   * ones the page made, learns where the names sit in the answer, and then
   * asks PSOhub the same way for the other customers and projects, several
   * at a time. Only requests PSOhub itself made while opening a list are
   * repeated, so these are reads. If anything doesn't match, the app goes
   * back to opening the lists one by one.
   * ------------------------------------------------------------- */
  var API = window.__psoApi || (window.__psoApi = { lists: {}, els: {} });
  function walkArrays(node, path, out, depth) {
    if (depth > 6 || node == null || typeof node !== 'object') return;
    if (Array.isArray(node)) {
      if (node.length && typeof node[0] === 'object' && node[0] !== null && !Array.isArray(node[0])) out.push({ path: path, arr: node });
      return;
    }
    for (var k in node) if (node[k] && typeof node[k] === 'object') walkArrays(node[k], path.concat([k]), out, depth + 1);
  }
  function atPath(root, path) {
    var n = root;
    for (var i = 0; i < path.length && n != null; i++) n = n[path[i]];
    return n;
  }
  function prim(v) { return v != null && (typeof v === 'string' || typeof v === 'number'); }
  /* The ways an option's text may be made from an item's fields. */
  function labelMakers(el) {
    var keys = Object.keys(el).filter(function (k) { return prim(el[k]) && String(el[k]).trim(); });
    var out = keys.map(function (k) { return { keys: [k], sep: '' }; });
    if (keys.length <= 40) {
      keys.forEach(function (a) {
        keys.forEach(function (b) {
          if (a === b) return;
          [' - ', ' ', ' (', ': ', ' | '].forEach(function (sep) { out.push({ keys: [a, b], sep: sep }); });
        });
      });
    }
    return out;
  }
  function makeLabel(el, mk) {
    if (!el) return '';
    var a = el[mk.keys[0]];
    if (!prim(a)) return '';
    if (mk.keys.length === 1) return T(String(a));
    var b = el[mk.keys[1]];
    if (!prim(b)) return '';
    return T(String(a) + mk.sep + String(b) + (mk.sep === ' (' ? ')' : ''));
  }
  /* Finds the answer, among the page's requests since t, that holds these option texts. */
  function learnList(since, labels) {
    var want = {};
    labels.forEach(function (l) { want[T(l)] = 1; });
    var need = Math.max(1, Math.ceil(labels.length * 0.8));
    var best = null;
    var log = (window.__psoNet && window.__psoNet.log) || [];
    for (var i = log.length - 1; i >= 0; i--) {
      var rec = log[i];
      if (rec.t0 < since - 50 || !rec.text) continue;
      if (rec.method !== 'GET' && rec.method !== 'POST') continue;
      var json;
      try { json = JSON.parse(rec.text); } catch (e) { continue; }
      var arrays = [];
      walkArrays(json, [], arrays, 0);
      arrays.forEach(function (a) {
        var makers = labelMakers(a.arr[0]);
        makers.forEach(function (mk) {
          var hits = 0;
          for (var j = 0; j < a.arr.length; j++) if (want[makeLabel(a.arr[j], mk)]) hits++;
          if (hits >= need && (!best || hits > best.hits || (hits === best.hits && mk.keys.length < best.mk.keys.length))) {
            best = { rec: rec, path: a.path, mk: mk, hits: hits, arr: a.arr };
          }
        });
      });
      if (best) break;
    }
    return best;
  }
  /* Values of an item that could identify it in a request. */
  function idValues(el) {
    var out = [];
    for (var k in el) {
      var v = el[k];
      if (!prim(v)) continue;
      var sv = String(v);
      if (sv.length < 2 && !/id$/i.test(k)) continue;
      if (sv.length > 80) continue;
      out.push({ key: k, value: sv, pri: /^(id|uuid|guid|key)$/i.test(k) ? 3 : /id$/i.test(k) ? 2 : 1 });
    }
    return out.sort(function (a, b) { return b.pri - a.pri || b.value.length - a.value.length; });
  }
  /* Turns a learned request into a template: where each parent's id goes. */
  function template(found, parents) {
    var url = found.rec.url, body = found.rec.body || '';
    var slots = [];
    for (var i = 0; i < parents.length; i++) {
      var el = parents[i];
      if (!el) continue;
      var ids = idValues(el), hit = null;
      for (var j = 0; j < ids.length && !hit; j++) {
        var v = ids[j].value, enc = encodeURIComponent(v);
        if (url.indexOf(enc) >= 0 || (body && body.indexOf(v) >= 0)) hit = ids[j];
      }
      if (!hit) continue;
      var ph = '\u0000P' + i + '\u0000';
      url = url.split(encodeURIComponent(hit.value)).join(ph);
      if (body) body = body.split(hit.value).join(ph);
      slots.push({ level: i, key: hit.key });
    }
    return { method: found.rec.method, url: url, body: found.rec.body == null ? null : body, headers: found.rec.headers || {},
      cred: found.rec.cred, fetch: !!found.rec.fetch, path: found.path, mk: found.mk, slots: slots };
  }
  function fill(tpl, parents) {
    var url = tpl.url, body = tpl.body;
    for (var i = 0; i < tpl.slots.length; i++) {
      var sl = tpl.slots[i], el = parents[sl.level];
      if (!el || !prim(el[sl.key])) return null;
      var ph = '\u0000P' + sl.level + '\u0000', v = String(el[sl.key]);
      url = url.split(ph).join(encodeURIComponent(v));
      if (body) body = body.split(ph).join(v);
    }
    return { url: url, body: body };
  }
  /* PSOhub's lists may come a page at a time. Asks for big pages instead. */
  var PAGE_KEYS = 'limit|pageSize|page_size|size|take|per_page|perPage|max|maxResults|maxResultCount|top|\\$top|rows|count|first|length';
  function widen(tpl) {
    var q = new RegExp('([?&](?:' + PAGE_KEYS + ')=)(\\d+)', 'gi');
    var b = new RegExp('("(?:' + PAGE_KEYS + ')"\\s*:\\s*)(\\d+)', 'gi');
    function up(m, k, n) { return +n < 1000 ? k + '1000' : m; }
    var url = tpl.url.replace(q, up), body = tpl.body == null ? null : tpl.body.replace(b, up);
    if (url === tpl.url && body === tpl.body) return null;
    return Object.assign({}, tpl, { url: url, body: body, wide: true });
  }
  /* A list that wasn't widened and holds exactly a usual page size may be only its first page. */
  var PAGEISH = [10, 15, 20, 25, 30, 40, 50, 100];
  function maybeCut(tpl, n) { return !tpl.wide && PAGEISH.indexOf(n) >= 0; }
  /* Uses the wide version when it gives at least everything the normal one gave. */
  async function widest(tpl, parents, labels) {
    var w = widen(tpl);
    if (!w) return { tpl: tpl, labels: labels };
    try {
      var wl = labelsOf(await ask(w, parents), w.mk);
      if (wl.length >= labels.length && labels.every(function (x) { return wl.indexOf(x) >= 0; })) return { tpl: w, labels: wl };
    } catch (e) {}
    return { tpl: tpl, labels: labels };
  }
  /* At most two of the app's own requests run at once, a little apart, so PSOhub
     isn't flooded. When PSOhub says it's busy (429, 502, 503, 504) or a request
     times out, everything waits a few seconds and goes on one at a time. */
  var NETQ = { active: 0, max: 2, pauseUntil: 0, last: 0, busy: 0 };
  async function netSlot() {
    for (;;) {
      var now = Date.now();
      if (NETQ.active < NETQ.max && now >= NETQ.pauseUntil && now - NETQ.last >= 150) { NETQ.active++; NETQ.last = now; return; }
      if (job.stop) throw new Error('Stopped');
      await sleep(60);
    }
  }
  function slowDown(ms) {
    NETQ.max = 1; NETQ.busy++;
    NETQ.pauseUntil = Math.max(NETQ.pauseUntil, Date.now() + ms);
  }
  function busyError(e) { return e && (e.status === 429 || e.status >= 500 || /timed out|network/.test(e.message || '')); }
  /* Asks again after a wait when PSOhub doesn't answer. */
  async function askHard(tpl, parents) {
    var waits = [0, 1500, 5000, 12000];
    var last;
    for (var i = 0; i < waits.length; i++) {
      if (job.stop) break;
      if (waits[i]) await sleep(waits[i]);
      try { return await ask(tpl, parents); } catch (e) {
        last = e;
        if (/missing id/.test(e.message)) break;
        /* A plain refusal (such as 400 or 404) won't change by asking four times. */
        if (e.status && !busyError(e) && i >= 1) break;
      }
    }
    throw last || new Error('Stopped');
  }
  async function ask(tpl, parents) {
    await netSlot();
    try { return await ask1(tpl, parents); } finally { NETQ.active--; }
  }
  function ask1(tpl, parents) {
    return new Promise(function (resolve, reject) {
      var f = fill(tpl, parents);
      if (!f) { reject(new Error('missing id')); return; }
      var x = new XMLHttpRequest();
      x.__psoOwn = true;
      x.open(tpl.method, f.url);
      for (var k in tpl.headers) { try { x.setRequestHeader(k, tpl.headers[k]); } catch (e) {} }
      x.withCredentials = !!tpl.cred || tpl.fetch;
      x.timeout = 20000;
      x.onload = function () {
        if (x.status < 200 || x.status >= 300) {
          var err = new Error('PSOhub answered ' + x.status);
          err.status = x.status;
          if (busyError(err)) {
            var ra = +(x.getResponseHeader('Retry-After') || 0);
            slowDown(ra > 0 && ra < 60 ? ra * 1000 : 4000);
          }
          reject(err); return;
        }
        try {
          var arr = atPath(JSON.parse(x.responseText), tpl.path);
          if (!Array.isArray(arr)) arr = [];
          resolve(arr.filter(function (e) { return e && typeof e === 'object'; }));
        } catch (e) { reject(e); }
      };
      x.onerror = function () { slowDown(3000); reject(new Error('network error')); };
      x.ontimeout = function () { slowDown(3000); reject(new Error('timed out')); };
      x.send(f.body);
    });
  }
  function labelsOf(arr, mk) {
    var seen = {};
    return arr.map(function (e) { return makeLabel(e, mk); }).filter(function (l) {
      if (!l || seen[l]) return false; seen[l] = 1; return true;
    });
  }
  function sameSet(a, b) {
    if (a.length !== b.length) return false;
    var m = {};
    a.forEach(function (x) { m[x] = 1; });
    return b.every(function (x) { return m[x]; });
  }
  function byLabel(arr, mk, label) {
    for (var i = 0; i < arr.length; i++) if (makeLabel(arr[i], mk) === label) return arr[i];
    return null;
  }
  /* Runs fn over items, a few at a time. */
  async function pool(items, n, fn) {
    var i = 0;
    async function worker() { while (i < items.length) { var k = i++; await fn(items[k], k); } }
    var ws = [];
    for (var w = 0; w < Math.min(n, items.length); w++) ws.push(worker());
    await Promise.all(ws);
  }


  function nonblank(x) { return x && !/^[-\s]*$/.test(x); }
  function tabApi(tab) { return API.lists[tab] || (API.lists[tab] = { projArrs: {} }); }
  function custElOf(A, c) { return A.custFound ? byLabel(A.custFound.arr, A.custFound.mk, c) : null; }
  async function projectsFast(A, tab, cu) {
    if (!A.projTpl) return null;
    var cEl = A.fixed ? null : custElOf(A, cu);
    if (!A.fixed && !cEl) return null;
    var arr = await askHard(A.projTpl, [cEl]);
    if (maybeCut(A.projTpl, arr.length)) throw new Error('maybe cut');
    A.projArrs[cu] = arr;
    return labelsOf(arr, A.projTpl.mk);
  }
  async function linesFast(A, tab, cu, pl) {
    if (!A.lineTpl) return null;
    var cEl = A.fixed ? null : custElOf(A, cu);
    if (!A.fixed && !cEl) return null;
    if (!A.projArrs[cu]) await projectsFast(A, tab, cu);
    var pEl = byLabel(A.projArrs[cu] || [], A.projTpl.mk, pl);
    if (!pEl) return null;
    var larr = await askHard(A.lineTpl, [cEl, pEl]);
    if (maybeCut(A.lineTpl, larr.length)) throw new Error('maybe cut');
    return labelsOf(larr, A.lineTpl.mk);
  }
  /* Opens PSOhub's lists once to learn its requests, then reads the rest directly.
     Returns null when it can't learn them, so the caller reads list by list. */
  async function fastCatalog(tab, done, known) {
    var A = tabApi(tab);
    /* Already learned this session: skip the form entirely. */
    if (A.lineTpl && A.projTpl && (A.fixed ? A.fixedCustomers : A.custTpl)) {
      try {
        job.step = 'Reading your customers';
        var custs;
        if (A.fixed) custs = A.fixedCustomers;
        else {
          var carr = await ask(A.custTpl, []);
          custs = labelsOf(carr, A.custTpl.mk).filter(nonblank);
          A.custFound = Object.assign({}, A.custFound, { arr: carr });
        }
        if (custs.length) {
          A.projArrs = {};
          return await readAll(A, tab, custs, done, known, {});
        }
      } catch (e) { /* PSOhub changed: learn again below. */ }
      A.lineTpl = A.projTpl = A.custTpl = null;
    }
    var form = await ensureForm(tab === 'Internal' ? 'Internal' : 'Project');
    await ensureTab(form, tab);
    var cust = field(lineForm(), 'Customer');
    A.fixed = !cust || fieldDisabled(cust);
    var customers;
    job.step = 'Reading your customers';
    if (!A.fixed) {
      var t = Date.now();
      customers = (await optionsOf('Customer') || []).filter(nonblank);
      if (!customers.length) throw new Error('PSOhub\'s Customer list stayed empty');
      A.custFound = learnList(t, customers);
      if (!A.custFound) return null;
      A.custTpl = template(A.custFound, []);
      var wc = widen(A.custTpl);
      if (wc) {
        try {
          var warr = await ask(wc, []), wlab = labelsOf(warr, wc.mk).filter(nonblank);
          if (wlab.length > customers.length && customers.every(function (x) { return wlab.indexOf(x) >= 0; })) {
            A.custTpl = wc; customers = wlab; A.custFound = Object.assign({}, A.custFound, { arr: warr });
          }
        } catch (e) {}
      }
    } else { customers = [cust ? fieldValue(cust) : '']; A.fixedCustomers = customers; }
    var todo = customers.filter(function (c) { return done.indexOf(c) < 0; });
    var out = [], projectsOf = {}, skipped = [];
    if (!todo.length) { await cancelForm(); return { tab: tab, items: out, customers: customers, projectsOf: projectsOf, stopped: false, skipped: skipped, fast: true }; }

    /* Learn the project list from the first customer that has projects. */
    A.projTpl = null;
    var c0 = null, projects0 = [];
    for (var i = 0; i < todo.length && i < 3 && !A.projTpl; i++) {
      c0 = todo[i];
      job.step = 'Learning how PSOhub lists projects';
      if (!A.fixed) {
        await choose('Customer', c0);
        await waitUntil(function () { var x = field(lineForm(), 'Project'); return x && !fieldDisabled(x); }, 3000);
      }
      var t2 = Date.now();
      projects0 = (await optionsOf('Project') || []).filter(nonblank);
      projectsOf[c0] = projects0;
      if (!projects0.length) continue;
      var pf = learnList(t2, projects0);
      if (!pf) return null;
      var tp = template(pf, [A.fixed ? null : custElOf(A, c0)]);
      if (!A.fixed && !tp.slots.length && todo.length > 1) return null;
      var check = labelsOf(await ask(tp, [A.fixed ? null : custElOf(A, c0)]), tp.mk);
      if (!sameSet(check, projects0)) return null;
      A.projTpl = (await widest(tp, [A.fixed ? null : custElOf(A, c0)], check)).tpl;
    }
    if (!A.projTpl) {
      /* No customer had projects among the ones tried. */
      if (todo.length <= 3) { await cancelForm(); return { tab: tab, items: out, customers: customers, projectsOf: projectsOf, stopped: false, skipped: skipped, fast: true }; }
      return null;
    }
    await projectsFast(A, tab, c0);

    /* Learn the line ID list from a project that has lines. */
    A.lineTpl = null;
    for (var q = 0; q < projects0.length && q < 3 && !A.lineTpl; q++) {
      job.step = 'Learning how PSOhub lists line IDs';
      await choose('Project', projects0[q]);
      await waitUntil(function () { var x = field(lineForm(), 'Line ID'); return x && !fieldDisabled(x); }, 5000);
      var t3 = Date.now();
      var lines0 = (await optionsOf('Line ID') || []).filter(nonblank);
      if (!lines0.length) continue;
      var lf = learnList(t3, lines0);
      if (!lf) return null;
      var pEl = byLabel(A.projArrs[c0] || [], A.projTpl.mk, projects0[q]);
      var parents = [A.fixed ? null : custElOf(A, c0), pEl];
      var tl = template(lf, parents);
      if (!tl.slots.some(function (x) { return x.level === 1; }) && projects0.length > 1) return null;
      var check2 = labelsOf(await ask(tl, parents), tl.mk);
      if (!sameSet(check2, lines0)) return null;
      A.lineTpl = (await widest(tl, parents, check2)).tpl;
    }
    await cancelForm();
    if (!A.lineTpl) return null;
    return await readAll(A, tab, customers, done, known, projectsOf);
  }

  /* Reads every customer not yet done, and their projects not yet known, a few at a time. */
  async function readAll(A, tab, customers, done, known, projectsOf) {
    var todo = customers.filter(function (c) { return done.indexOf(c) < 0; });
    var out = [], skipped = [], why = {};
    var finished = 0;
    job.step = 'Reading ' + todo.length + ' ' + (todo.length === 1 ? 'customer' : 'customers');
    var redo = {};
    await pool(todo, 2, async function (cu) {
      if (job.stop) return;
      var plist, perr = null;
      try { plist = await projectsFast(A, tab, cu); } catch (e) { plist = null; perr = e; }
      if (!plist) {
        skipped.push(cu); redo[cu] = 1;
        why[cu] = perr ? perr.message : 'not found in PSOhub\'s customer list';
        return;
      }
      var have = known[cu] || [];
      var need = plist.filter(function (pp) { return have.indexOf(pp) < 0; });
      var got = 0;
      await pool(need, 2, async function (pl) {
        if (job.stop) return;
        try {
          var lines = await linesFast(A, tab, cu, pl);
          if (lines == null) throw new Error('no project');
          out.push({ tab: tab, customer: cu, project: pl, lines: lines, tasks: [], role: '', read: true });
          got++;
        } catch (e) { skipped.push(cu + ' / ' + pl); redo[cu] = 1; why[cu + ' / ' + pl] = e.message; }
      });
      if (!job.stop || got === need.length) projectsOf[cu] = plist;
      finished++;
      job.step = 'Read ' + finished + ' of ' + todo.length + ' ' + (todo.length === 1 ? 'customer' : 'customers') +
        '\n' + out.length + ' projects so far';
    });
    return { tab: tab, items: out, customers: customers, projectsOf: projectsOf, stopped: !!job.stop, skipped: skipped, fast: true,
      redo: Object.keys(redo), why: why, busy: NETQ.busy };
  }

  /* Reads, the slow way through the form, what the quick way missed. */
  async function fillGaps(tab, fr, known) {
    var redo = fr.redo || [];
    if (!redo.length || fr.stopped) return fr;
    var got = {}, knownNow = {};
    fr.items.forEach(function (it) { (got[it.customer] = got[it.customer] || []).push(it.project); });
    redo.forEach(function (c) { knownNow[c] = (known[c] || []).concat(got[c] || []); });
    var done = fr.customers.filter(function (c) { return redo.indexOf(c) < 0; });
    job.step = 'Reading ' + redo.length + ' more ' + (redo.length === 1 ? 'customer' : 'customers') + ' through the form';
    /* If PSOhub said it was busy, give it a moment before using the form. */
    if (NETQ.busy) await sleep(Math.max(0, NETQ.pauseUntil - Date.now()) + 3000);
    var sr = await slowCatalog(tab, done, knownNow);
    var projectsOf = Object.assign({}, fr.projectsOf, sr.projectsOf);
    var why = {};
    sr.skipped.forEach(function (k) { why[k] = (sr.why && sr.why[k]) || (fr.why && fr.why[k]) || ''; });
    return { tab: tab, items: fr.items.concat(sr.items), customers: fr.customers, projectsOf: projectsOf,
      stopped: sr.stopped, skipped: sr.skipped, fast: true, filled: redo.length, why: why, busy: NETQ.busy };
  }

  async function slowCatalog(tab, done, known) {
      var form = await ensureForm(tab === 'Internal' ? 'Internal' : 'Project');
      await ensureTab(form, tab);
      var out = [], projectsOf = {};
      var cust = field(lineForm(), 'Customer');
      var fixed = !cust || fieldDisabled(cust);
      var customers = !fixed ? await optionsOf('Customer') : [cust ? fieldValue(cust) : ''];
      customers = (customers || []).filter(function (x) { return x && !/^[-\s]*$/.test(x); });
      if (!customers.length && !fixed) throw new Error('PSOhub\'s Customer list stayed empty');
      if (!customers.length) customers = [''];
      var todo = customers.filter(function (c) { return done.indexOf(c) < 0; });
      var skipped = [], why = {};
      try {
      for (var c = 0; c < todo.length; c++) {
        var cu = todo[c];
        var head = (todo.length > 1 ? 'Customer ' + (c + 1) + ' of ' + todo.length + ': ' : '') + (cu || tab);
        job.step = head;
        if (job.stop) throw new Error('Stopped');
        var projects = [];
        try {
          if (!fixed) {
            await choose('Customer', cu);
            await waitUntil(function () { var i = field(lineForm(), 'Project'); return i && !fieldDisabled(i); }, 3000);
          }
          projects = await optionsOf('Project') || [];
        } catch (e) { if (job.stop) throw e; skipped.push(cu); why[cu] = 'form: ' + e.message; await sleep(1500); continue; }
        projectsOf[cu] = projects;
        var have = known[cu] || [];
        var need = projects.filter(function (p) { return have.indexOf(p) < 0; });
        for (var p = 0; p < need.length; p++) {
          if (job.stop) throw new Error('Stopped');
          job.step = head + '\nProject ' + (p + 1) + ' of ' + need.length;
          try {
            await choose('Project', need[p]);
            await waitUntil(function () { var i = field(lineForm(), 'Line ID'); return i && !fieldDisabled(i); }, 5000);
            var lines = await optionsOf('Line ID') || [];
            var tasks = field(lineForm(), 'Task') ? (await optionsOf('Task') || []) : [];
            var roleIn = field(lineForm(), 'Project role');
            out.push({ tab: tab, customer: cu, project: need[p], lines: lines, tasks: tasks,
              role: roleIn ? fieldValue(roleIn) : '', read: true });
          } catch (e) { if (job.stop) throw e; skipped.push(cu + ' / ' + need[p]); why[cu + ' / ' + need[p]] = 'form: ' + e.message; }
        }
      }
      } catch (e) { if (!job.stop) throw e; }
      await cancelForm();
      return { tab: tab, items: out, customers: customers, projectsOf: projectsOf,
        stopped: !!job.stop, skipped: skipped, why: why };
  }

  /* ---------------------------------------------------------------
   * PSOhub's Calendar view. Hours typed into the List grid start at
   * 8:00 AM there; each entry's own edit box has a Date from and a
   * Date to. These read the entries' times and set them.
   * ------------------------------------------------------------- */
  var ENTRY_RE = /^(\d{1,2}):(\d{2})\s*([AP]M)?\s*[–—-]\s*(\d{1,2}):(\d{2})\s*([AP]M)?\s+(.+?)\s*\|\s*([\d.,:]+)\s*h(?:ou)?rs?$/i;
  function clockMins(h, m, ap) {
    h = +h; m = +m;
    if (ap) { ap = ap.toUpperCase(); if (h === 12) h = 0; if (ap === 'PM') h += 12; }
    return h * 60 + m;
  }
  function calOn() { return /\/calendar\/?$/.test(location.pathname); }
  function listOn() { return /\/list\/?$/.test(location.pathname); }
  /* The calendar's day columns. A day's heading is only as wide as its text ("15 TUE"), so each column
     runs from halfway to the day before to halfway to the day after. */
  function dayHeads() {
    var seen = {};
    var heads = byText('[role=columnheader],th,button', /^\d{1,2}\s+(Mon|Tue|Wed|Thu|Fri|Sat|Sun)\w*$/i).map(function (h) {
      var m = /^(\d{1,2})\s+(\w{3})/i.exec(textOf(h));
      var r = h.getBoundingClientRect();
      var name = m[2].charAt(0).toUpperCase() + m[2].slice(1).toLowerCase();
      return { day: DAYS.indexOf(name), date: +m[1], left: r.left, right: r.right, mid: (r.left + r.right) / 2 };
    }).filter(function (d) {
      if (d.day < 0 || d.right <= d.left || seen[d.day]) return false;
      seen[d.day] = true;
      return true;
    }).sort(function (a, b) { return a.mid - b.mid; });
    heads.forEach(function (h, i) {
      var prev = heads[i - 1], next = heads[i + 1];
      var half = prev ? (h.mid - prev.mid) / 2 : next ? (next.mid - h.mid) / 2 : (h.right - h.left) / 2;
      var half2 = next ? (next.mid - h.mid) / 2 : half;
      h.left = Math.min(h.left, h.mid - half);
      h.right = Math.max(h.right, h.mid + half2);
    });
    return heads;
  }
  /* Every entry the calendar draws, with its day, start and end in minutes after midnight, and hours. */
  function calEntries() {
    var heads = dayHeads();
    var all = Array.prototype.slice.call(document.querySelectorAll('button,[role=button]')).filter(visible);
    var hits = all.filter(function (el) { return ENTRY_RE.test(textOf(el)); });
    hits = hits.filter(function (e) { return !hits.some(function (o) { return o !== e && e.contains(o); }); });
    var out = [];
    hits.forEach(function (el) {
      var m = ENTRY_RE.exec(textOf(el));
      var r = el.getBoundingClientRect(), cx = r.left + Math.min(r.width / 2, 12);
      var h = heads.filter(function (d) { return cx >= d.left && cx < d.right; })[0];
      if (!h) return;
      var start = clockMins(m[1], m[2], m[3] || m[6]), end = clockMins(m[4], m[5], m[6] || m[3]);
      if (end <= start) end += 24 * 60;
      var parts = m[7].split('|').map(T);
      out.push({ el: el, day: h.day, start: start, end: end, hours: parseHoursJs(m[8]),
        customer: parts[0] || '', project: parts[1] || '', task: parts.slice(2).join(' | ') });
    });
    return out;
  }
  function plainEntry(e) { return { day: e.day, start: e.start, end: e.end, hours: e.hours, customer: e.customer, project: e.project, task: e.task }; }
  function squash(s) { return String(s || '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim(); }
  /* The project heading from the List view and a calendar entry's project name agree. */
  /* Absence and holiday lines have no customer or project. The List heads them "Absence" or
     "Public holiday"; the calendar draws "08:00 AM – 04:00 PM Absence | 8.00 hours" or
     "... Holiday | 8.00 hours" (live PSOhub, 15 Dec 2026), so the kind is all there is to match. */
  function leaveKind(s) {
    s = squash(s);
    return /\bholiday/.test(s) ? 'holiday' : /\b(absence|absent|leave|sick|vacation)\b/.test(s) ? 'absence' : '';
  }
  function sameProject(title, e) {
    var a = squash(title), b = squash(e.project), c = squash(e.customer + ' ' + e.project);
    if (!a) return true;
    if (!b) { var k = leaveKind(title); return !!k && k === leaveKind(e.customer); }
    return a === b || a.indexOf(b) >= 0 || b.indexOf(a) >= 0 || c.indexOf(a) >= 0;
  }
  /* The open box is the one of calendar entry [e]: its project shows in the box. The box lists
     Customer, Project and Line ID each under its own label, so the List heading "Customer - Project"
     is never one piece of its text; the entry itself already matched the line's heading. */
  function boxFits(d, e) {
    var p = squash(String((e && e.project) || '').replace(/(\.\.\.|\u2026)\s*$/, ''));
    return !p || squash(textOf(d)).indexOf(p) >= 0;
  }
  /* The open "Edit registration" box of one entry, with its Date from and Date to. */
  function entryBox() {
    var ds = dialogs();
    for (var i = 0; i < ds.length; i++) {
      var f = stampInputs(ds[i]);
      if (f.from && f.to) return ds[i];
    }
    return null;
  }
  function stampInputs(d) {
    var ins = Array.prototype.slice.call(d.querySelectorAll('input')).filter(visible);
    var named = function (i) { return (i.getAttribute('aria-label') || '') + ' ' + (i.getAttribute('name') || '') + ' ' + (i.id || ''); };
    var dates = ins.filter(function (i) {
      return /y{4}/i.test(i.getAttribute('placeholder') || '') || /^\d{1,4}[\/.\-]\d{1,2}[\/.\-]\d{1,4}\s+\d{1,2}:\d{2}/.test(i.value || '');
    });
    var from = dates.filter(function (i) { return /from|start/i.test(named(i)); })[0] || dates[0] || null;
    var to = dates.filter(function (i) { return i !== from && /\bto\b|date.?to|end/i.test(named(i)); })[0] || dates.filter(function (i) { return i !== from; })[0] || null;
    var total = ins.filter(function (i) { return /total/i.test(named(i)); })[0] ||
      ins.filter(function (i) { return /^\s*\d+([.,]\d+)?\s*h\s*$/i.test(i.value || ''); })[0] || null;
    return { from: from, to: to, total: total };
  }
  function pad2(n) { return (n < 10 ? '0' : '') + n; }
  /* A date and time written the way the box's own hint shows, e.g. "MM/dd/yyyy hh:mm AM/PM". */
  function stamp(pattern, ymd, min) {
    var p = /y{4}/.test(pattern || '') ? pattern : 'MM/dd/yyyy hh:mm AM/PM';
    var h = Math.floor(min / 60), mm = min % 60;
    var map = { yyyy: String(ymd[0]), MM: pad2(ymd[1]), dd: pad2(ymd[2]), HH: pad2(h), hh: pad2(h % 12 || 12), mm: pad2(mm),
      'AM/PM': h < 12 ? 'AM' : 'PM', 'aa': h < 12 ? 'AM' : 'PM', 'a': h < 12 ? 'AM' : 'PM' };
    return p.replace(/yyyy|MM|dd|HH|hh|mm|AM\/PM|aa|a/g, function (k) { return map[k]; });
  }
  function readStamp(v) {
    var m = /(\d{1,2}):(\d{2})\s*([AP]M)?/i.exec(v || '');
    return m ? clockMins(m[1], m[2], m[3]) : -1;
  }
  async function closeEntryBox() {
    var d = entryBox();
    if (!d) return;
    var c = within(d, 'button', /^Cancel$/)[0];
    if (c) clickEl(c);
    await waitUntil(function () { return !entryBox(); }, 5000);
    await sleep(300);
  }
  /* The button that says yes in PSOhub's "Are you sure you want to delete…?" box. */
  function yesButton(ask) {
    return within(ask, 'button', /^(Proceed|Yes|Delete|Remove|Confirm|OK|Continue)\b/i).filter(function (x) { return !/cancel|no\b/i.test(textOf(x)); })[0];
  }
  /* PSOhub's question box about deleting, other than the entry's own edit box. */
  function deleteAsk() {
    var box = entryBox();
    return dialogs().filter(function (d) { return d !== box && !d.contains(box) && /sure|delete|remove/i.test(textOf(d)) && !lineForm(); })[0] || null;
  }
  /* Deletes the entry of line [it] on its day in the Calendar view, and nothing else. */
  async function deleteOne(it) {
    var like = function () {
      return calEntries().filter(function (e) { return e.day === it.day && sameProject(it.project, e) && Math.abs(e.hours - it.hours) < 0.01; });
    };
    var order = like();
    if (!it.code && order.length !== 1) throw new Error('PSOhub\'s calendar shows ' + (order.length ? order.length + ' entries' : 'no entry') + ' like it on that day');
    if (!order.length) throw new Error('PSOhub\'s calendar shows no entry for it on that day');
    var before = order.length;
    for (var i = 0; i < order.length && i < 8; i++) {
      if (job.stop) throw new Error('Stopped');
      var sig = function (e) { return e.day + '|' + e.start + '|' + e.end + '|' + e.hours + '|' + e.project + '|' + e.task; };
      var nth = order.slice(0, i).filter(function (e) { return sig(e) === sig(order[i]); }).length;
      var again = like().filter(function (e) { return sig(e) === sig(order[i]); })[nth];
      if (!again) continue;
      clickEl(again.el);
      var d = await waitUntil(entryBox, 6000);
      if (!d) throw new Error('PSOhub\'s edit box for the entry didn\'t open');
      if (it.code) {
        var right = await waitUntil(function () { var x = entryBox(); return x && textOf(x).indexOf(it.code) >= 0; }, 5000);
        if (!right) { await closeEntryBox(); continue; }
      }
      if (!boxFits(entryBox() || d, again)) { await closeEntryBox(); continue; }
      var del = within(entryBox() || d, 'button', /^Delete$/)[0];
      if (!del || buttonOff(del)) { await closeEntryBox(); throw new Error('PSOhub won\'t delete this entry (approved or locked)'); }
      job.step = 'Deleting the entry';
      clickEl(del);
      var ask = await waitUntil(function () { return deleteAsk() || (!entryBox() ? 'shut' : null); }, 4000);
      if (ask && ask !== 'shut') {
        var yes = yesButton(ask);
        if (!yes) {
          var no = within(ask, 'button', /^(Cancel|No)\b/i)[0]; if (no) clickEl(no);
          await closeEntryBox();
          throw new Error('PSOhub asked something unexpected, so nothing was deleted');
        }
        clickEl(yes);
      }
      await waitUntil(function () { return !entryBox() && !deleteAsk(); }, 8000);
      await settleNet(3000);
      var gone = await waitUntil(function () { return like().length < before; }, 6000);
      if (!gone) { await closeEntryBox(); throw new Error('PSOhub still shows the entry'); }
      return { deleted: true };
    }
    throw new Error('PSOhub\'s calendar shows no entry for that line on that day');
  }
  async function showCalendar(fullWeek) {
    if (!calOn()) {
      var b = button(/^\W*Calendar$/);
      if (!b) throw new Error('PSOhub shows no Calendar view on this week');
      clickEl(b);
    }
    var ok = await waitUntil(function () { return calOn() && dayHeads().length >= 5; }, 12000);
    if (!ok) throw new Error('PSOhub\'s Calendar view didn\'t open');
    if (fullWeek && dayHeads().length < 7) {
      var fw = button(/^Full Week$/i);
      if (fw) { clickEl(fw); await waitUntil(function () { return dayHeads().length >= 7; }, 5000); }
    }
    await settleNet(4000);
    await sleep(300);
  }
  async function showList() {
    if (!listOn()) {
      var b = button(/^\W*List$/);
      if (b) clickEl(b);
    }
    await waitUntil(function () { return listOn() && (rows().length > 0 || byText('div,span,p', /^No lines yet$/).length > 0); }, 12000);
    await settleNet(3000);
  }
  /* The Description box in PSOhub's "Edit registration" box: a text field named or labelled Description. */
  function boxDesc(d) {
    if (!d) return null;
    var fields = Array.prototype.slice.call(d.querySelectorAll('textarea,input,[contenteditable=true]')).filter(function (x) {
      return x.type !== 'hidden' && x.getAttribute('role') !== 'combobox' && !/y{4}/i.test(x.getAttribute('placeholder') || '');
    });
    var name = function (x) { return (x.getAttribute('aria-label') || '') + ' ' + (x.getAttribute('name') || '') + ' ' + (x.id || '') + ' ' + (x.getAttribute('placeholder') || ''); };
    var hit = fields.filter(function (x) { return /description/i.test(name(x)); })[0];
    if (hit) return hit;
    /* Else the field right after a "Description" heading. */
    var heads = byText('div,label,span,p,h5,h6', /^Description$/i).filter(function (h) { return d.contains(h); });
    for (var i = 0; i < heads.length; i++) {
      var after = fields.filter(function (x) { return heads[i].compareDocumentPosition(x) & Node.DOCUMENT_POSITION_FOLLOWING; })[0];
      if (after && !/note/i.test(name(after))) return after;
    }
    return fields.filter(function (x) { return x.tagName === 'TEXTAREA' && !/note/i.test(name(x)); })[0] || null;
  }
  function fieldText(x) { return x ? T(x.isContentEditable ? textOf(x) : x.value) : ''; }
  function setField(x, v) {
    x.focus();
    if (x.isContentEditable) { x.textContent = v; x.dispatchEvent(new Event('input', { bubbles: true })); }
    else setNative(x, v);
    x.blur(); x.dispatchEvent(new FocusEvent('focusout', { bubbles: true }));
  }
  /* Opens the "Edit registration" box of line [it]'s entry on its day, and makes sure it's the right one. */
  async function openEntry(it) {
    var tries = calEntries().filter(function (e) { return e.day === it.day; });
    var exact = tries.filter(function (e) { return sameProject(it.project, e) && Math.abs(e.hours - it.hours) < 0.01; });
    var near = tries.filter(function (e) { return exact.indexOf(e) < 0 && sameProject(it.project, e); });
    var order = exact.concat(near);
    if (!it.code) {
      /* No line number to check in the box (an absence or holiday): only one clear match will do. */
      if (exact.length !== 1) throw new Error('PSOhub\'s calendar shows ' + (exact.length ? exact.length + ' entries' : 'no entry') + ' like it on that day');
      order = exact;
    }
    if (!order.length) throw new Error('PSOhub\'s calendar shows no entry for it on that day');
    for (var i = 0; i < order.length && i < 8; i++) {
      if (job.stop) throw new Error('Stopped');
      /* Find it again, as the same one of any look-alikes: the calendar redraws itself. */
      var sig = function (e) { return e.day + '|' + e.start + '|' + e.end + '|' + e.hours + '|' + e.project + '|' + e.task; };
      var nth = order.slice(0, i).filter(function (e) { return sig(e) === sig(order[i]); }).length;
      var again = calEntries().filter(function (e) { return sig(e) === sig(order[i]); })[nth];
      if (!again) continue;
      clickEl(again.el);
      var d = await waitUntil(entryBox, 6000);
      if (!d) throw new Error('PSOhub\'s edit box for the entry didn\'t open');
      if (it.code) {
        var right = await waitUntil(function () { var x = entryBox(); return x && textOf(x).indexOf(it.code) >= 0; }, 5000);
        if (!right) { await closeEntryBox(); continue; }
      }
      if (!boxFits(entryBox() || d, again)) { await closeEntryBox(); continue; }
      await sleep(300);
      return entryBox() || d;
    }
    throw new Error('PSOhub\'s calendar shows no entry for that line on that day');
  }
  /* Opens the entry of line [it] on its day, sets its start and end (when [it].start is given) and its
     description (when [it].desc is given), and saves only that box. The box holds the description too, so
     saving it with an old description would put the old one back: the new one is always written in first. */
  async function setOneTime(it, ymd) {
    var hasDesc = typeof it.desc === 'string';
    var hasTime = typeof it.start === 'number' && it.start >= 0;
    var want = hasTime ? it.start : -1, wantEnd = hasTime ? it.start + Math.round(it.hours * 60) : -1;
    if (hasTime && wantEnd > 24 * 60) throw new Error('it would run past midnight');
    if (!it.code && !hasDesc && hasTime) {
      var same = calEntries().filter(function (e) { return e.day === it.day && sameProject(it.project, e) && Math.abs(e.hours - it.hours) < 0.01; });
      if (same.length === 1 && same[0].start === want && same[0].end === wantEnd) return { start: want, end: wantEnd, same: true };
    }
    var d = await openEntry(it);
    var f = stampInputs(d);
    var hint = f.from.getAttribute('placeholder') || '';
    var timeSame = !hasTime || (readStamp(f.from.value) === want && readStamp(f.to.value) === wantEnd);
    var df = boxDesc(d);
    var descSame = !hasDesc || (df && fieldText(df) === T(it.desc));
    if (hasDesc && !df) {
      if (timeSame) { await closeEntryBox(); throw new Error('PSOhub\'s edit box has no Description field'); }
    }
    if (timeSame && descSame) {
      var s0 = readStamp(f.from.value), e0 = readStamp(f.to.value);
      await closeEntryBox();
      return { start: s0, end: e0, same: true, desc: df ? fieldText(df) : null };
    }
    if (!timeSame && (f.from.disabled || f.from.readOnly || f.to.disabled || f.to.readOnly)) { await closeEntryBox(); throw new Error('PSOhub won\'t let its times change (approved or locked)'); }
    if (hasDesc && df && !descSame && (df.disabled || df.readOnly)) { await closeEntryBox(); throw new Error('PSOhub won\'t let its description change (approved or locked)'); }
    if (hasDesc && df && !descSame) {
      job.step = 'Writing the description';
      setField(df, it.desc);
      await sleep(250);
      var took = await waitUntil(function () { var x = boxDesc(entryBox() || d); return x && fieldText(x) === T(it.desc); }, 2000);
      if (!took) { await closeEntryBox(); throw new Error('PSOhub\'s edit box didn\'t take the description'); }
    }
    if (!timeSame) {
      job.step = 'Setting ' + pad2(Math.floor(want / 60)) + ':' + pad2(want % 60) + ' to ' + pad2(Math.floor(wantEnd / 60)) + ':' + pad2(wantEnd % 60);
      var a = stamp(hint, ymd, want), b = stamp(hint, ymd, wantEnd);
      f.from.focus(); setNative(f.from, a); f.from.blur(); f.from.dispatchEvent(new FocusEvent('focusout', { bubbles: true }));
      await sleep(350);
      f = stampInputs(entryBox() || d);
      f.to.focus(); setNative(f.to, b); f.to.blur(); f.to.dispatchEvent(new FocusEvent('focusout', { bubbles: true }));
      await sleep(350);
      var good = await waitUntil(function () {
        var g = stampInputs(entryBox() || d);
        return readStamp(g.from.value) === want && readStamp(g.to.value) === wantEnd &&
          (!g.total || Math.abs(parseHoursJs(String(g.total.value).replace(/h/i, '')) - it.hours) < 0.01);
      }, 2500);
      if (!good) {
        var g2 = stampInputs(entryBox() || d);
        await closeEntryBox();
        throw new Error('PSOhub didn\'t take the times (it shows ' + (g2.from && g2.from.value) + ' to ' + (g2.to && g2.to.value) + ')');
      }
    }
    /* What the box will save: the times as they stand now. */
    var fin = stampInputs(entryBox() || d);
    var gotStart = readStamp(fin.from.value), gotEnd = readStamp(fin.to.value);
    var save = within(entryBox() || d, 'button', /^Save$/)[0];
    if (!save || buttonOff(save)) { await closeEntryBox(); throw new Error('PSOhub\'s edit box has no Save button for it'); }
    clickEl(save);
    var shut = await waitUntil(function () { return !entryBox(); }, 8000);
    if (!shut) { await closeEntryBox(); throw new Error('PSOhub kept its edit box open'); }
    await settleNet(3000);
    if (!timeSame) await waitUntil(function () { return calEntries().some(function (e) { return e.day === it.day && e.start === want; }); }, 5000);
    return { start: gotStart, end: gotEnd, same: false, desc: hasDesc ? T(it.desc) : null };
  }

  function descDialog() { return dialogs().filter(function (d) { return /Edit description/i.test(textOf(d)); })[0] || null; }
  /* Opens PSOhub's "Edit description" box of a line's day in the week grid; checks it's that line. */
  async function openDescDialog(row, day) {
    var r = rows()[row];
    if (!r) throw new Error('That line is no longer on the week');
    var cell = dayCells(r)[day];
    if (!cell) throw new Error('That day is not on the line');
    job.step = 'Opening the description';
    try { cell.scrollIntoView({ block: 'center' }); } catch (e) {}
    [cell, cell.querySelector('input')].forEach(function (el) {
      if (!el) return;
      ['pointerover', 'pointerenter', 'mouseover', 'mouseenter', 'mousemove'].forEach(function (t) {
        el.dispatchEvent(new MouseEvent(t, { bubbles: t.indexOf('enter') < 0, cancelable: true, view: window }));
      });
    });
    var b = await waitUntil(function () { return descButton(cell); }, 3000);
    if (!b) throw new Error('PSOhub shows no description button on that day');
    clickEl(b);
    var dlg = await waitUntil(descDialog, 6000);
    if (!dlg) throw new Error('PSOhub\'s description box didn\'t open');
    function close() { var c = within(dlg, 'button', /^Cancel$/)[0]; if (c) clickEl(c); }
    var code = T(textOf(cellsOf(r)[0] || r)).split(' ')[0];
    if (/^\d/.test(code) && textOf(dlg).indexOf(code) < 0) { close(); throw new Error('PSOhub opened the description of another line'); }
    var areas = Array.prototype.slice.call(dlg.querySelectorAll('textarea'));
    var ta = areas.filter(function (t) { return /description/i.test((t.getAttribute('aria-label') || '') + ' ' + (t.id || '') + ' ' + (t.name || '')); })[0] || areas[0];
    if (!ta) { close(); throw new Error('PSOhub\'s description box has no text field'); }
    return { dlg: dlg, ta: ta, close: close };
  }

  /* Jobs run in the page; the app checks jobStatus() until done. */
  var job = { id: 0, done: true, step: '', result: null, error: '' };
  var JOBS = {
    /* {kind, tab, customer, project, field}: the choices PSOhub offers for one list. */
    options: async function (a) {
      var A = API.lists[a.tab || 'Project'];
      if (A && !a.slow) {
        try {
          var quick = null;
          if (a.field === 'Customer' && A.custTpl) quick = labelsOf(await ask(A.custTpl, []), A.custTpl.mk);
          else if (a.field === 'Project') quick = await projectsFast(A, a.tab || 'Project', a.customer || '');
          else if (a.field === 'Line ID') quick = await linesFast(A, a.tab || 'Project', a.customer || '', a.project || '');
          if (quick) return { field: a.field, options: quick, form: { open: false, fields: [] }, fast: true };
        } catch (e) {}
      }
      var form = await ensureForm(a.kind || 'Project');
      await ensureTab(form, a.tab || 'Project');
      var parents = ['Customer', 'Project', 'Line ID'];
      for (var i = 0; i < parents.length && parents[i] !== a.field; i++) {
        var v = a[['customer', 'project', 'line'][i]];
        if (v) { job.step = 'Choosing ' + v; await choose(parents[i], v); }
      }
      job.step = 'Reading ' + a.field;
      var list = await optionsOf(a.field);
      var f = readForm();
      await cancelForm();
      return { field: a.field, options: list || [], form: f };
    },
    /* {tab, done, known}: every customer, project, line ID and task on one tab.
       done lists customers already read in full, and known maps a customer
       to its projects already read; both are skipped, so a second pull only
       reads what is missing. */
    catalog: async function (a) {
      var tab = a.tab || 'Project';
      var done = a.done || [], known = a.known || {};
      if (!a.slow) {
        /* refresh: the quick way reads every list again, so nothing stale or cut short stays.
           If it can't, the slow way still reads only what is missing. */
        var fdone = a.refresh ? [] : done, fknown = a.refresh ? {} : known;
        NETQ.max = 2; NETQ.busy = 0; NETQ.pauseUntil = 0;
        try {
          var fr = await fastCatalog(tab, fdone, fknown);
          if (fr) {
            /* On a refresh, a customer that was read before and didn't answer this time
               keeps what the phone already has, instead of being read again through the form. */
            var kept = [];
            if (a.refresh && fr.redo && fr.redo.length) {
              kept = fr.redo.filter(function (c) { return done.indexOf(c) >= 0; });
              fr.redo = fr.redo.filter(function (c) { return kept.indexOf(c) < 0; });
              fr.skipped = fr.skipped.filter(function (k) {
                return !kept.some(function (c) { return k === c || k.indexOf(c + ' / ') === 0; });
              });
            }
            var res = a.fastOnly ? fr : await fillGaps(tab, fr, known);
            res.refreshed = !!a.refresh;
            res.kept = kept;
            if (kept.length) res.keptWhy = kept.map(function (c) { return (fr.why && fr.why[c]) || ''; });
            return res;
          }
        } catch (e) { if (job.stop) throw e; }
        await cancelForm();
        /* A quick check for new projects doesn't fall back to the slow way. */
        if (a.fastOnly) return { tab: tab, items: [], customers: [], projectsOf: {}, stopped: false, skipped: [], fast: false, unchecked: true };
        job.step = 'Reading the lists one by one';
      }
      return await slowCatalog(tab, done, known);
    },
    /* {tab, customer, project, line, task, create}: fills the form, and presses Create only when create is true. */
    add: async function (a) {
      var tab = a.tab || 'Project';
      var before = lineCount();
      var form = await ensureForm(tab === 'Internal' ? 'Internal' : 'Project');
      await ensureTab(form, tab);
      if (a.customer && !fieldDisabled(field(lineForm(), 'Customer'))) { job.step = 'Customer'; await choose('Customer', a.customer); }
      if (a.project) { job.step = 'Project'; await choose('Project', a.project); }
      if (a.line) { job.step = 'Line ID'; await choose('Line ID', a.line); }
      if (a.task && field(lineForm(), 'Task')) { job.step = 'Task'; await choose('Task', a.task); }
      var role = field(lineForm(), 'Project role');
      if (role && !fieldValue(role)) {
        await waitUntil(function () { var r = field(lineForm(), 'Project role'); return r && fieldValue(r); }, 3000);
      }
      var f = readForm();
      var want = { Customer: a.customer, Project: a.project, 'Line ID': a.line, Task: a.task };
      var wrong = f.fields.filter(function (x) { return want[x.name] && x.value !== want[x.name]; });
      if (wrong.length) { await cancelForm(); throw new Error('PSOhub shows ' + wrong[0].name + ' as "' + wrong[0].value + '"'); }
      if (!a.create) { await cancelForm(); return { form: f, created: false }; }
      var create = within(lineForm(), 'button', /^Create$/)[0];
      if (!create || create.disabled) { var f2 = readForm(); await cancelForm(); throw new Error('PSOhub will not create the line yet (' + JSON.stringify(f2.fields.filter(function (x) { return !x.value; }).map(function (x) { return x.name; })) + ' empty)'); }
      job.step = 'Creating';
      clickEl(create);
      var closed = await waitUntil(function () { return !lineForm(); }, 8000);
      if (!closed) throw new Error('PSOhub kept the form open after Create');
      await waitUntil(function () { return lineCount() > before; }, 6000);
      return { form: f, created: true, lines: lineCount(), before: before };
    },
    /* {kind}: Absence, Holiday or Public Holiday, which PSOhub adds straight from the menu. */
    direct: async function (a) {
      if (['Absence', 'Holiday', 'Public Holiday'].indexOf(a.kind) < 0) throw new Error('Unknown line kind');
      var before = lineCount();
      var b = button(/^\W*(Add new line|Add first line)$/i);
      if (!b) throw new Error('PSOhub shows no Add new line button on this week');
      clickEl(b);
      var item = await waitUntil(function () { return menuItem(a.kind); }, 4000);
      if (!item) throw new Error('PSOhub\'s Add new line menu has no ' + a.kind + ' item');
      clickEl(item);
      var formOpened = await waitUntil(function () { return lineForm() || lineCount() > before; }, 6000);
      if (lineForm()) {
        /* Some PSOhub versions open the form on that tab instead. */
        var tab = a.kind === 'Public Holiday' ? 'Holiday' : a.kind;
        await ensureTab(lineForm(), tab);
        var c = within(lineForm(), 'button', /^Create$/)[0];
        if (!c || c.disabled) { await cancelForm(); throw new Error('PSOhub will not create the ' + a.kind + ' line'); }
        clickEl(c);
        await waitUntil(function () { return !lineForm(); }, 8000);
      }
      await waitUntil(function () { return lineCount() > before; }, 6000);
      return { created: lineCount() > before, lines: lineCount(), before: before };
    },
    cancel: async function () { await cancelForm(); return { open: !!lineForm() }; },
    /* {row, task}: deletes one line with PSOhub's own delete button. Never an approved or locked line. */
    remove: async function (a) {
      var r = rows()[a.row];
      if (!r) throw new Error('That line is no longer on the week');
      var first = textOf(cellsOf(r)[0] || r);
      if (a.task && first.indexOf(a.task) < 0) throw new Error('The lines on the week have moved. Tap ⟳ and try again');
      var days = dayCells(r).map(function (cell) {
        var inp = cell.querySelector('input');
        return { value: inp ? inp.value : '', locked: !inp || inp.disabled || inp.readOnly };
      });
      if (lineApproved(r, days)) return { removed: false, why: 'approved' };
      var b = deleteButton(r);
      if (!b) throw new Error('PSOhub shows no delete button on that line');
      if (buttonOff(b)) return { removed: false, why: 'approved' };
      var before = lineCount();
      job.step = 'Deleting the line';
      clickEl(b);
      /* PSOhub may ask first. Answer only a question that is about deleting. */
      var ask = await waitUntil(function () {
        if (lineCount() < before) return 'gone';
        return dialogs().filter(function (d) { return /delete|remove/i.test(textOf(d)) && !lineForm(); })[0] || null;
      }, 4000);
      if (ask && ask !== 'gone') {
        var yes = yesButton(ask);
        if (!yes) { var no = within(ask, 'button', /^(Cancel|No)\b/i)[0]; if (no) clickEl(no); throw new Error('PSOhub asked something unexpected, so nothing was deleted'); }
        clickEl(yes);
      }
      var gone = await waitUntil(function () { return lineCount() < before; }, 8000);
      if (!gone) throw new Error('PSOhub did not delete the line');
      await settleNet(2500);
      return { removed: true, lines: lineCount() };
    },
    /* {row, day, text}: writes a day's description through PSOhub's own Edit description box. */
    describe: async function (a) {
      var o = await openDescDialog(a.row, a.day);
      job.step = 'Writing the description';
      o.ta.focus();
      setNative(o.ta, a.text || '');
      await sleep(150);
      var save = within(o.dlg, 'button', /^Save$/)[0];
      if (!save) { o.close(); throw new Error('PSOhub\'s description box has no Save button'); }
      clickEl(save);
      var gone = await waitUntil(function () { return !descDialog(); }, 8000);
      if (!gone) { o.close(); throw new Error('PSOhub didn\'t take the description'); }
      await settleNet(2500);
      return { ok: true };
    },
    /* {items: [{row, day, task}]}: reads the description PSOhub holds for each entry, from the week grid's
       Edit description box, because the grid's own button doesn't show the text. Nothing is saved: each box
       is closed with Cancel. text is null where the box couldn't be read. */
    weekDescs: async function (a) {
      var items = a.items || [];
      var label = weekLabel();
      var out = items.map(function (it) { return { row: it.row, day: it.day, text: null }; });
      await showList();
      for (var i = 0; i < items.length; i++) {
        if (job.stop) break;
        job.step = 'Reading description ' + (i + 1) + ' of ' + items.length;
        try {
          var r = rows()[items[i].row];
          if (items[i].task && (!r || textOf(cellsOf(r)[0] || r).indexOf(items[i].task) < 0)) throw new Error('The lines on the week have moved');
          var o = await openDescDialog(items[i].row, items[i].day);
          out[i].text = T(o.ta.value);
          o.close();
          await waitUntil(function () { return !descDialog(); }, 5000);
          await sleep(250);
        } catch (e) {
          out[i].why = (e && e.message) || String(e);
          var dd = descDialog(); if (dd) { var c = within(dd, 'button', /^Cancel$/)[0]; if (c) clickEl(c); }
        }
      }
      if (label && weekLabel() && weekLabel() !== label) throw new Error('PSOhub moved to another week while reading descriptions');
      return { descs: out, label: label, stopped: !!job.stop };
    },
    /* {monday, items: [{row, day, code, project, hours}], days, expect}: reads back what PSOhub holds as each
       entry's description, both in the week's Edit description box and in the calendar's Edit registration box.
       Nothing is saved: every box is closed with Cancel. */
    readDescs: async function (a) {
      var items = a.items || [];
      var out = items.map(function (it) { return { row: it.row, day: it.day, grid: null, cal: null }; });
      await showList();
      for (var i = 0; i < items.length; i++) {
        if (job.stop) break;
        job.step = 'Checking description ' + (i + 1) + ' of ' + items.length;
        try {
          var o = await openDescDialog(items[i].row, items[i].day);
          out[i].grid = T(o.ta.value);
          o.close();
          await waitUntil(function () { return !descDialog(); }, 5000);
          await sleep(300);
        } catch (e) { out[i].gridWhy = (e && e.message) || String(e); var dd = descDialog(); if (dd) { var c = within(dd, 'button', /^Cancel$/)[0]; if (c) clickEl(c); } }
      }
      var weekend = items.some(function (x) { return x.day >= 5; });
      var label = weekLabel();
      try {
        await showCalendar(weekend);
        if (label && weekLabel() && weekLabel() !== label) throw new Error('PSOhub\'s calendar opened another week');
        await waitUntil(function () { return calEntries().length >= (a.expect || 0); }, 6000);
        for (var j = 0; j < items.length; j++) {
          if (job.stop) break;
          job.step = 'Checking the calendar, ' + (j + 1) + ' of ' + items.length;
          try {
            var d = await openEntry(items[j]);
            var df = boxDesc(d);
            if (df) out[j].cal = fieldText(df); else out[j].calWhy = 'PSOhub\'s edit box has no Description field';
          } catch (e) { out[j].calWhy = (e && e.message) || String(e); }
          await closeEntryBox();
        }
      } catch (e) {
        out.forEach(function (x) { if (x.cal === null && !x.calWhy) x.calWhy = (e && e.message) || String(e); });
      } finally {
        await closeEntryBox();
        job.step = 'Back to the week';
        await showList();
      }
      return { read: out, stopped: !!job.stop };
    },
    /* {monday, items: [{row, day, code, project, hours, start?, desc?}], days, expect}: sets each entry's start and end
       and description
       in PSOhub's Calendar view, then reads every entry's times back. Only those boxes are saved. */
    times: async function (a) {
      var items = a.items || [];
      var days = a.days || [0, 1, 2, 3, 4, 5, 6];
      var weekend = items.some(function (x) { return x.day >= 5; }) || days.some(function (d) { return d >= 5; });
      var label = weekLabel();
      var mon = a.monday ? new Date(a.monday + 'T00:00:00Z') : weekMonday(label);
      if (!mon || isNaN(mon.getTime())) throw new Error('The week shown in PSOhub has no date');
      job.step = 'Opening PSOhub\'s calendar';
      var set = [];
      try {
        await showCalendar(weekend);
        if (label && weekLabel() && weekLabel() !== label) throw new Error('PSOhub\'s calendar opened another week');
        await waitUntil(function () { return calEntries().length >= (a.expect || 0); }, 6000);
        for (var i = 0; i < items.length; i++) {
          if (job.stop) break;
          var it = items[i];
          var dt = new Date(mon.getTime()); dt.setUTCDate(dt.getUTCDate() + it.day);
          var ymd = [dt.getUTCFullYear(), dt.getUTCMonth() + 1, dt.getUTCDate()];
          job.step = 'Times ' + (i + 1) + ' of ' + items.length;
          try {
            var r = await setOneTime(it, ymd);
            set.push({ row: it.row, day: it.day, ok: true, start: r.start, end: r.end, same: !!r.same, desc: r.desc });
          } catch (e) {
            await closeEntryBox();
            if (job.stop) break;
            set.push({ row: it.row, day: it.day, ok: false, why: (e && e.message) || String(e) });
          }
        }
        job.step = 'Reading PSOhub\'s times';
        await settleNet(2500);
        var entries = calEntries().filter(function (e) { return days.indexOf(e.day) >= 0; }).map(plainEntry);
      } finally {
        await closeEntryBox();
        job.step = 'Back to the week';
        await showList();
      }
      return { set: set, entries: entries, stopped: !!job.stop };
    },
    /* {monday, items:[{row, day, code, project, hours}]}: deletes those days' entries of a line in the
       Calendar view. Other days of the line stay. */
    removeDays: async function (a) {
      var items = a.items || [];
      var label = weekLabel();
      var weekend = items.some(function (x) { return x.day >= 5; });
      var done = [];
      job.step = 'Opening PSOhub\'s calendar';
      try {
        await showCalendar(weekend);
        if (label && weekLabel() && weekLabel() !== label) throw new Error('PSOhub\'s calendar opened another week');
        await waitUntil(function () { return calEntries().length >= (a.expect || 0); }, 6000);
        for (var i = 0; i < items.length; i++) {
          if (job.stop) break;
          job.step = 'Deleting ' + (i + 1) + ' of ' + items.length;
          try {
            await deleteOne(items[i]);
            done.push({ day: items[i].day, ok: true });
          } catch (e) {
            await closeEntryBox();
            if (job.stop) break;
            done.push({ day: items[i].day, ok: false, why: (e && e.message) || String(e) });
          }
        }
      } finally {
        await closeEntryBox();
        job.step = 'Back to the week';
        await showList();
      }
      return { done: done, stopped: !!job.stop };
    }
  };
  function startJob(name, argsJson) {
    if (!job.done) return 'busy';
    var fn = JOBS[name];
    if (!fn) return 'no-job';
    var args = {};
    try { args = JSON.parse(argsJson || '{}'); } catch (e) { return 'bad-args'; }
    job = { id: job.id + 1, done: false, step: 'Starting', result: null, error: '' };
    var mine = job;
    fn(args).then(function (r) { mine.result = r; mine.done = true; })
      .catch(function (e) {
        mine.error = (e && e.message) || String(e);
        /* Leave nothing half-filled: close the form without creating. */
        cancelForm().then(closeEntryBox).then(function () { mine.done = true; }, function () { mine.done = true; });
      });
    return 'started:' + job.id;
  }

  window.__pso = {
    v: VERSION,
    state: function () { return JSON.stringify(readState()); },
    stopJob: function () { if (!job.done) job.stop = true; return 'ok'; },

    login: function (email, password) {
      var pw = document.querySelector('input[type="password"]');
      if (!pw) return 'no-form';
      var inputs = Array.prototype.slice.call(document.querySelectorAll('input')).filter(visible);
      var em = document.querySelector('input[type="email"]') ||
        inputs.filter(function (i) { return i !== pw && /text|email|^$/.test(i.type || ''); })[0];
      if (!em) return 'no-email-box';
      em.focus(); setNative(em, email);
      pw.focus(); setNative(pw, password);
      var b = button(/Login|Log in|Sign in/i);
      if (!b) return 'no-button';
      clickEl(b);
      return 'ok';
    },

    openTimesheets: function () {
      if (location.pathname.indexOf('/timesheets/') >= 0) {
        if (!/\/list\/?$/.test(location.pathname)) {
          var lb = button(/^List$/);
          if (lb) clickEl(lb);
        }
        return 'there';
      }
      var menu = byText('[role=menuitem],a,button,li,span,div', /^Time & Expenses$/)[0];
      if (!menu) return 'no-menu';
      clickEl(menu);
      setTimeout(function () {
        var item = byText('a,li,span,div,button,[role=menuitem]', /^My Timesheets?$/)[0] ||
          byText('a,li,span,div,button,[role=menuitem]', /^Timesheets?$/)[0];
        if (item) clickEl(item);
      }, 500);
      return 'clicked';
    },

    week: function (dir) {
      var w = byText('div,span,p,h1,h2,h3,h4', /^Week \d+$/)[0];
      if (!w) return 'no-week';
      var box = w.parentElement;
      while (box && box.querySelectorAll('button').length < 2) box = box.parentElement;
      if (!box) return 'no-arrows';
      var bs = box.querySelectorAll('button');
      clickEl(dir < 0 ? bs[0] : bs[bs.length - 1]);
      return 'ok';
    },

    setCell: function (rowIdx, dayIdx, value) {
      var r = rows()[rowIdx];
      if (!r) return 'no-row';
      var cell = dayCells(r)[dayIdx];
      if (!cell) return 'no-cell';
      var inp = cell.querySelector('input');
      if (!inp) return 'no-input';
      if (inp.disabled || inp.readOnly) return 'locked';
      clickEl(inp);
      inp.focus();
      setNative(inp, value);
      inp.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', keyCode: 13, bubbles: true }));
      inp.dispatchEvent(new KeyboardEvent('keyup', { key: 'Enter', code: 'Enter', keyCode: 13, bubbles: true }));
      inp.blur();
      inp.dispatchEvent(new FocusEvent('focusout', { bubbles: true }));
      return 'ok';
    },

    job: startJob,
    jobStatus: function () { return JSON.stringify(job); },
    form: function () { return JSON.stringify(readForm()); },
    kinds: function () { return JSON.stringify(KINDS); },

    press: function (name) {
      var map = {
        add: /^\W*(Add new line|Add first line)$/i,
        copy: /^\W*(Copy previous week|Copy last week.s timesheets)$/i,
        planning: /^\W*Retrieve planning$/i
      };
      var b = button(map[name] || /^$/);
      if (!b) return 'no-button';
      clickEl(b);
      return 'ok';
    }
  };
})();
