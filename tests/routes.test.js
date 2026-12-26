// node tests/routes.test.js — no packages, network access or real profiles.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '../src/NNU.js'), 'utf8');
const ctx = {};
vm.runInNewContext(source, ctx, {timeout: 2000});
const fresh = () => ({
  dns: {enable:true, 'enhanced-mode':'fake-ip', 'fake-ip-range':'198.18.0.1/16'},
  tun: {enable:true, 'auto-route':true, mtu:1500},
  rules: ['MATCH,DIRECT']
});
const edited = ctx.main(fresh(), 'demo');
const plan = Array.from(edited.tun['route-address']);
assert.equal(plan.length, 30);
assert.equal(plan.shift(), '0.0.0.0/0');
const actual = new Uint8Array(65536);
for (const cidr of plan) {
  const found = /^198\.18\.(\d+)\.(\d+)\/(\d+)$/.exec(cidr);
  assert.ok(found, cidr);
  const [, hi, lo, len] = found.map(Number);
  assert.ok(hi <= 255 && lo <= 255 && len >= 17 && len <= 32);
  const start = 256 * hi + lo;
  const size = 2 ** (32 - len);
  assert.equal(start % size, 0);
  assert.ok(start + size <= 65536);
  for (let j = start; j < start + size; j++) {
    assert.equal(actual[j], 0, 'overlapping prefix');
    actual[j] = len;
  }
}
// Observed EasyConnect route lengths within the virtual /16 only.
const competing = [[0,32],[2,31],[4,30],[8,29],[16,28],[32,27],[64,26],[128,25],
                   [256,24],[512,23],[1024,22],[2048,21],[4096,20],[8192,19],[16384,18],[32768,17]];
let covered = 0;
for (const [start, len] of competing) {
  for (let i = start; i < start + 2 ** (32 - len); i++) {
    if (i === 0 || i === 3) continue;
    assert.equal(actual[i], len + 1, 'incorrect route at offset ' + i);
    covered++;
  }
}
assert.equal(covered, 65533);
for (const i of [0, 1, 3]) assert.equal(actual[i], 0);
const before = JSON.stringify(edited);
assert.equal(JSON.stringify(ctx.main(edited, 'demo')), before, 'not idempotent');
delete edited.tun['route-address'];
assert.deepEqual(edited, fresh());
for (const key of ['route-address', 'inet4-route-address', 'inet6-route-address',
                   'route-address-set', 'route-exclude-address', 'route-exclude-address-set',
                   'inet4-route-exclude-address','inet6-route-exclude-address']) {
  const config = fresh();
  config.tun[key] = ['custom'];
  const original = JSON.stringify(config);
  assert.equal(JSON.stringify(ctx.main(config)), original);
}
for (const change of [
  c => { c.dns.enable = false; },
  c => { c.dns['enhanced-mode'] = 'redir-host'; },
  c => { c.dns['fake-ip-range'] = '198.19.0.1/16'; },
  c => { c.tun['auto-route'] = false; },
  c => { delete c.dns; }
]) {
  const config = fresh();
  change(config);
  const original = JSON.stringify(config);
  assert.equal(JSON.stringify(ctx.main(config)), original);
}
const plain = fresh();
delete plain.tun;
assert.ok(ctx.main(plain).tun['route-address'].length === 30);
if (process.argv.includes('--json')) {
  process.stdout.write(JSON.stringify(ctx.main(fresh()).tun['route-address']));
} else {
  console.log('PASS: default route, 29 virtual prefixes, 65,533 destinations, preservation and idempotence.');
}
