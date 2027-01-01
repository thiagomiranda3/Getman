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

async function launch(t, locale, intercept, { pause = false, external = [] } = {}) {
  const context = await browser.newContext({
    locale, serviceWorkers: 'block', reducedMotion: 'reduce',
    viewport: { width: 280, height: 440 }, isMobile: true,
  });
  t.after(() => context.close());
  await context.route('**/*', async route => {
    const url = new URL(route.request().url());
    if (!url.href.startsWith(base.href)) {
      external.push(url.host);
      return route.abort();
    }
    const file = url.pathname.slice(base.pathname.length) || 'index.html';
    const asset = path.resolve(root, file);
    if (!asset.startsWith(root + path.sep) || !statSync(asset, { throwIfNoEntry: false })?.isFile()) {
      return route.fulfill({ status: 404 });
    }
    if (await intercept(file, route)) return;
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
