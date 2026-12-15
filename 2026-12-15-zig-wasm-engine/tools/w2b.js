// wat -> wasm via wabt.js (npm i wabt). Used only as a fallback by wast.py for
// the one test file (names.wast) whose bidi-control names wasmtime's parser rejects.
const fs = require('fs');
require('wabt')().then((w) => {
  const feats = { multi_value: true, bulk_memory: true, reference_types: true, sign_extension: true, sat_float_to_int: true, mutable_globals: true };
  const m = w.parseWat('x.wat', new Uint8Array(fs.readFileSync(0)), feats);
  process.stdout.write(Buffer.from(m.toBinary({}).buffer));
});
