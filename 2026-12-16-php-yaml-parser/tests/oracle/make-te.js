// Builds te.js from the yaml package's own yaml-test-suite harness (dist/test-events.js),
// changed only where needed for a fair comparison: failsafe schema with no tag resolution
// errors and duplicate keys allowed (we compare syntax, not schema), no renaming of anchors
// that end in a digit, and scalar escapes printed exactly like the suite's test.event files.
const fs = require('fs');
const path = require('path');
let s = fs.readFileSync(path.join(__dirname, 'node_modules/yaml/dist/test-events.js'), 'utf8');
const swap = (a, b) => { if (!s.includes(a)) throw new Error('pattern not found: ' + a); s = s.split(a).join(b); };
swap("require('./", "require('./node_modules/yaml/dist/");
swap('publicApi.parseAllDocuments(src)',
  "publicApi.parseAllDocuments(src, { schema: 'failsafe', uniqueKeys: false, resolveKnownTags: false, maxAliasCount: -1 })");
swap('if (/\\d$/.test(anchor)) {', 'if (false) {');
swap('if (alias && /\\d$/.test(alias)) {', 'if (false) {');
const start = s.indexOf('const value = node.source');
const end = s.indexOf(';', s.indexOf(".replace(/\\x1b/g")) + 1;
s = s.slice(0, start) + "const value = node.source.replace(/\\\\/g, '\\\\\\\\').replace(/\\x08/g, '\\\\b')" +
  ".replace(/\\t/g, '\\\\t').replace(/\\n/g, '\\\\n').replace(/\\r/g, '\\\\r');" + s.slice(end);
fs.writeFileSync(path.join(__dirname, 'te.js'), s);
console.log('wrote te.js');
