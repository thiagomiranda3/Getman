// Inspect the compiled app, not just the build arguments. Flutter can package
// the local renderer yet still start by requesting a CDN URL.
import assert from 'node:assert/strict';
import { readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';

const root = process.argv[2] ?? 'build/web';
const read = (file) => readFileSync(join(root, file), 'utf8');
const required = (file) => {
  const entry = statSync(join(root, file));
  assert(entry.isFile() && entry.size > 0, `Missing or empty web asset: ${file}`);
};

const config = read('flutter_bootstrap.js').match(
  /_flutter\.buildConfig\s*=\s*(\{[^\n]*\});/,
);
assert(config, 'Check the generated Flutter bootstrap after the SDK update.');
assert.equal(
  JSON.parse(config[1]).useLocalCanvasKit,
  true,
  'Build with --no-web-resources-cdn to start without a CanvasKit CDN.',
);
for (const variant of ['', 'chromium/']) {
  required(`canvaskit/${variant}canvaskit.js`);
  required(`canvaskit/${variant}canvaskit.wasm`);
}

// Without this family in the manifest, the engine requests its default font
// from a remote host even if the app uses only bundled typefaces.
const fonts = JSON.parse(read('assets/FontManifest.json'));
for (const family of ['Roboto', 'GetmanShortcuts', 'GetmanMarks']) {
  const font = fonts.find((entry) => entry.family === family);
  assert(font?.fonts?.length, 'Missing web font family ' + family);
  for (const { asset } of font.fonts) required(join('assets', asset));
}
required('processing/json_projection.js');
required('Roboto_LICENSE.txt');
for (const name of ['inter', 'jetbrainsmono']) {
  required('assets/assets/google_fonts/licenses/OFL_' + name + '.txt');
}
console.log('Web bootstrap, local CanvasKit, fonts and licenses verified.');
