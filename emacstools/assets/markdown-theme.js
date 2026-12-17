(function () {
  'use strict';
  // Native radio controls and CSS switch colors even if scripts are blocked.
  // JavaScript remembers the choice and hides the control while scrolled.
  var key = 'emacs-markdown-theme';
  function install() {
    var controls = document.querySelectorAll('#emacs-markdown-theme-chooser');
    if (!controls.length) return;
    var chooser = controls[0];
    for (var i = 1; i < controls.length; i++) controls[i].remove();
    if (chooser.parentNode !== document.body) document.body.appendChild(chooser);
    var selected = window.emacsMarkdownThemeSelection || 'dark';
    try {
      var saved = window.localStorage.getItem(key);
      if (saved === 'dark' || saved === 'light') selected = saved;
    } catch (_) {}
    function apply(theme) {
      window.emacsMarkdownThemeSelection = theme;
      document.documentElement.setAttribute('data-emacs-markdown-theme', theme);
      chooser.querySelectorAll('input').forEach(function (input) {
        input.checked = input.value === theme;
      });
    }
    apply(selected);
    if (!window.emacsMarkdownThemeUpdateVisibility) {
      window.emacsMarkdownThemeUpdateVisibility = function () {
        var control = document.getElementById('emacs-markdown-theme-chooser');
        if (control) {
          control.hidden = (window.scrollY || document.documentElement.scrollTop || 0) > 0;
        }
      };
      window.addEventListener('scroll', window.emacsMarkdownThemeUpdateVisibility, {passive: true});
    }
    window.emacsMarkdownThemeUpdateVisibility();
    if (!chooser.emacsThemeInstalled) {
      chooser.addEventListener('change', function (event) {
        if (event.target.type !== 'radio') return;
        apply(event.target.value);
        try { window.localStorage.setItem(key, event.target.value); } catch (_) {}
      });
      chooser.emacsThemeInstalled = true;
    }
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', install, {once: true});
  } else {
    install();
  }
}());

// GTK/WebKit can consume wheel events before Emacs sees its mode keymap.
// Handle that path inside the page; the native Emacs zoom keys remain usable.
(function () {
  'use strict';
  if (window.emacsMarkdownPageZoom) return;
  var root = document.documentElement;
  var original = root.style.zoom;
  var base = parseFloat(window.getComputedStyle(root).zoom) || 1;
  var amount = 1;
  function reset() { amount = 1; root.style.zoom = original; }
  function change(delta) {
    amount = Math.round(Math.max(0.1, Math.min(4, amount + delta)) * 100) / 100;
    root.style.zoom = String(base * amount);
  }
  window.emacsMarkdownPageZoom = {reset: reset};
  document.addEventListener('wheel', function (event) {
    if (!event.ctrlKey || event.altKey || event.metaKey || !event.deltaY) return;
    event.preventDefault();
    event.stopPropagation();
    change(event.deltaY < 0 ? 0.1 : -0.1);
  }, {capture: true, passive: false});
  // External browsers retain their usual Ctrl+0 action as well as clearing
  // the in-page fallback. Emacs's plain 0 key calls reset through Lisp.
  document.addEventListener('keydown', function (event) {
    if ((event.ctrlKey || event.metaKey) && event.key === '0') reset();
  });
}());

// Shared by Livedown and standalone exports. Reinstalling this script during a
// live update must not create another observer or another set of library loads.
(function () {
  'use strict';
  if (window.emacsMarkdownRendering) {
    window.emacsMarkdownRendering();
    return;
  }
  var libraries = {};
  var serial = 0;
  var d2Views = new Set();
  function script(url) {
    return new Promise(function (resolve, reject) {
      var element = document.createElement('script');
      element.src = url;
      element.onload = resolve;
      element.onerror = function () { reject(new Error('Cannot load ' + url)); };
      document.head.appendChild(element);
    });
  }
  function library(name) {
    if (!libraries[name]) {
      if (name === 'mermaid') {
        libraries[name] = import('https://cdn.jsdelivr.net/npm/mermaid@12.3.0/dist/mermaid.esm.min.mjs')
          .then(function (module) { return module.default; });
      } else if (name === 'd2') {
        // The official bundle embeds WASM and starts its own module worker;
        // diagram source stays in this browser, with no rendering service.
        libraries[name] = import('https://cdn.jsdelivr.net/npm/@d2lang/d2@0.4.0/dist/browser/index.js')
          .then(function (module) {
            // A data-URL module bootstrap also works for exported file://
            // pages, where the package's default blob module worker fails.
            var bootstrap = 'import "https://cdn.jsdelivr.net/npm/@d2lang/d2@0.4.0/dist/browser/worker.js";';
            return new module.D2({workerURL: 'data:text/javascript;charset=utf-8,' + encodeURIComponent(bootstrap)});
          });
      } else if (name === 'math') {
        var css = document.createElement('link');
        css.rel = 'stylesheet';
        css.href = 'https://cdn.jsdelivr.net/npm/katex@0.16.25/dist/katex.min.css';
        document.head.appendChild(css);
        libraries[name] = script('https://cdn.jsdelivr.net/npm/katex@0.16.25/dist/katex.min.js')
          .then(function () {
            return script('https://cdn.jsdelivr.net/npm/katex@0.16.25/dist/contrib/auto-render.min.js');
          }).then(function () { return window.katex; });
      } else {
        // Livedown owns an older hljs with highlightBlock; keep it available
        // for its socket update callback after loading our newer highlighter.
        var previousHighlighter = window.hljs;
        libraries[name] = script('https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.11.1/highlight.min.js')
          .then(function () {
            var highlighter = window.hljs;
            if (previousHighlighter) window.hljs = previousHighlighter;
            return highlighter;
          });
      }
    }
    return libraries[name];
  }
  function theme() {
    return document.documentElement.getAttribute('data-emacs-markdown-theme') || 'dark';
  }
  var d2DarkPalette = {
    n1: '#e6edf3', n2: '#c9d1d9', n3: '#9da7b3', n4: '#6e7681',
    n5: '#30363d', n6: '#161b22', n7: '#0d1117',
    b1: '#79c0ff', b2: '#58a6ff', b3: '#388bfd',
    b4: '#1f3a5b', b5: '#182d44', b6: '#162b45',
    aa2: '#d2a8ff', aa4: '#3c2b54', aa5: '#2c2140',
    ab4: '#d29922', ab5: '#332819'
  };
  function d2DarkColor(value, role) {
    if (typeof value !== 'string') return value;
    // Theme tokens, transparent fills, gradients and external resources keep
    // their D2 meaning. Adapt concrete CSS colors without editing the source.
    var match = value.match(/^#([0-9a-f]{6}|[0-9a-f]{3})$/i);
    var named = {white: 'ffffff', black: '000000'};
    var hex = match ? match[1] : named[value.toLowerCase()];
    if (!hex) return value;
    if (hex.length === 3) hex = hex.replace(/./g, function (c) { return c + c; });
    var rgb = [0, 2, 4].map(function (i) { return parseInt(hex.slice(i, i + 2), 16) / 255; });
    var linear = rgb.map(function (c) { return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4); });
    var luminance = linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722;
    if (role === 'color') return luminance < 0.35 ? d2DarkPalette.n1 : value;
    if (role === 'fill' && luminance < 0.1) return value;
    var max = Math.max.apply(null, rgb), min = Math.min.apply(null, rgb), delta = max - min;
    var hue = delta === 0 ? 0 : (max === rgb[0] ? (rgb[1] - rgb[2]) / delta :
      max === rgb[1] ? (rgb[2] - rgb[0]) / delta + 2 : (rgb[0] - rgb[1]) / delta + 4) * 60;
    if (hue < 0) hue += 360;
    var pair = delta < 0.08 ? ['#161b22', '#8b949e'] :
      hue < 15 || hue >= 330 ? ['#351b24', '#f0889d'] :
      hue < 70 ? ['#332819', '#d29922'] :
      hue < 165 ? ['#142d23', '#56d364'] :
      hue < 200 ? ['#12313a', '#56d4dd'] :
      hue < 260 ? ['#162b45', '#79c0ff'] : ['#2c2140', '#d2a8ff'];
    return role === 'fill' ? pair[0] : pair[1];
  }
  function d2DarkDiagram(value) {
    if (!value || typeof value !== 'object') return;
    Object.keys(value).forEach(function (key) {
      if (key === 'fill' || key === 'stroke' || key === 'color' || key === 'labelFill') {
        value[key] = d2DarkColor(value[key], key === 'labelFill' ? 'fill' : key);
      } else if (typeof value[key] === 'object') { d2DarkDiagram(value[key]); }
    });
  }
  function d2FontOverrides(diagram) {
    var lines = [];
    // D2's default small connection labels are 13px. Larger node and
    // container labels get a modest 1px increase instead of doubling.
    (diagram.shapes || []).concat(diagram.connections || []).forEach(function (item) {
      if (!item.label || !(item.fontSize > 0)) return;
      var size = item.fontSize <= 13 ? item.fontSize * 2 : item.fontSize + 1;
      lines.push(item.id + '.style.font-size: ' + size);
    });
    return lines.join('\n');
  }
  function d2Viewer(host, picture, state, expanded) {
    // Keep an immutable SVG size. Some WebKit versions report SVG image
    // intrinsic sizes differently after CSS scaling; Fit must not feed that
    // displayed size back into the next calculation.
    var nativeWidth = Number(picture.dataset.d2Width) || picture.naturalWidth;
    var nativeHeight = Number(picture.dataset.d2Height) || picture.naturalHeight;
    var tools = document.createElement('div');
    tools.className = 'emacs-d2-tools';
    tools.setAttribute('role', 'group');
    tools.setAttribute('aria-label', 'Diagram view');
    var viewport = document.createElement('div');
    viewport.className = 'emacs-d2-viewport';
    viewport.tabIndex = 0;
    viewport.setAttribute('aria-label', 'D2 diagram; scroll or drag to pan');
    var canvas = document.createElement('div');
    canvas.className = 'emacs-d2-canvas';
    canvas.appendChild(picture);
    viewport.appendChild(canvas);
    host.appendChild(tools);
    host.appendChild(viewport);
    var percent = document.createElement('span');
    percent.className = 'emacs-d2-percent';
    var scale = 1;
    function update() {
      if (window.matchMedia('print').matches || !host.isConnected || !nativeWidth || !viewport.clientWidth) return;
      scale = state.fit ? Math.min(1, viewport.clientWidth / nativeWidth) : state.scale;
      state.scale = scale;
      picture.style.width = (nativeWidth * scale) + 'px';
      var label = Math.round(scale * 100) + '%';
      if (percent.textContent !== label) percent.textContent = label;
      viewport.classList.toggle('emacs-d2-can-pan',
        nativeWidth * scale > viewport.clientWidth + 1 ||
        nativeHeight * scale > viewport.clientHeight + 1);
    }
    function zoom(value) {
      var x = (viewport.scrollLeft + viewport.clientWidth / 2) / scale;
      var y = (viewport.scrollTop + viewport.clientHeight / 2) / scale;
      state.fit = false;
      state.scale = Math.max(0.01, Math.min(4, value));
      update();
      viewport.scrollLeft = x * scale - viewport.clientWidth / 2;
      viewport.scrollTop = y * scale - viewport.clientHeight / 2;
    }
    function button(label, title, action) {
      var control = document.createElement('button');
      control.type = 'button';
      control.textContent = label;
      control.title = title;
      control.setAttribute('aria-label', title);
      control.addEventListener('click', action);
      tools.appendChild(control);
    }
    button('Fit', 'Fit diagram to width', function () {
      state.fit = true; update(); viewport.scrollLeft = 0; viewport.scrollTop = 0;
    });
    button('100%', 'Show full-size labels', function () { zoom(1); });
    button('−', 'Zoom out', function () { update(); zoom(scale / 1.25); });
    button('+', 'Zoom in', function () { update(); zoom(scale * 1.25); });
    tools.appendChild(percent);
    if (!expanded) {
      button('Expand', 'Open expanded diagram', function () {
        var dialog = document.createElement('dialog');
        dialog.className = 'emacs-d2-dialog emacs-markdown-d2';
        dialog.setAttribute('aria-label', 'Expanded D2 diagram');
        document.body.appendChild(dialog);
        var view = d2Viewer(dialog, picture.cloneNode(), {fit: true, scale: 1}, true);
        var close = document.createElement('button');
        close.type = 'button'; close.textContent = 'Close';
        close.addEventListener('click', function () { dialog.close(); });
        dialog.querySelector('.emacs-d2-tools').appendChild(close);
        dialog.addEventListener('close', function () {
          view.dispose(); dialog.remove();
        }, {once: true});
        dialog.showModal();
        view.update();
      });
    }
    var drag;
    viewport.addEventListener('pointerdown', function (event) {
      if (event.button !== 0 || event.pointerType !== 'mouse' ||
          !viewport.classList.contains('emacs-d2-can-pan')) return;
      drag = {x: event.clientX, y: event.clientY, left: viewport.scrollLeft, top: viewport.scrollTop};
      viewport.setPointerCapture(event.pointerId);
      viewport.classList.add('emacs-d2-dragging');
      event.preventDefault();
    });
    viewport.addEventListener('pointermove', function (event) {
      if (!drag) return;
      viewport.scrollLeft = drag.left + drag.x - event.clientX;
      viewport.scrollTop = drag.top + drag.y - event.clientY;
    });
    function endDrag() { drag = null; viewport.classList.remove('emacs-d2-dragging'); }
    viewport.addEventListener('pointerup', endDrag);
    viewport.addEventListener('pointercancel', endDrag);
    picture.draggable = false;
    picture.addEventListener('load', update);
    var resize = new ResizeObserver(update);
    resize.observe(viewport);
    update();
    var view = {host: host, update: update, dispose: function () {
      resize.disconnect(); d2Views.delete(view);
    }};
    d2Views.add(view);
    return view;
  }
  function placeOutput(code, output, d2) {
    var details = d2 && code.closest('details');
    if (!details) { code.parentElement.after(output); return false; }
    var sourceOnly = Array.from(details.children).every(function (child) {
      var source = child.tagName === 'PRE' && child.querySelector('code');
      return child.tagName === 'SUMMARY' || source && /(?:language-|lang-)d2\b/i.test(source.className);
    });
    if (sourceOnly) details.classList.add('emacs-d2-source');
    // The picture is always visible; only the editable source stays folded.
    while (details.parentElement.closest('details')) details = details.parentElement.closest('details');
    var anchor = details;
    var previous = details.querySelectorAll('pre > code');
    for (var i = 0; i < previous.length && previous[i] !== code; i++) {
      var sibling = previous[i].emacsRenderOutput;
      if (sibling && sibling.parentElement === details.parentElement) anchor = sibling;
    }
    anchor.after(output);
    return true;
  }
  async function block(code) {
    var language = (code.className.match(/(?:language-|lang-)([\w+-]+)/) || [])[1];
    if (!language) return;
    language = language.toLowerCase();
    var d2 = language === 'd2';
    var diagram = language === 'mermaid' || d2;
    var math = /^(math|latex|tex)$/.test(language);
    var state = diagram ? theme() : 'done';
    if (code.emacsRenderState === state) return;
    code.emacsRenderState = state;
    var pre = code.parentElement;
    if (code.emacsRenderOutput) {
      if (code.emacsRenderOutput.emacsD2Viewer) code.emacsRenderOutput.emacsD2Viewer.dispose();
      code.emacsRenderOutput.remove();
    }
    pre.hidden = false;
    try {
      if (diagram || math) {
        var renderer = await library(diagram ? (d2 ? 'd2' : 'mermaid') : 'math');
        if (!code.isConnected) return;
        var output = document.createElement('div');
        output.className = diagram ? 'emacs-markdown-diagram' : 'emacs-markdown-math';
        if (d2) {
          var compiled = await renderer.compile(code.textContent,
            {layout: 'elk', themeID: state === 'dark' ? 200 : 0, pad: 24});
          var fontOverrides = d2FontOverrides(compiled.diagram);
          if (fontOverrides) {
            // Compile again so D2 measures labels and routes edges at their
            // final sizes; enlarging SVG text afterwards would clip labels.
            compiled = await renderer.compile(code.textContent + '\n\n' + fontOverrides + '\n',
              {layout: 'elk', themeID: state === 'dark' ? 200 : 0, pad: 24});
          }
          var options = Object.assign({}, compiled.renderOptions);
          options.scale = 1;
          if (state === 'dark') {
            d2DarkDiagram(compiled.diagram);
            compiled.diagram.root.fill = d2DarkPalette.n7;
            options.themeOverrides = d2DarkPalette;
          }
          var svg = await renderer.render(compiled.diagram, options);
          // Isolate generated SVG styling/IDs from the surrounding document.
          var picture = document.createElement('img');
          picture.alt = 'D2 diagram';
          var svgRoot = new DOMParser().parseFromString(svg, 'image/svg+xml').documentElement;
          var viewBox = (svgRoot.getAttribute('viewBox') || '').trim().split(/[\s,]+/).map(Number);
          picture.dataset.d2Width = Number(svgRoot.getAttribute('width')) || viewBox[2];
          picture.dataset.d2Height = Number(svgRoot.getAttribute('height')) || viewBox[3];
          picture.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg);
          output.classList.add('emacs-markdown-d2');
          code.emacsD2ViewState = code.emacsD2ViewState || {fit: true, scale: 1};
          output.emacsD2Viewer = d2Viewer(output, picture, code.emacsD2ViewState, false);
        } else if (diagram) {
          renderer.initialize({startOnLoad: false, securityLevel: 'strict',
            layout: 'elk', look: 'classic',
            suppressErrorRendering: true, theme: state === 'dark' ? 'dark' : 'default',
            // Reserve breathing room between wrapped cluster headings
            // and their first row of nodes.
            flowchart: {subGraphTitleMargin: {top: 8, bottom: 32}}});
          var result = await renderer.render('emacs-mermaid-' + (++serial), code.textContent);
          output.innerHTML = result.svg;
        } else {
          renderer.render(code.textContent, output, {displayMode: true, throwOnError: true, trust: false});
        }
        if (!code.isConnected) return;
        var sourceFolded = placeOutput(code, output, d2);
        code.emacsRenderOutput = output;
        pre.hidden = !sourceFolded;
      } else {
        var highlighter = await library('highlight');
        // "shell" commonly labels scripts; highlight.js reserves that alias
        // for sessions with prompts. Use Bash for plain shell-script fences.
        var syntax = language === 'shell' ? 'bash' : language;
        if (!code.isConnected || !highlighter.getLanguage(syntax)) return;
        code.innerHTML = highlighter.highlight(code.textContent, {language: syntax}).value;
        code.classList.add('hljs');
      }
    } catch (error) {
      if (!code.isConnected) return;
      var notice = document.createElement('p');
      notice.className = 'emacs-markdown-render-error';
      notice.textContent = language + ': ' + error.message;
      placeOutput(code, notice, d2);
      code.emacsRenderOutput = notice;
    }
  }
  var busy = false;
  var pending = false;
  async function render() {
    if (!document.body) return;
    d2Views.forEach(function (view) { if (!view.host.isConnected) view.dispose(); });
    if (busy) { pending = true; return; }
    busy = true;
    try {
      // Mermaid's renderer has shared state: render its blocks sequentially.
      var codes = document.querySelectorAll('pre > code');
      for (var i = 0; i < codes.length; i++) await block(codes[i]);
      if (/\$[^$]+\$/.test(document.body.textContent)) {
        try {
          await library('math');
          window.renderMathInElement(document.body, {
            delimiters: [{left: '$$', right: '$$', display: true},
              {left: '$', right: '$', display: false}],
            ignoredTags: ['script', 'noscript', 'style', 'textarea', 'pre', 'code', 'svg', 'annotation'],
            ignoredClasses: ['emacs-markdown-diagram', 'emacs-markdown-math', 'emacs-markdown-render-error'],
            throwOnError: false, trust: false
          });
        } catch (error) { console.warn('Markdown math:', error.message); }
      }
    } finally {
      busy = false;
      if (pending) { pending = false; schedule(); }
    }
  }
  var timer;
  function schedule() {
    clearTimeout(timer);
    timer = setTimeout(render, 80);
  }
  window.emacsMarkdownRendering = schedule;
  function start() {
    window.addEventListener('afterprint', function () {
      d2Views.forEach(function (view) { view.update(); });
    });
    new MutationObserver(schedule).observe(document.body, {childList: true, subtree: true});
    new MutationObserver(schedule).observe(document.documentElement,
      {attributes: true, attributeFilter: ['data-emacs-markdown-theme']});
    schedule();
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', start, {once: true});
  } else { start(); }
}());
