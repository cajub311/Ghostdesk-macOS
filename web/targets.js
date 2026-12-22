// Viewport CSS pixels. The ink layer disables its own hit testing during lookup.
globalThis.gdeskTargets = (box, tip) => {
  const coords = (v, n) => Array.isArray(v) && v.length === n && v.every(Number.isFinite);
  if (!coords(box, 4) || (tip != null && !coords(tip, 2))) return [];
  const [x, y, w, h] = box;
  const [cx, cy] = tip || [x + w / 2, y + h / 2];
  const rx = tip ? 0 : Math.abs(w) / 2, ry = tip ? 0 : Math.abs(h) / 2;
  if (cx + rx < 0 || cy + ry < 0 || cx - rx >= innerWidth || cy - ry >= innerHeight) return [];

  const fields = 'input,select,textarea,option,output,iframe,frame,object,embed,' +
    '[contenteditable],[role=textbox i],[role=searchbox i],[role=combobox i],[role=spinbutton i],' +
    '[aria-label*="password" i],[data-private],[data-sensitive],[data-gdesk-ink]';
  // A mark on a private field must not be mistaken for the button right beside it.
  if (document.elementFromPoint(cx, cy)?.closest(fields)) return [];
  const skip = fields + ',script,style,template,noscript,canvas,[hidden],[inert],[aria-hidden=true i]';
  const action = 'a,button,summary,[role=button],[role=link],[role=menuitem],[role=tab]';
  const prose = 'h1,h2,h3,h4,h5,h6,[role=heading],p,figcaption,li,td,th';
  const visible = new Map();
  function allowed(el, depth = 0) {
    if (!el) return true;
    if (depth > 100) return false;
    if (visible.has(el)) return visible.get(el);
    const s = getComputedStyle(el);
    const ok = !el.matches(skip) && !el.isContentEditable && s.display !== 'none' &&
      s.visibility === 'visible' && s.opacity !== '0' && s.contentVisibility !== 'hidden' &&
      (!s.webkitTextSecurity || s.webkitTextSecurity === 'none') && allowed(el.parentElement, depth + 1);
    visible.set(el, ok);
    return ok;
  }

  // Sample the mark and a narrow margin. This finds both sides of a gap without
  // scanning every element on a long feed. Always probe the exact arrow tip.
  const candidates = new Set();
  function probe(a, b) {
    const hit = document.elementFromPoint(a, b);
    if (!hit || !allowed(hit) || hit === document.body || hit === document.documentElement) return;
    const el = hit.closest(action) || hit.closest('img,' + prose) || hit;
    candidates.add(el);
  }
  probe(cx, cy);
  const dx = Math.max(28, rx + 10), dy = Math.max(28, ry + 10);
  const cols = Math.min(4, Math.ceil(dx / 36)), rows = Math.min(6, Math.ceil(dy / 14));
  for (let i = -cols; i <= cols; i++) for (let j = -rows; j <= rows; j++) {
    if (i * i / (cols * cols) + j * j / (rows * rows) <= 1 && (i || j))
      probe(cx + dx * i / cols, cy + dy * j / rows);
  }

  const results = [], range = document.createRange();
  for (const el of candidates) {
    const clickable = el.matches(action);
    const group = clickable || el.matches(prose);
    let distance = Infinity, text = '', budget = 120;
    function measure(rect, owner) {
      const l = Math.max(0, rect.left), r = Math.min(innerWidth, rect.right);
      const t = Math.max(0, rect.top), b = Math.min(innerHeight, rect.bottom);
      if (r - l <= 1 || b - t <= 1) return false;
      const hit = document.elementFromPoint((l + r) / 2, (t + b) / 2);
      if (!hit || !owner.contains(hit) || !allowed(hit)) return false;
      const ax = Math.max(0, l - cx, cx - r), ay = Math.max(0, t - cy, cy - b);
      if (Math.hypot(ax / dx, ay / dy) <= 1) distance = Math.min(distance, Math.hypot(ax, ay));
      return true;
    }
    // Read only rendered text nodes. A button or paragraph can contain an
    // invisible description, an editor, or even a script alongside its label.
    function read(node) {
      if (--budget < 0 || text.length > 220) return;
      if (node.nodeType === Node.TEXT_NODE) {
        const style = getComputedStyle(node.parentElement);
        if (/^rgba\(.+, 0\)$/.test(style.webkitTextFillColor || style.color)) return;
        range.setStart(node, 0);
        range.setEnd(node, Math.min(node.length, 220));
        let rendered = false;
        for (const rect of range.getClientRects()) {
          if (rect.width <= 1 || rect.height <= 1) continue;
          // A visible first line cannot vouch for text clipped below it.
          if (!measure(rect, node.parentElement)) return;
          rendered = true;
        }
        if (rendered) text += ' ' + range.toString();
      } else if (node.nodeType === Node.ELEMENT_NODE && allowed(node)) {
        if (node.matches('img')) {
          if (measure(node.getBoundingClientRect(), node)) text += ' ' + node.alt.slice(0, 220);
        } else if (node === el || (group && !node.matches(action))) {
          for (const child of node.childNodes) {
            read(child);
            if (budget <= 0 || text.length > 220) break;
          }
        }
      }
    }
    if (clickable) measure(el.getBoundingClientRect(), el);
    read(el);
    const label = text.replace(/(?:\b\w+:\/\/|\bwww\.|\b(?:mailto|data|javascript):|\S+\?\S*=)\S*/gi, '')
      .replace(/[\s\p{Cc}\p{Bidi_Control}]+/gu, ' ').trim().slice(0, 180);
    if (label && Number.isFinite(distance)) results.push({el, label, distance: Math.round(distance)});
  }

  // Prefer unique, ordinary IDs. For opaque or duplicate IDs use a structural
  // selector so no URLs, access tokens or form values enter a selector.
  const out = [], seen = new Set();
  for (const {el, label, distance} of results.sort((a, b) => a.distance - b.distance)) {
    const key = label.toLowerCase();
    if (seen.has(key) || (out.length && distance > out[0].distance + Math.max(12, rx, ry))) continue;
    const tag = el.localName;
    if (!/^[a-z][a-z0-9-]{0,39}$/i.test(tag)) continue;
    seen.add(key);
    const id = /^[a-z][\w-]{0,39}$/i.test(el.id) && !/token|secret|passw|session|auth|csrf|[a-z0-9]{24}/i.test(el.id)
      && document.querySelectorAll('#' + el.id).length === 1 ? el.id : '';
    let path = id ? '#' + id : '';
    if (!id) {
      const parts = [];
      for (let e = el; e && e.parentElement; e = e.parentElement) {
        let n = 1;
        for (let sibling = e.previousElementSibling; sibling; sibling = sibling.previousElementSibling) n++;
        parts.unshift(':nth-child(' + n + ')');
      }
      path = [':root', ...parts].join('>');
      if (path.length > 1200) path = '';
    }
    out.push({label, distance, tag, id, path});
    if (out.length === 3) break;
  }
  return out;
};
