// Compare the shipped formatter with an optional previous WASM build.
// Node measures gm_process only. No Flutter window or user data is involved.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { performance } from 'node:perf_hooks';

const current = new URL('../../web/processing/getman_core.wasm', import.meta.url);
const sources = process.argv[2] ? [process.argv[2], current] : [current];
const modules = sources.map(path => new WebAssembly.Module(readFileSync(path)));
const list = size =>
  '[' + Array(size).fill('{"id":1000,"enabled":true,"name":"Alex"}').join(',') + ']';
const nested = count =>
  '['.repeat(255) + '0' + ',0'.repeat(count) + ']'.repeat(255);

function prepare(module, input) {
  const core = new WebAssembly.Instance(module).exports;
  const ptr = core.gm_alloc(input.length);
  assert.ok(ptr);
  const words = new Uint16Array(core.memory.buffer, ptr, input.length);
  for (let i = 0; i < input.length; i++) words[i] = input.charCodeAt(i);
  return { core, ptr, start: core.memory.buffer.byteLength, samples: [] };
}

function measure(name, op, input, valid = true) {
  const trials = modules.map(module => prepare(module, input));
  let expected;
  for (let round = 0; round < 29; round++) {
    for (let i = 0; i < trials.length; i++) {
      const trial = trials[(round + i) % trials.length];
      const { core, ptr } = trial;
      const start = performance.now();
      const out = core.gm_process(op, ptr, input.length, input.length);
      const us = (performance.now() - start) * 1000;
      assert.equal(Boolean(out), valid, name);
      if (round === 0) {
        trial.growthKiB = (core.memory.buffer.byteLength - trial.start) / 1024;
      }
      if (round >= 8) trial.samples.push(us);
      if (!out) continue;
      const units = new DataView(core.memory.buffer).getUint32(out, true);
      if (round === 0) {
        const result = Buffer.from(new Uint8Array(core.memory.buffer, out + 4, units * 2));
        if (expected) assert.deepEqual(result, expected, name);
        expected = result;
        trial.outputUnits = units;
      }
      core.gm_free(out, units + 2);
    }
  }
  const results = trials.map(({ core, ptr, samples, growthKiB, outputUnits }) => {
    core.gm_free(ptr, input.length);
    samples.sort((a, b) => a - b);
    return { medianUs: Math.round(samples[10]), growthKiB, outputUnits: outputUnits ?? null };
  });
  process.stdout.write(JSON.stringify({ name, inputUnits: input.length, results }) + '\n');
}

measure('list', 1, list(12000));
measure('numbers', 1, '[' + '1,'.repeat(150000) + '2]');
measure('string', 1, '{"large":"' + 'x'.repeat(2100000) + '"}');
measure('validation', 11, list(30000));
measure('deep', 1, nested(4000));
measure('late error', 1, nested(16000) + '!', false);
