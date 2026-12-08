import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import {verifyReviewRoutes} from './verify-review-routes.mjs';

const gallery = new URL('../gallery/', import.meta.url);
const read = name => readFileSync(new URL(name, gallery), 'utf8');

// This fixture runs the gallery's own handlers. It never loads images or starts a browser.
class Element extends EventTarget {
  constructor(tag) {
    super();
    this.tag = tag;
    this.children = [];
    this.dataset = {};
    this.attributes = new Map();
    this.hidden = false;
    this.open = false;
    this.srcWrites = 0;
    const classes = new Set();
    this.classList = {
      contains: name => classes.has(name),
      remove: name => classes.delete(name),
      toggle(name) {
        if (classes.delete(name)) return false;
        classes.add(name);
        return true;
      },
    };
  }

  setAttribute(name, value) {
    if (name === 'src') this.srcWrites++;
    this.attributes.set(name, String(value));
  }
  getAttribute(name) { return this.attributes.get(name) ?? null; }
  set src(value) { this.setAttribute('src', value); }
  get src() {
    const src = this.getAttribute('src');
    return src === null ? '' : new URL(src, gallery).href;
  }
  replaceChildren(...children) { this.children = children; }
  append(...children) { this.children.push(...children); }
  showModal() { this.open = true; }
  close() { this.open = false; }
  fire(type) {
    const event = new Event(type);
    this.dispatchEvent(event);
    this['on' + type]?.(event);
  }
}

function loadGallery(initialHash = '') {
  const html = read('index.html');
  const scripts = Array.from(html.matchAll(/<script\b[^>]*\bsrc="([^"]+)"[^>]*>/gi), m => m[1]);
  assert.deepEqual(scripts, ['states.js', 'gallery.js']);
  assert.match(html, /<link\b[^>]*href="gallery\.css"/);
  const files = [html, ...scripts.map(read), read('gallery.css')];
  assert.doesNotMatch(files.join('\n'), /<(?:link|script)\b[^>]*(?:href|src)=["'](?:https?:)?\/\/|\bfetch\s*\(|\bXMLHttpRequest\b/i);

  const elements = {};
  for (const [, tag, attrs] of html.matchAll(/<(\w+)\b([^>]*)>/g)) {
    const id = attrs.match(/\bid="([^"]+)"/)?.[1];
    if (!id) continue;
    const el = new Element(tag);
    el.hidden = /\shidden(?:\s|=|$)/.test(attrs);
    elements[id] = el;
  }
  const window = new EventTarget();
  const document = {
    getElementById: id => elements[id],
    createElement: tag => new Element(tag),
  };
  let hash = initialHash;
  const location = {
    get hash() { return hash; },
    set hash(value) {
      const next = value.startsWith('#') ? value : '#' + value;
      if (next === hash) return;
      hash = next;
      window.dispatchEvent(new Event('hashchange'));
    },
  };
  const context = vm.createContext({
    window, document, location,
    Image: class extends Element { constructor() { super('img'); } },
  });
  for (const file of scripts) vm.runInContext(read(file), context, { filename: file });
  function press(key, modifiers = {}) {
    const event = Object.assign(new Event('keydown', { cancelable: true }), { key }, modifiers);
    window.dispatchEvent(event);
    return event.defaultPrevented;
  }
  return { ui: elements, location, document, groups: window.SH, press };
}

function checkZoom(ui, button, img, reference) {
  button.fire('click');
  assert.equal(ui.viewer.open, true);
  assert.equal(ui.enlarged.src, img.src);
  assert.equal(ui.enlarged.alt, img.alt);
  assert.equal(ui.viewerTitle.textContent, img.alt);
  assert.equal(ui.scale.textContent, reference ? '放大检查' : '原始尺寸');
  assert.equal(ui.viewerBody.classList.contains('original'), false);
  ui.scale.fire('click');
  assert.equal(ui.viewerBody.classList.contains('original'), true);
  assert.equal(ui.scale.textContent, '适应窗口');
  ui.scale.fire('click');
  assert.equal(ui.viewerBody.classList.contains('original'), false);
  ui.close.fire('click');
  assert.equal(ui.viewer.open, false);
}

function checkRetry(image, surface, retry) {
  const src = image.getAttribute('src');
  image.fire('error');
  assert.equal(surface.hidden, true);
  assert.equal(retry.hidden, false);
  assert.ok(retry.textContent.includes(src.split('/').at(-1)), src);
  const before = image.srcWrites;
  retry.fire('click');
  assert.ok(image.srcWrites > before, 'retry must request the file again');
  assert.equal(image.getAttribute('src'), src);
  image.fire('load');
  assert.equal(retry.hidden, true);
  assert.equal(surface.hidden, false);
}

export function verifyGallery({ checkSpec, checkRef }) {
  const routes = verifyReviewRoutes(loadGallery);
  const { ui, location, document, groups, press } = loadGallery();
  assert.equal(groups.length, 11);
  assert.equal(ui.navigation.children.length, 11);
  assert.equal(ui.prev.disabled, true);
  assert.match(ui.index.textContent, /^D01-01 /);
  const deepLink = loadGallery('#D07-03');
  assert.match(deepLink.ui.index.textContent, /^D07-03 /);
  assert.equal(deepLink.ui.art.getAttribute('src'), '../boards/spec/D07-03.svg');
  const total = groups.reduce((n,g)=>n+g[5].length,0);
  let position = 0;
  for (const [gi, group] of groups.entries()) {
    const [groupId, page, , , , states] = group;
    const moduleLink = ui.navigation.children[gi];
    const directoryState = ({'05':'03','10':'14'})[groupId] || '01';
    assert.equal(moduleLink.href, '#D' + groupId + '-' + directoryState);
    location.hash = moduleLink.href;
    assert.equal(ui.navigation.children[gi].getAttribute('aria-current'), 'page');
    assert.equal(ui.art.getAttribute('src'), '../boards/spec/D' + groupId + '-' + directoryState + '.svg');
    assert.equal(ui.refSummary.textContent.includes('修订前'), ['05','07'].includes(groupId));
    assert.equal(ui.states.children.length, states.length);
    assert.equal(ui.refs.children.length, 2);
    for (const [i, frame] of ui.refs.children.entries()) {
      const [button, retry] = frame.children;
      const [img] = button.children;
      checkRef({ src: img.getAttribute('src'), group: groupId, suffix: i ? 'b' : '' });
      img.fire('error');
      const [otherButton, otherRetry] = ui.refs.children[1 - i].children;
      assert.equal(otherButton.hidden, false);
      assert.equal(otherRetry.hidden, true);
      img.fire('load');
      assert.equal(button.hidden, false);
      assert.equal(retry.hidden, true);
      checkRetry(img, button, retry);
      checkZoom(ui, button, img, true);
    }
    location.hash = ui.states.children[0].href;
    for (const [si, [state, type, notes]] of states.entries()) {
      const id = 'D' + groupId + '-' + String(si + 1).padStart(2, '0');
      if (si) ui.next.fire('click');
      assert.equal(location.hash, '#' + id);
      assert.equal(ui.states.children[si].href, '#' + id);
      assert.equal(ui.states.children[si].getAttribute('aria-current'), 'page');
      assert.equal(document.title, page + ' · 手作设计图册');
      assert.equal(ui.index.textContent, id + ' · ' + type);
      assert.equal(ui.review.href, '../review/index.html#' + id);
      assert.equal(ui.stateName.textContent, state);
      assert.equal(ui.caption.textContent, notes);
      assert.match(notes, /.{14,}/u);
      assert.equal(ui.counter.textContent, (position + 1) + ' / ' + total);
      for (const alternate of [false, true]) {
        const dark = (id === 'D01-04') !== alternate;
        checkSpec({ src: ui.art.getAttribute('src'), id, position, alternate, page, state, notes });
        assert.equal(ui.appearance.textContent, dark ? '切换亮色' : '切换深色');
        checkZoom(ui, alternate ? ui.zoom : ui.preview, ui.art, false);
        ui.appearance.fire('click');
      }
      position++;
    }
  }
  assert.equal(position, total);
  assert.equal(ui.next.disabled, true);
  ui.prev.fire('click');
  assert.equal(location.hash, '#D11-07');
  assert.equal(press('ArrowRight', { altKey: true }), true);
  assert.equal(location.hash, '#D11-08');
  assert.equal(press('ArrowLeft', { altKey: true }), true);
  assert.equal(location.hash, '#D11-07');
  assert.equal(press('ArrowRight', { altKey: true, shiftKey: true }), false);
  assert.equal(press('ArrowRight'), false);
  assert.equal(location.hash, '#D11-07');

  checkRetry(ui.art, ui.preview, ui.artRetry);
  ui.preview.fire('click');
  checkRetry(ui.enlarged, ui.enlarged, ui.viewerRetry);
  assert.equal(press('ArrowRight', { altKey: true }), false);
  assert.equal(location.hash, '#D11-07');
  ui.close.fire('click');
  ui.art.fire('error');
  location.hash = ui.states.children.at(-1).href;
  assert.equal(ui.artRetry.hidden, true);
  assert.equal(ui.preview.hidden, false);
  assert.equal(ui.art.getAttribute('src'), '../boards/spec/D11-08.svg');

  location.hash = '%';
  assert.equal(ui.art.getAttribute('src'), '../boards/spec/D11-08.svg');
  location.hash = ui.navigation.children[0].href;
  const lastInFirstGroup = ui.states.children.at(-1).href;
  location.hash = lastInFirstGroup;
  ui.next.fire('click');
  assert.equal(location.hash, '#D02-01');
  ui.prev.fire('click');
  assert.equal(location.hash, lastInFirstGroup);
  return routes;
}

// Exercise the separate offline review page, including its real version and theme handlers.
export function verifyReview(audit, boards) {
  const base = new URL('../review/', gallery);
  const readReview = name => readFileSync(new URL(name, base), 'utf8');
  const html = readReview('index.html');
  const window = new EventTarget();
  const ui = {};
  for (const [,tag,id] of html.matchAll(/<(\w+)\b[^>]*\bid="([^"]+)"[^>]*>/g)) ui[id] = new Element(tag);
  ui.theme.value = 'light';
  const location = {hash:'#D05-03'};
  const document = {getElementById:id=>ui[id], createElement:tag=>new Element(tag)};
  const ctx = vm.createContext({window,document,location});
  const scripts = Array.from(html.matchAll(/<script\b[^>]*src="([^"]+)"/g), m=>m[1]);
  assert.deepEqual(scripts,['review-data.js','review.js']);
  for (const name of scripts) vm.runInContext(readReview(name),ctx,{filename:name});
  assert.equal(ui.page.value,'D05-03');
  assert.equal(ui.page.children.length,audit.length);
  const historical = [];
  for (const entry of audit) {
    ui.page.value = entry.id;
    ui.page.fire('change');
    assert.equal(location.hash,entry.id);
    location.hash = '#' + entry.id;
    window.dispatchEvent(new Event('hashchange'));
    assert.equal(ui.pass.children.length,entry.revisions.length);
    assert.equal(ui.pass.value,String(entry.revisions.length));
    assert.equal(ui.back.href,'../gallery/index.html#'+entry.id);
    for (const [i, revision] of entry.revisions.entries()) {
      ui.pass.value = String(i+1);
      ui.pass.fire('change');
      assert.equal(ui.decision.textContent,revision.change);
      assert.ok(revision.change.trim().length >= 8,'需要真实审校记录 '+entry.id+' '+revision.label);
      for (const alternate of [false,true]) {
        ui.theme.value = (entry.id === 'D01-04') !== alternate ? 'dark' : 'light';
        ui.theme.fire('change');
        const name = entry.id + (alternate ? '-alt.svg' : '.svg');
        const current = '../boards/spec/' + name;
        const expected = i === entry.revisions.length - 1 ? current : 'passes/R' + (i+1) + '/' + name;
        assert.equal(ui.board.getAttribute('src'),expected);
        assert.equal(ui.original.href,expected);
        if (i < entry.revisions.length - 1) {
          const metadata = revision.metadata || entry;
          const dark = (entry.id === 'D01-04') !== alternate;
          historical.push({...boards.get(current),
          title:entry.id+' '+metadata.page+' · '+metadata.state,
          description:(dark?'深色':'亮色')+'静态设计稿。'+metadata.notes,
          file:fileURLToPath(new URL(expected,base)),sha256:alternate ? revision.alternateSha256 : revision.sha256,
        });
        }
      }
    }
  }
  assert.equal(historical.length,audit.reduce((n,e)=>n+2*(e.revisions.length-1),0));
  return historical;
}
