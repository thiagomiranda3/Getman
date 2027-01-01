// Exercise the shipped Worker and WASM ABI without a browser or a network.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { Worker } from 'node:worker_threads';
import { once } from 'node:events';

const script = new URL('../../web/processing/worker.js',import.meta.url);
const source = await readFile(script,'utf8');
const worker = new Worker(
  "const { parentPort } = require('node:worker_threads');" +
  "global.self = { location: { href: " + JSON.stringify(script.href) + " }, " +
  "postMessage: (msg, tx) => parentPort.postMessage(msg, tx) };" +
  "global.fetch = async url => new Response(await require('node:fs/promises').readFile(url));\n" +
  source +
  "\nparentPort.on('message', data => self.onmessage({data}));", {eval:true}
);
let seq=0;
async function run(task, source, other='', labels=null, bytes=null) {
  worker.postMessage([++seq,task,source,other,labels,bytes]);
  const [[id,op,value]]=await once(worker,'message');
  assert.equal(id,seq);
  assert.equal(task,op);
  return value;
}
try {
  const input = String.raw`{"x":"\u0000","x":-1e999,"key":[true,false,null,"🚀"]}`;
  const large = '['+Array(5000).fill(input).join(',')+']';
  const pretty = await run(1,large);
  assert.ok(pretty.includes('\n    {'));
  assert.equal(await run(2,pretty),large);
  assert.equal(await run(1,'[01]'),null);
  const nested = (depth, leaf) => '['.repeat(depth) + leaf + ']'.repeat(depth);
  const expansion = nested(128, input);
  const expanded = await run(1, expansion);
  assert.ok(expanded.length > Math.max(4096, expansion.length * 4));
  assert.equal(await run(2, expanded), expansion);
  assert.deepEqual(await run(11, expansion), new Uint32Array([1]));
  assert.equal(await run(11, expansion + '!'), null);
  assert.equal(await run(1, nested(255, '0' + ',0'.repeat(16000)) + '!'), null);
  // One UTF-16 unit over the pretty limit, counting the final bracket.
  // The compact input remains valid for diagnostics and RAW.
  const room = 64 * 1024 * 1024 - 4 * 256 * 257 - '"🍐"'.length;
  const leaf = '"🍐' + 'x'.repeat(room % 1027 + 1) + '"' +
    ',0'.repeat(Math.floor(room / 1027));
  const over = nested(256, leaf);
  assert.equal(await run(1, over), null);
  assert.equal(await run(13, over), '');
  assert.equal(await run(13, expansion + '!'), '');
  assert.equal(await run(13, expansion), expanded);
  assert.deepEqual(await run(11, over), new Uint32Array([1]));
  assert.equal(await run(2, over), over);
  assert.deepEqual(await run(3,'a'.repeat(4095)+'🚀'),new Uint32Array([4095,4097]));
  assert.deepEqual(await run(4,'🚀AAAAA','aa'),new Uint32Array([2,4]));
  const unicode = 'İ 🚀 To.Ken!\r\nİ to.ken! toXken';
  assert.deepEqual(await run(4,unicode,'to.ken'),new Uint32Array([
    unicode.indexOf('To.Ken'), unicode.indexOf('to.ken'),
  ]));
  assert.deepEqual(await run(4,'İiıİ','i'),new Uint32Array([1]));
  assert.deepEqual(await run(4,'ςΣσ','σ'),new Uint32Array([0,1,2]));
  assert.deepEqual(await run(4,'İ',''),new Uint32Array());
  const scripts = 'İiıI ßẞ SS ſs Kk ᾀᾈ ςΣσ ﬀff őŐ aA 😀𐐀𐐨';
  for (const query of new Set(scripts)) {
    const expected = [...scripts.matchAll(new RegExp(query,'gi'))].map(m => m.index);
    assert.deepEqual(await run(4,scripts,query),new Uint32Array(expected));
  }
  const longQuery = 'Á'.repeat(65536);
  assert.deepEqual(await run(4,'İ'+longQuery.toLowerCase()+'!',longQuery),new Uint32Array([1]));
  assert.deepEqual(await run(5,'','abc',['ABC','A/B/C','Abc']),new Uint32Array([1,0,2]));
  assert.deepEqual(await run(6,'a\nb','b\na'),new Uint16Array([2,0,1]));
  assert.deepEqual(await run(7,'a\r\nb\rc\n'),new Uint32Array([4,0,0,3,0,5,0,7,0,7,0]));
  assert.deepEqual(await run(11,input),new Uint32Array([1]));
  assert.equal(await run(11,'{bad}'),null);
  assert.equal(await run(12,'{{xyz}} {{🚀}}'.repeat(40000)), '{{xyz}}{{🚀}}');
  assert.equal(await run(12,'no variables'), '');
  const filter = JSON.parse(await run(10,'{"a":[{"a b":42},{"x":42}]}','["42",512,3]'));
  assert.deepEqual(filter,[['$.a[0]["a b"]'],['$.a','$.a[0]'],2,true]);
  const data = await run(8,'ação🚀');
  assert.equal(await run(9,'utf8','',null,data),'ação🚀');
  assert.equal(await run(9,'latin1','',null,new Uint8Array([0x80,0xff])),'\x80ÿ');
} finally {
  await worker.terminate();
}

// Exercise the shipped JSONPath entry point, including repeated calls in
// the same snapshot. Keep the generated asset separate from the WASM ABI.
const projection = await readFile(new URL('../../web/processing/json_projection.js', import.meta.url), 'utf8');
const session = new Worker(
  "const { parentPort } = require('node:worker_threads');" +
  "globalThis.self = globalThis; globalThis.postMessage = msg => parentPort.postMessage(msg);\n" +
  projection +
  "\nparentPort.on('message', data => self.onmessage({data}));",
  { eval: true },
);
async function evaluate(path, caret = null) {
  const received = once(session, 'message', { signal: AbortSignal.timeout(10000) });
  session.postMessage([path, caret]);
  return (await received)[0];
}
try {
  session.postMessage(JSON.stringify({ rows: [{ id: 1 }, {}, { id: null }], body: '🚀'.repeat(80000) }));
  assert.deepEqual(await evaluate('$.rows[*].', 10), [null, [['id', '$.rows[*].id', 12]]]);
  assert.deepEqual(await evaluate('$.rows[*].id'), [['[1,\nnull]', 2, false], []]);
  assert.deepEqual(await evaluate('$'), [['[]', 0, true], []]);
  assert.deepEqual(await evaluate('$.rows['), [null, []]);
  assert.deepEqual(await evaluate('$.rows[0].id'), [['[1]', 1, false], []]);
} finally {
  await session.terminate();
}
