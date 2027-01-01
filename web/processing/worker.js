// Load once per worker, keeping large conversions and WASM outside Flutter.
let moduleReady;
async function kernels() {
  moduleReady ??= fetch(new URL('getman_core.wasm', self.location.href))
    .then(response => response.arrayBuffer())
    .then(bytes => WebAssembly.instantiate(bytes))
    .then(({instance}) => instance.exports);
  return moduleReady;
}

// Mirror unicode_find.dart before the WASM substring scan. One UTF-16
// unit in, one out, even for İ. Cache each mapping for the worker lifetime.
const folded = new Uint16Array(1 << 16);
function foldFindUnit(code) {
  if (folded[code] || !code) return folded[code];
  const upper = String.fromCharCode(code).toUpperCase();
  const first = upper.charCodeAt(0);
  folded[code] = upper.length === 1 && (code < 128 || first >= 128) ? first : code;
  return folded[code];
}

function run(core, op, left, right, labels) {
  if (op === 5) {
    if (!labels?.length || labels.some(item => item.includes('\0'))) return null;
    left = labels.map(item => item.toLowerCase()).join('\0');
    right = right.toLowerCase();
  }
  const n = left.length + right.length;
  if (!n || n > 64 * 1024 * 1024) return null;
  const ptr = core.gm_alloc(n);
  if (!ptr) return null;
  let out;
  try {
    const words = new Uint16Array(core.memory.buffer, ptr, n);
    for (let i = 0; i < left.length; i++) words[i] = left.charCodeAt(i);
    for (let i = 0; i < right.length; i++) words[left.length + i] = right.charCodeAt(i);
    if (op === 4) {
      for (let i = 0; i < n; i++) words[i] = foldFindUnit(words[i]);
    }
    out = core.gm_process(op, ptr, n, left.length);
  } finally {
    core.gm_free(ptr, n);
  }
  if (!out) return null;
  const count = new DataView(core.memory.buffer).getUint32(out, true);
  try {
    const words = new Uint16Array(core.memory.buffer, out + 4, count);
    if (op <= 2 || op === 12) {
      const parts = [];
      for (let i = 0; i < count; i += 8192) {
        parts.push(String.fromCharCode(...words.subarray(i, i + 8192)));
      }
      return parts.join('');
    }
    const copy = words.slice();
    return op === 6 ? copy : new Uint32Array(copy.buffer);
  } finally {
    core.gm_free(out, count + 2);
  }
}

// Same path grammar, traversal and reveal budget as json_tree_filter.dart.
// The worker keeps only the result paths. Large object graphs stay off the port.
function filterTree(text, options) {
  const [query, depth, limit] = JSON.parse(options);
  const matched = new Set(), ancestors = new Set(), revealed = new Set();
  let total = 0, truncated = false;
  const chain = [];
  function walk(value, parent) {
    if (value === null || typeof value !== 'object') return;
    const list = Array.isArray(value);
    for (const key of Object.keys(value)) {
      if (chain.length >= depth) { truncated = true; break; }
      const label = list ? '[' + key + ']' : key;
      const quote = key.includes('"') ? "'" : '"';
      const path = parent + (list ? label : /^[A-Za-z_$][A-Za-z0-9_$]*$/.test(key)
        ? '.' + key : '[' + quote + key + quote + ']');
      const child = value[key];
      const scalar = child === null || typeof child !== 'object';
      if (label.toLowerCase().includes(query) ||
          (scalar && String(child).toLowerCase().includes(query))) {
        total++;
        if (revealed.size >= limit || chain.length >= limit ||
            revealed.size + chain.filter(p => !revealed.has(p)).length +
            Number(!revealed.has(path)) > limit) {
          truncated = true;
        } else {
          for (const p of chain) { ancestors.add(p); revealed.add(p); }
          matched.add(path);
          revealed.add(path);
        }
      }
      if (!scalar) {
        chain.push(path);
        walk(child, path);
        chain.pop();
      }
    }
  }
  walk(JSON.parse(text), '$');
  return JSON.stringify([[...matched], [...ancestors], total, truncated]);
}

self.onmessage = async ({data: [id, ...args]}) => {
  try {
    const [op, text, , , bytes] = args;
    let result;
    if (op === 13) {
      // A declined preview needs no second parse on the UI thread.
      // Failure to load or run the kernel still returns null below.
      result = run(await kernels(), 1, text, '') ?? '';
    } else if (op === 10) {
      result = filterTree(text,args[2]);
    } else if (op === 8) {
      result = new TextEncoder().encode(text);
    } else if (op === 9 && text === 'latin1') {
      // TextDecoder('latin1') maps to Windows-1252, unlike Dart latin1.
      const parts = [];
      for (let i = 0; i < bytes.length; i += 8192) {
        parts.push(String.fromCharCode(...bytes.subarray(i, i + 8192)));
      }
      result = parts.join('');
    } else if (op === 9) {
      result = new TextDecoder().decode(bytes);
    } else {
      result = run(await kernels(), ...args);
    }
    self.postMessage([id, args[0], result], result?.buffer ? [result.buffer] : []);
  } catch {
    moduleReady = undefined;
    self.postMessage([id, args[0], null]);
  }
};
