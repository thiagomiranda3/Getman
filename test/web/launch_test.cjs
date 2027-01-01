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
