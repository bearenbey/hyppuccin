/* Dark websites. The button tells every page which you'd like (prefers-color-scheme), and a site
 * with a dark version of its own shows it. One that stays light is recoloured by SCRIPT, which
 * runs in every page: light backgrounds go dark, and text and lines follow until they can
 * be read. Pictures, videos and backgrounds with a picture are never touched, nor is a page
 * that's dark already. It works on colours one by one, not on the page as a whole, and lets
 * go of them all when pages are light again. */
namespace Dark {
    public void tell (bool dark) {
        Gtk.Settings.get_default ().gtk_interface_color_scheme = dark ? Gtk.InterfaceColorScheme.DARK
                                                                      : Gtk.InterfaceColorScheme.LIGHT;
    }

    /* A world of its own: the page's scripts don't see this one's names. */
    public void put_in (WebKit.UserContentManager m) {
        m.add_script (new WebKit.UserScript.for_world (SCRIPT, WebKit.UserContentInjectedFrames.ALL_FRAMES,
                                                       WebKit.UserScriptInjectionTime.START, "hyppuccin", null, null));
    }

    const string SCRIPT = """(() => {
  'use strict';
  const wants = matchMedia('(prefers-color-scheme: dark)');
  const NAMES = ['hyp-b', 'hyp-g', 'hyp-c', 'hyp-l', 'hyp-f', 'hyp-s'];
  const PROPS = {'hyp-b': 'background-color', 'hyp-g': 'background-image', 'hyp-c': 'color',
                 'hyp-l': 'border-color', 'hyp-f': 'fill', 'hyp-s': 'stroke'};
  const SKIP = new Set(['SCRIPT', 'STYLE', 'LINK', 'META', 'HEAD', 'TITLE', 'NOSCRIPT', 'TEMPLATE', 'BR', 'SOURCE', 'TRACK',
                        'IMG', 'PICTURE', 'VIDEO', 'CANVAS', 'IFRAME', 'OBJECT', 'EMBED', 'AUDIO']);
  let sheet = null, quiet = null, painted = false, whole = true, waiting = false, pause = 0;
  const numbers = new Map(), under = new WeakMap(), seen = new WeakSet(), queue = new Set(), colours = new Map();

  // ── Colours: [r, g, b, a], each 0 to 1 ──

  let brush = null;
  function read(text) {
    let c = colours.get(text);
    if (c) return c;
    const m = /^rgba?\(([\d.]+), ([\d.]+), ([\d.]+)(?:, ([\d.]+))?\)$/.exec(text);
    if (m) {
      c = [m[1] / 255, m[2] / 255, m[3] / 255, m[4] === undefined ? 1 : +m[4]];
    } else {   // oklch() and the like: painted, and looked at
      if (!brush) {
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 1;
        brush = canvas.getContext('2d', {willReadFrequently: true});
      }
      brush.clearRect(0, 0, 1, 1);
      brush.fillStyle = 'rgba(0,0,0,0)';
      brush.fillStyle = text;
      brush.fillRect(0, 0, 1, 1);
      c = Array.from(brush.getImageData(0, 0, 1, 1).data, v => v / 255);
    }
    colours.set(text, c);
    return c;
  }
  const write = c => `rgba(${c.slice(0, 3).map(v => Math.round(v * 255)).join(',')},${+c[3].toFixed(3)})`;
  function hsl([r, g, b]) {
    const hi = Math.max(r, g, b), lo = Math.min(r, g, b), l = (hi + lo) / 2, d = hi - lo;
    if (!d) return [0, 0, l];
    const h = hi === r ? (g - b) / d + (g < b ? 6 : 0) : hi === g ? (b - r) / d + 2 : (r - g) / d + 4;
    return [h / 6, d / (1 - Math.abs(2 * l - 1)), l];
  }
  function rgb(h, s, l, a) {
    const f = n => {
      const k = (n + h * 12) % 12;
      return l - s * Math.min(l, 1 - l) * Math.max(-1, Math.min(k - 3, 9 - k, 1));
    };
    return [f(0), f(8), f(4), a];
  }
  function light(c) {
    const f = v => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
    return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2]);
  }
  function contrast(a, b) {
    const x = light(a), y = light(b);
    return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
  }
  const over = (c, below) => [0, 1, 2].map(i => c[i] * c[3] + below[i] * (1 - c[3])).concat(1);

  /* A light background, dark; one that's dark or a strong colour (a button) stays. */
  function darker(c) {
    const [h, s, l] = hsl(c);
    if (l <= 0.42 || (s > 0.45 && l < 0.68)) return c;
    return rgb(h, Math.min(s, 0.35), 0.11 + (1 - l) * 0.45, c[3]);
  }
  /* Text that can't be read on what's now under it, moved until it can; its hue stays. */
  function readable(c, below, enough) {
    if (contrast(over(c, below), below) >= enough) return c;
    const up = light(below) < 0.18, a = Math.max(c[3], 0.75);
    let [h, s, l] = hsl(c);
    l = up ? Math.max(l, 1 - l) - 0.1 : Math.min(l, 1 - l);
    for (let i = 0; i < 20; i++) {
      const n = rgb(h, Math.min(s, 0.9), Math.max(0, Math.min(1, l)), a);
      if (contrast(over(n, below), below) >= enough + 0.5) return n;
      l += up ? 0.05 : -0.05;
    }
    return up ? [0.92, 0.92, 0.92, a] : [0.07, 0.07, 0.07, a];
  }
  function line(c) {
    const [h, s, l] = hsl(c);
    return c[3] < 0.05 || l <= 0.4 || (s > 0.45 && l < 0.68) ? c : rgb(h, Math.min(s, 0.3), 0.2 + (1 - l) * 0.3, c[3]);
  }

  // ── Painting: an attribute on the element, and a rule for it in a sheet of our own ──

  function start() {
    if (sheet) return;
    sheet = new CSSStyleSheet();
    sheet.insertRule('@media screen { html[hyp-on] { color-scheme: dark !important; } }');
    quiet = new CSSStyleSheet();   // while colours are read: one that's fading isn't its own
    quiet.insertRule('*, *::before, *::after { transition: none !important; }');
    quiet.disabled = true;
  }
  function join(root) {
    if (!root.adoptedStyleSheets.includes(sheet)) root.adoptedStyleSheets = [...root.adoptedStyleSheets, sheet, quiet];
    if (!seen.has(root)) {
      seen.add(root);
      watcher.observe(root, WATCH);
    }
  }
  function paint(el, name, value) {
    const key = name + value;
    let n = numbers.get(key);
    if (n === undefined) {
      n = numbers.size;
      numbers.set(key, n);
      sheet.insertRule(`@media screen { [${name}="${n}"]:not(#_#_#_#_) { ${PROPS[name]}: ${value} !important; } }`, sheet.cssRules.length);
    }
    el.setAttribute(name, n);
  }
  function clean(el) {
    for (const n of NAMES) if (el.hasAttribute(n)) el.removeAttribute(n);
  }

  function gather(el, list) {
    if (SKIP.has(el.tagName)) return;
    list.push(el);
    if (el.shadowRoot) {
      join(el.shadowRoot);
      for (const c of el.shadowRoot.children) gather(c, list);
    }
    for (const c of el.children) gather(c, list);
  }
  const above = el => el.parentElement || (el.getRootNode() instanceof ShadowRoot ? el.getRootNode().host : null);

  /* Is the page dark by itself? Asked with our colours off, or they'd be the answer. */
  function dark() {
    const html = document.documentElement, body = document.body;
    quiet.disabled = false;
    sheet.disabled = true;
    const solid = el => {
      const c = read(getComputedStyle(el).backgroundColor);
      return c[3] > 0.5 ? c : null;
    };
    let c = (body && solid(body)) || solid(html);
    if (!c && body) {   // a page in a box: what's in the middle of it
      for (let el = document.elementFromPoint(innerWidth / 2, innerHeight / 2); el && !c; el = above(el))
        c = solid(el);
    }
    const is = c ? light(c) < 0.18 : /dark/.test(getComputedStyle(html).colorScheme);
    sheet.disabled = false;
    getComputedStyle(html).color;
    quiet.disabled = true;
    return is;
  }

  function look(el) {
    const s = getComputedStyle(el);
    const v = {el, b: s.backgroundColor, g: s.backgroundImage, c: s.color, svg: el instanceof SVGElement};
    v.cut = (s.maskImage || s.webkitMaskImage || 'none') !== 'none';   // an icon cut out of its background
    if (v.svg) {
      v.f = s.fill;
      v.s = s.stroke;
      if (el.tagName === 'svg') v.size = Math.max(parseFloat(s.width) || 0, parseFloat(s.height) || 0);
    } else {
      if (v.g !== 'none' && v.g.includes('url(')) v.big = el.offsetWidth > 64 && el.offsetHeight > 64;
      const w = [s.borderTopWidth, s.borderRightWidth, s.borderBottomWidth, s.borderLeftWidth];
      if (w.some(x => x !== '0px'))
        v.l = [s.borderTopColor, s.borderRightColor, s.borderBottomColor, s.borderLeftColor];
    }
    return v;
  }

  const PAGE = [0.11, 0.11, 0.11, 1], WHITE = [1, 1, 1, 1], before = new WeakMap();
  function recolour(v) {
    const el = v.el, up = above(el);
    let below = up ? under.get(up) : PAGE;   // null: a picture, and what's on it is left alone
    if (below === undefined) below = PAGE;
    let was = (up && before.get(up)) || WHITE;   // what the page itself had there
    const b = read(v.b);
    if (v.g !== 'none' && v.big) {
      under.set(el, null);
      return;
    }
    if (v.cut) {
      const n = below && b[3] > 0.05 ? readable(b, below, 3) : b;
      if (n !== b) paint(el, 'hyp-b', write(n));
    } else if (b[3] > 0.02) {
      const n = darker(b);
      was = over(b, was);
      if (n !== b) paint(el, 'hyp-b', write(n));
      if (below || n[3] > 0.6) below = over(n, below || PAGE);
    }
    if (v.g !== 'none' && !v.g.includes('url(') && /gradient/.test(v.g)) {
      let first = null;
      const g = v.g.replace(/(?:rgba?|color|oklch|oklab|lab|lch)\([^()]*\)/g, t => {
        const c = read(t), n = darker(c);
        if (!first && c[3] > 0.5) first = n;
        return n === c ? t : write(n);
      });
      if (g !== v.g) paint(el, 'hyp-g', g);
      if (first) below = over(first, below || PAGE);
    }
    under.set(el, below);
    before.set(el, was);
    if (!below) return;
    const c = read(v.c);   // no harder to read than the page meant it to be, and that's enough
    const n = readable(c, below, Math.min(4.5, Math.max(1.5, contrast(over(c, was), was))));
    if (n !== c) paint(el, 'hyp-c', write(n));
    if (v.l) {
      const l = v.l.map(x => write(line(read(x)))).join(' ');
      if (l !== v.l.map(x => write(read(x))).join(' ')) paint(el, 'hyp-l', l);
    }
    if (v.svg) {   // a small one is an icon; a bigger one is a picture
      const own = el.tagName === 'svg' ? v.size <= 64 : icons.has(up);
      if (!own) return;
      icons.add(el);
      for (const [k, name] of [[v.f, 'hyp-f'], [v.s, 'hyp-s']]) {
        if (!k || k === 'none' || k.startsWith('url')) continue;
        const o = read(k);
        if (o[3] < 0.05) continue;
        const m = readable(o, below, 3);
        if (m !== o) paint(el, name, write(m));
      }
    }
  }
  const icons = new WeakSet();

  function letGo() {
    if (!painted) return;
    painted = false;
    const all = [];
    if (document.documentElement) gather(document.documentElement, all);
    all.forEach(clean);
    document.documentElement.removeAttribute('hyp-on');
  }

  function pass() {
    waiting = false;
    const html = document.documentElement;
    if (!html) return ask();
    if (!wants.matches) {
      queue.clear();
      whole = true;
      return letGo();
    }
    const began = performance.now();
    start();
    join(document);
    if (whole) {
      if (dark()) {
        whole = false;
        queue.clear();
        return letGo();
      }
      queue.clear();
      queue.add(html);
      html.setAttribute('hyp-on', '');
      painted = true;
      whole = false;
    } else if (!painted) {
      queue.clear();
      return;
    }
    const list = [];
    for (const el of queue) {
      if (!el.isConnected) continue;
      let p = above(el);
      while (p && !queue.has(p)) p = above(p);
      if (!p) gather(el, list);
    }
    queue.clear();
    if (!list.length) return;
    quiet.disabled = false;
    list.forEach(clean);
    list.map(look).forEach(recolour);
    getComputedStyle(list[list.length - 1]).color;   // settled before fades are back
    quiet.disabled = true;
    pause = Math.min(1500, (performance.now() - began) * 5);   // a heavy page gets time to breathe
  }

  let last = 0;
  function ask(all) {
    if (all) whole = true;
    if (waiting) return;
    waiting = true;
    let done = false;
    const go = () => {
      if (done) return;
      done = true;
      last = performance.now();
      pass();
    };
    const wait = last + pause - performance.now();
    if (pause > 60 && wait > 0) {
      setTimeout(go, wait);
    } else {
      requestAnimationFrame(go);   // before it's drawn; the timer is for a page out of sight
      setTimeout(go, 250);
    }
  }

  const WATCH = {childList: true, subtree: true, attributes: true, attributeOldValue: true,
                 attributeFilter: ['class', 'style', 'bgcolor', 'data-theme', 'data-color-mode', 'data-mode']};
  const watcher = new MutationObserver(changes => {
    if (!wants.matches) return;
    let some = false;
    for (const m of changes) {
      const el = m.target;
      if (m.type === 'childList') {
        for (const n of m.addedNodes) {
          if (n.nodeType !== 1) continue;
          if (n.tagName === 'STYLE' || n.tagName === 'BODY') whole = true;
          queue.add(n);
          some = true;
        }
        if (el.tagName === 'STYLE') whole = some = true;
      } else if (m.attributeName === 'style' && !/color|background|fill|stroke|border/.test(m.oldValue + el.getAttribute('style'))) {
        continue;   // moved, not coloured
      } else if (el === document.documentElement || el === document.body) {
        whole = some = true;
      } else {
        queue.add(el);
        some = true;
      }
    }
    if (some) ask();
  });
  seen.add(document);
  watcher.observe(document, WATCH);
  document.addEventListener('load', e => {
    if (e.target && e.target.tagName === 'LINK') ask(true);
  }, true);
  document.addEventListener('DOMContentLoaded', () => ask(true));
  addEventListener('load', () => ask(true));
  addEventListener('pageshow', () => ask(true));
  wants.addEventListener('change', () => ask(true));
  ask(true);
})();
""";
}
