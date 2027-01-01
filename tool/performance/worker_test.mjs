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
