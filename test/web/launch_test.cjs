// Exercise the compiled app with a local Chrome and playwright-core available
// to Node. Run node --test test/web/launch_test.cjs after the release build.
// Route every request to build/web or abort it, including during a retry.
const assert = require('node:assert/strict');
const { readFileSync, statSync } = require('node:fs');
const path = require('node:path');
const { after, before, test } = require('node:test');
const { chromium } = require('playwright-core');

const root = path.resolve('build/web');
const index = readFileSync(path.join(root, 'index.html'), 'utf8');
const base = new URL(index.match(/<base href="([^"]+)"/)[1], 'http://127.0.0.1/');
let browser;
before(async () => {
  browser = await chromium.launch({
    channel: 'chrome',
    args: ['--disable-background-networking', '--host-resolver-rules=MAP * ~NOTFOUND'],
  });
});
after(() => browser?.close());

async function launch(t, locale, intercept, { pause = false, external = [], desktop = false } = {}) {
  const context = await browser.newContext({
    locale, serviceWorkers: 'block', reducedMotion: 'reduce',
    viewport: desktop ? { width: 1280, height: 820 } : { width: 280, height: 440 },
    isMobile: !desktop,
  });
  t.after(() => context.close());
  await context.route('**/*', async route => {
    const url = new URL(route.request().url());
    if (!url.href.startsWith(base.href)) {
      external.push(url.host);
      return route.abort();
    }
    const file = url.pathname.slice(base.pathname.length) || 'index.html';
    if (await intercept(file, route)) return;
    const asset = path.resolve(root, file);
    if (!asset.startsWith(root + path.sep) || !statSync(asset, { throwIfNoEntry: false })?.isFile()) {
      return route.fulfill({ status: 404 });
    }
    await route.fulfill({ path: asset });
  });
  const page = await context.newPage();
  if (pause) {
    await page.clock.install({ time: new Date('2026-01-01T00:00:00Z') });
    await page.clock.pauseAt(new Date('2026-01-01T00:00:01Z'));
  }
  await page.addInitScript(() => {
    window.addEventListener('flutter-first-frame', () => { window.painted = true; });
  });
  await page.goto(base.href, { waitUntil: 'domcontentloaded' });
  return page;
}

async function checkHandoff(page) {
  await page.waitForFunction(() => window.painted);
  assert.equal(await page.locator('#getman-launch').count(), 0);
  assert.equal(await page.locator('#getman-launch-style').count(), 0);
  assert.equal(await page.locator('flutter-view').count(), 1);
}

test('installation uses Getman, its icons and the deployment path', () => {
  const manifest = JSON.parse(readFileSync(path.join(root, 'manifest.json')));
  assert.equal(manifest.name, 'Getman');
  assert.equal(manifest.short_name, manifest.name);
  assert.equal(manifest.orientation, 'any');
  assert.equal(new URL(manifest.start_url, base).href, base.href);
  assert.equal(new URL(manifest.scope, base).href, base.href);
  assert.match(index, /<title>Getman<\/title>/);
  assert.ok(index.includes('name="apple-mobile-web-app-title" content="Getman"'));
  assert.ok(index.includes('name="description" content="' + manifest.description + '"'));
  for (const size of [192, 512]) {
    for (const purpose of ['any', 'maskable']) {
      const icon = manifest.icons.find(i => (i.purpose ?? 'any') === purpose && i.sizes === size + 'x' + size);
      assert.ok(new URL(icon.src, base).href.startsWith(base.href));
      assert.equal(readFileSync(path.join(root, icon.src)).readUInt32BE(16), size);
    }
  }
});

test('slow launch offers no false retry and hands off at first frame', async t => {
  const external = [];
  const gate = Promise.withResolvers();
  const page = await launch(t, 'pt-BR', async file => {
    if (file === 'flutter_bootstrap.js') await gate.promise;
  }, { pause: true, external });
  await page.clock.fastForward(100);
  assert.equal(await page.locator('#getman-launch').innerText(), '');
  await page.clock.fastForward(900);
  const status = page.getByRole('status');
  await status.waitFor({ timeout: 3000 });
  assert.match(await status.innerText(), /Abrindo o Getman/);
  assert.equal(await page.locator('html').getAttribute('lang'), 'pt');
  await page.evaluate(() => {
    // An unavailable image or an unrelated script failing before the engine
    // is requested must not stop startup.
    const image = new Image();
    image.src = 'missing.png';
    document.body.append(image);
    for (const reason of [new Error('unrelated'), new WebAssembly.CompileError()]) {
      window.dispatchEvent(new PromiseRejectionEvent('unhandledrejection', {
        promise: Promise.resolve(), reason,
      }));
    }
  });
  await page.clock.fastForward(60_000);
  assert.match(await status.innerText(), /Abrindo o Getman/);
  assert.equal(await page.getByRole('button').count(), 0);
  assert.equal(await page.evaluate(() => document.getAnimations().length), 0);
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), 280);
  await page.clock.resume();
  gate.resolve();
  await checkHandoff(page);
  assert.deepEqual(external, []);
});

test('the launch message cannot obscure Flutter when the host blocks inline scripts', async t => {
  const page = await launch(t, 'en-US', async (file, route) => {
    if (file !== 'index.html') return false;
    await route.fulfill({
      contentType: 'text/html',
      headers: { 'Content-Security-Policy': "script-src 'self' 'wasm-unsafe-eval'" },
      body: index,
    });
    return true;
  });
  await page.waitForFunction(() => window.painted);
  const launchMessage = page.locator('#getman-launch');
  assert.equal(await launchMessage.count(), 1);
  assert.equal(await launchMessage.isVisible(), false);
});

for (const [asset, failure] of [
  ['flutter_bootstrap.js', '404'], ['main.dart.js', '404'], ['canvaskit.js', '404'],
  ['canvaskit.wasm', '404'], ['canvaskit.wasm', 'aborted'], ['canvaskit.wasm', 'invalid'],
]) {
  test(asset + ' ' + failure + ' offers keyboard retry at the same address', async t => {
    let failing = true;
    const spanish = failure === '404';
    const page = await launch(t, spanish ? 'es-ES' : 'de-DE', async (file, route) => {
      if (!failing || !file.endsWith(asset)) return false;
      if (failure === 'aborted') await route.abort();
      else if (failure === 'invalid') await route.fulfill({ contentType: 'application/wasm', body: 'bad' });
      else await route.fulfill({ status: 404, body: 'private failure detail' });
      return true;
    });
    const retry = page.getByRole('button', { name: spanish ? 'Reintentar' : 'Try again' });
    await retry.waitFor({ timeout: 5000 });
    const error = await page.getByRole('status').innerText();
    assert.match(error, /Getman/);
    assert.doesNotMatch(error, /private|http|\.js|\.wasm/);
    assert.ok(await retry.evaluate(element => element.getBoundingClientRect().height >= 44));
    await page.keyboard.press('Tab');
    assert.ok(await retry.evaluate(element => element === document.activeElement));
    failing = false;
    await Promise.all([page.waitForEvent('domcontentloaded'), page.keyboard.press('Enter')]);
    assert.equal(page.url(), base.href);
    await checkHandoff(page);
  });
}

// Widget tests cannot exercise a real browser's SelectableRegion menu.
// A synthetic Copy event exercises its selected DOM range without touching
// the host clipboard or reading text from outside this isolated page.
test('native Copy after Select All uses the full displayed response once', async t => {
  const start = 'start-chunk\n';
  const row = 'lorem ipsum source row\n';
  const end = '\nend-chunk';
  const text = start + row.repeat(46000) + end;
  let sends = 0;
  const page = await launch(t, 'en-US', async (file, route) => {
    if (file !== 'sample.txt') return false;
    sends++;
    await route.fulfill({ status: 200, contentType: 'text/plain', body: text });
    return true;
  }, { desktop: true });
  await checkHandoff(page);

  const selectAll = process.platform === 'darwin' ? 'Meta+a' : 'Control+a';
  const url = new URL('sample.txt', base).href;
  await page.mouse.click(650, 98);
  await page.waitForFunction(() => document.activeElement instanceof HTMLInputElement);
  await page.keyboard.press(selectAll);
  await page.keyboard.insertText(url);
  assert.equal(await page.evaluate(() => document.activeElement.value), url);
  await page.mouse.click(1190, 96);
  const mirror = page.locator('.web-selectable-region-context-menu:visible');
  await mirror.waitFor({ timeout: 10000 });
  assert.equal(sends, 1);

  async function menu(whole) {
    // Keep distinct single clicks outside Flutter's multi-tap window.
    if (!whole) await page.waitForTimeout(400);
    const box = await mirror.boundingBox();
    const x = box.x + 54;
    const y = box.y + (whole ? 27 : 62);
    await page.mouse.click(x - 1, y);
    if (whole) await page.keyboard.press(selectAll);
    await page.mouse.click(x, y, { button: 'right' });
    await page.waitForFunction(whole => {
      const size = window.getSelection().toString().length;
      return whole ? size > 1000 : size > 0 && size < 32;
    }, whole, { timeout: 3000 });
    return page.evaluate(() => {
      const s = window.getSelection().toString();
      return { size: s.length, prefix: s.slice(0, 11) };
    });
  }

  async function copy() {
    return page.evaluate(() => {
      const target = window.getSelection().getRangeAt(0).startContainer;
      const transfer = new DataTransfer();
      const event = new ClipboardEvent('copy', {
        clipboardData: transfer, cancelable: true, bubbles: true, composed: true,
      });
      const handled = !target.dispatchEvent(event);
      return { handled, value: transfer.getData('text/plain') };
    });
  }

  // The short preview and SHOW FULL each own a different selection.
  const preview = await menu(true);
  assert.equal(preview.prefix, 'start-chunk');
  assert.ok(preview.size < 262144);
  const part = await copy();
  assert.equal(part.handled, true);
  assert.equal(part.value.length, 262144);
  assert.ok(text.startsWith(part.value));
  await page.keyboard.press('Escape');
  const oldPreview = await mirror.elementHandle();
  await page.mouse.click(1021, 284);
  await page.waitForFunction(el => !el.isConnected, oldPreview, { timeout: 5000 });
  await mirror.waitFor({ timeout: 5000 });
  const full = await menu(true);
  assert.equal(full.prefix, 'start-chunk');
  assert.ok(full.size < 262144);
  const result = await copy();
  assert.equal(result.handled, true);
  assert.equal(result.value.length, text.length);
  assert.ok(result.value === text);
  assert.deepEqual(await copy(), { handled: false, value: '' });

  await page.keyboard.press('Escape');
  const word = await menu(false);
  assert.ok(word.size > 0 && word.size < row.length, JSON.stringify(word));
  assert.deepEqual(await copy(), { handled: false, value: '' });
  await page.keyboard.press('Escape');
  await menu(true);
  const oldSelection = await page.evaluateHandle(
    () => window.getSelection().getRangeAt(0).startContainer,
  );
  // A new Getman tab hides the previous selection. An old menu must not
  // change what is copied from the new tab's URL field.
  await page.mouse.click(926, 24);
  await mirror.waitFor({ state: 'hidden', timeout: 5000 });
  await page.mouse.click(650, 98);
  await page.waitForFunction(() => document.activeElement instanceof HTMLInputElement);
  assert.equal(await page.evaluate(() => document.activeElement.value), '');
  assert.equal(await page.evaluate(old => {
    const transfer = new DataTransfer();
    const event = new ClipboardEvent('copy', {
      clipboardData: transfer, cancelable: true, bubbles: true, composed: true,
    });
    old.dispatchEvent(event);
    document.activeElement.dispatchEvent(event);
    return transfer.getData('text/plain').length;
  }, oldSelection), 0);
  assert.equal(sends, 1);
});

// Exercise the real Flutter DOM hosts in both keyboard modes. A cancelable
// paste event with local fixture data keeps the operating system clipboard
// and any user selections outside the page untouched.
for (const semantics of [false, true]) {
  test('URL paste preserves structured input with semantics ' + semantics, async t => {
    const external = [];
    const page = await launch(t, 'en-US', async () => false, { desktop: true, external });
    await checkHandoff(page);
    const ui = page.locator('flt-semantics-host');
    if (semantics) {
      await page.locator('flt-semantics-placeholder').evaluate(el => el.click());
      await ui.locator('input[type=url]').waitFor({ state: 'attached' });
    }
    const paste = text => page.evaluate(text => {
      const data = new DataTransfer();
      data.setData('text/plain', text);
      const event = new ClipboardEvent('paste', {
        clipboardData: data, cancelable: true, bubbles: true, composed: true,
      });
      document.activeElement.dispatchEvent(event);
      return event.defaultPrevented;
    }, text);

    async function address() {
      await page.mouse.click(649, 98);
      // Focus can precede Flutter attaching the editing value, especially
      // with accessibility enabled. Start from a populated draft.
      await page.waitForFunction(() => {
        const field = document.activeElement;
        return field instanceof HTMLInputElement && field.value.length > 0;
      }, null, { timeout: 5000 });
      return page.evaluate(() => document.activeElement.value);
    }

    const original = await address();
    assert.equal(original, 'https://httpbin.org/get');
    for (const value of ['https://example.test/one', '[::1]', '{{host}}/two', 'plain text']) {
      assert.equal(await paste(value), false, value);
    }
    const cases = [
      ['Accept: application/json\r\nX-Name: sample', /Merge these headers/i],
      ['{"body":"' + 'x'.repeat(72000) + '"}', /Replace the body with this JSON/i],
    ];
    for (const [input, label] of cases) {
      assert.equal(await paste(input), true);
      await page.waitForFunction(() => !(document.activeElement instanceof HTMLInputElement));
      if (semantics) {
        await ui.getByText(label).waitFor({ state: 'attached', timeout: 5000 });
      }
      await page.keyboard.press('Escape');
      if (semantics) {
        await ui.getByText(label).waitFor({ state: 'detached', timeout: 5000 });
      }
      assert.equal(await address(), original);
    }
    const target = 'https://example.test/resource';
    assert.equal(await paste("curl '" + target + "' -X PUT"), true);
    await page.waitForFunction(url => document.activeElement.value === url, target, { timeout: 5000 });
    await page.mouse.click(102, 132);
    await page.waitForFunction(() => {
      const editor = document.activeElement;
      return editor instanceof HTMLInputElement && editor.value === '';
    }, null, { timeout: 5000 });
    assert.equal(await paste(cases[0][0]), false);
    assert.deepEqual(external, []);
  });
}

// Flutter's web accessibility bridge owns real DOM inputs. Widget tests
// can preserve FocusNode and the test input client even as Chrome detaches
// the active input on the first letter. Let Flutter render between keys.
// Browser focus can move independently of the active Flutter focus node
// when changing layout moves a parent in the accessibility tree.
async function openRequest(t, semantics, compact = false) {
  const external = [];
  const page = await launch(t, 'pt-BR', async () => false, { desktop: true, external });
  await checkHandoff(page);
  if (compact) await page.setViewportSize({ width: 390, height: 745 });
  if (semantics) {
    await page.locator('flt-semantics-placeholder').evaluate(el => el.click());
    await page.locator('flt-semantics-host input[type=url]').waitFor({ state: 'attached' });
  }
  const render = () => page.evaluate(() => new Promise(resolve =>
    requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(() => resolve())))));
  async function editing(value, start = value.length) {
    await render();
    const active = await page.evaluate(() => {
      const field = document.activeElement;
      return field instanceof HTMLInputElement
        ? [field.value, field.selectionStart, field.selectionEnd] : [field.tagName];
    });
    assert.deepEqual(active, [value, start, value.length], 'width ' + page.viewportSize().width);
  }
  await render();
  return { page, render, editing, external };
}

for (const semantics of [false, true]) {
  for (const compact of [false, true]) {
    test('typing a parameter keeps key and value together, compact ' + compact +
        ', semantics ' + semantics, async t => {
      const { page, render, editing, external } = await openRequest(t, semantics, compact);
      // Centers of the first parameter name at the two tested layouts.
      await page.mouse.click(...(compact ? [170, 294] : [441, 252]));
      await editing('');
      await page.keyboard.press('n');
      await editing('n');
      await page.keyboard.type('ome');
      await editing('nome');
      await page.keyboard.press('Tab');
      await editing('');
      await page.keyboard.insertText('São');
      await editing('São');
      await page.keyboard.press('Shift+Tab');
      await editing('nome');
      await page.mouse.click(...(compact ? [152, 144] : [649, 98]));
      await render();
      assert.equal(await page.evaluate(() => document.activeElement.value),
        'https://httpbin.org/get?nome=S%C3%A3o');
      assert.deepEqual(external, []);
    });
  }

  test('resizing a parameter sends the next key to the same field, semantics ' +
      semantics, async t => {
    const { page, render, editing, external } = await openRequest(t, semantics);
    await page.mouse.click(664, 98);
    await page.waitForFunction(() => document.activeElement?.value === 'https://httpbin.org/get');
    await page.mouse.click(441, 252);
    await editing('');
    await page.keyboard.insertText('ano');
    await editing('ano');
    await page.keyboard.press('Tab');
    await editing('');
    await page.keyboard.insertText('São');
    await editing('São');
    await page.keyboard.press('Shift+ArrowLeft');
    await editing('São', 2);
    for (const width of [880, 760, 700, 590, 390]) {
      await page.setViewportSize({ width, height: 760 });
      await editing('São', 2);
    }
    await page.keyboard.press('x');
    await editing('Sãx');
    await page.keyboard.press('Shift+Tab');
    await editing('ano');
    await page.keyboard.press('Shift+ArrowLeft');
    await editing('ano', 2);
    for (const width of [680, 760, 920, 1280]) {
      await page.setViewportSize({ width, height: 760 });
      await editing('ano', 2);
    }
    await page.keyboard.press('a');
    await editing('ana');
    await page.mouse.click(649, 98);
    await render();
    assert.equal(await page.evaluate(() => document.activeElement.value),
      'https://httpbin.org/get?ana=S%C3%A3x');
    assert.deepEqual(external, []);
  });

  test('URL focus and selection survive width changes, semantics ' + semantics, async t => {
    const { page, render, editing, external } = await openRequest(t, semantics);
    await page.mouse.click(664, 98);
    await page.waitForFunction(() => document.activeElement?.value === 'https://httpbin.org/get');
    const url = 'https://example.invalid/pure';
    await page.keyboard.press(process.platform === 'darwin' ? 'Meta+a' : 'Control+a');
    await page.keyboard.insertText(url);
    await editing(url);
    await page.keyboard.press('Shift+ArrowLeft');
    await editing(url, url.length - 1);
    // Cross mobile, tablet and desktop, then resize only the wide layout.
    for (const width of [880, 730, 590, 390, 765, 920, 1280, 920, 1280]) {
      await page.setViewportSize({ width, height: 760 });
      await editing(url, url.length - 1);
    }
    await page.keyboard.press('x');
    await editing('https://example.invalid/purx');

    // A later click owns the keyboard across subsequent width changes.
    await page.mouse.click(441, 252);
    await editing('');
    await page.setViewportSize({ width: 920, height: 760 });
    await editing('');
    await page.keyboard.press('k');
    await editing('k');

    if (semantics) {
      // Move to a second tab. A command palette opened over this address
      // must keep its own text input, including as the sidebar reappears.
      await page.setViewportSize({ width: 1280, height: 760 });
      await editing('k');
      const add = await page.getByRole('button', { name: /^Nova aba/ }).boundingBox();
      await page.mouse.click(add.x + add.width / 2, add.y + add.height / 2);
      await render();
      await page.mouse.click(650, 98);
      await page.waitForFunction(() => {
        const field = document.activeElement;
        return field instanceof HTMLInputElement && field.type === 'url' && field.value === '';
      }, null, { timeout: 5000 });
      await render();
      const next = 'https://example.invalid/two';
      await page.keyboard.insertText(next);
      await editing(next);
      await page.keyboard.press('Shift+ArrowLeft');
      await editing(next, next.length - 1);
      await page.keyboard.press(process.platform === 'darwin' ? 'Meta+k' : 'Control+k');
      await page.waitForFunction(() => {
        const field = document.activeElement;
        return field instanceof HTMLInputElement && field.type === 'text' && field.value === '';
      }, null, { timeout: 5000 });
      await render();
      const command = '>Dividir tela';
      await page.keyboard.insertText(command);
      await editing(command);
      for (const width of [880, 920, 1280]) {
        await page.setViewportSize({ width, height: 760 });
        await editing(command);
      }

      // Split the two real editors. The selected URL on the right is
      // still the one typed into, with two splitters or just one.
      await page.keyboard.press('Enter');
      await page.waitForFunction(() =>
        document.querySelectorAll('flt-semantics-host input[type=url]').length === 2,
        null, { timeout: 5000 });
      for (const width of [920, 1200, 1690, 1280]) {
        await page.setViewportSize({ width, height: 760 });
        await editing(next, next.length - 1);
      }
      await page.keyboard.press('x');
      await editing('https://example.invalid/twx');
    }
    assert.deepEqual(external, []);
  });
}

test('compact keyboard help returns to the URL before a single send', async t => {
  const external = [];
  let sends = 0;
  const page = await launch(t, 'pt-BR', async (file, route) => {
    if (file !== 'exemplo') return false;
    sends++;
    await route.fulfill({ status: 200, contentType: 'application/json',
      body: JSON.stringify({ city: 'São Paulo' }) });
    return true;
  }, { desktop: true, external });
  await checkHandoff(page);
  await page.setViewportSize({ width: 390, height: 778 });
  await page.locator('flt-semantics-placeholder').evaluate(el => el.click());
  const host = page.locator('flt-semantics-host');
  const url = host.locator('input[type=url]');
  // Desktop semantics and the compact layout take separate frames to attach
  // the editable input. Let Flutter finish that handoff before typing.
  const render = () => page.evaluate(() => new Promise(resolve =>
    requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(() => resolve())))));
  await url.waitFor({ state: 'attached' });
  await render();
  const field = await url.boundingBox();
  await page.mouse.click(field.x + field.width / 2, field.y + field.height / 2);
  const mod = process.platform === 'darwin' ? 'Meta' : 'Control';
  const example = new URL('exemplo', base).href;
  await page.waitForFunction(() => {
    const field = document.activeElement;
    return field?.type === 'url' && field.value === 'https://httpbin.org/get';
  });
  await render();
  await page.keyboard.press(mod + '+a');
  await render();
  await page.keyboard.insertText(example);
  await render();
  await page.keyboard.press('Shift+ArrowLeft');
  await render();
  assert.deepEqual(await page.evaluate(() => {
    const field = document.activeElement;
    return [field.value, field.selectionStart, field.selectionEnd];
  }), [example, example.length - 1, example.length]);
  await page.keyboard.press(mod + '+/');
  await host.getByText('ATALHOS DE TECLADO', { exact: true }).waitFor({ state: 'attached' });
  assert.match(await host.innerText(), /Use Nova aba \(\+\)/);
  await page.keyboard.press('Escape');
  await page.waitForFunction(example => {
    const field = document.activeElement;
    return field?.value === example && field.selectionStart === example.length - 1 &&
      field.selectionEnd === example.length;
  }, example, { timeout: 5000 });
  assert.equal(sends, 0);
  await page.keyboard.press(mod + '+Enter');
  await page.waitForFunction(() =>
    document.querySelector('flt-semantics-host')?.innerText.includes('São Paulo'),
    null, { timeout: 5000 });
  assert.equal(sends, 1);
  assert.deepEqual(external, []);
});
