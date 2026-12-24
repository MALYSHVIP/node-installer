'use strict';

const {test} = require('node:test');
const assert = require('node:assert/strict');
const {createHash} = require('node:crypto');
const fs = require('node:fs');
const {join} = require('node:path');
const {runInNewContext} = require('node:vm');

const modulePath = join(__dirname, '../bin/tokervpn-profile-scope.cjs');
const source = fs.readFileSync(modulePath, 'utf8');
const profile = {
  internals: {metadata: {uuid: 'test-node'}, hashes: {inbounds: [{tag: 'local', hash: 'users'}]}},
  xrayConfig: {
    inbounds: [{tag: 'local', protocol: 'hysteria', port: 443, settings: {clients: []}}],
    dns: {tag: 'dns', servers: [{tag: 'resolver'}]},
    routing: {rules: [
      {inboundTag: ['other'], outboundTag: 'unrelated'},
      {inboundTag: ['local'], outboundTag: 'exit'},
      {inboundTag: ['resolver'], outboundTag: 'exit'},
      {inboundTag: ['dns'], outboundTag: 'exit'},
      {outboundTag: 'drop'}
    ]},
    outbounds: [
      {tag: 'drop', protocol: 'blackhole'},
      {tag: 'exit', protocol: 'shadowsocks', settings: {port: 9000}},
      {tag: 'unrelated', protocol: 'freedom'}
    ]
  }
};

// Only the test copy accepts this synthetic identity. No runtime override.
const pin = createHash('sha256').update(JSON.stringify(['test-node','local','hysteria',443])).digest('hex');
const copy = {exports: {}};
runInNewContext(source.replace(/const target = '[a-f0-9]{64}';/, "const target = '"+pin+"';"),
  {module: copy, require});
const scope = copy.exports;
const active = scope.capture(profile);

test('production pin excludes the test node and missing state cannot suppress a restart', () => {
  assert.equal(require(modulePath).capture(profile), null);
  assert.match(active, /^[a-f0-9]{64}$/);
  assert.equal(scope.unchanged(null, profile), false);
  assert.equal(scope.unchanged(null, null), false);
});

test('irrelevant routes and outbounds do not change the local digest or mutate panel data', () => {
  const request = structuredClone(profile);
  request.xrayConfig.routing.rules.shift();
  request.xrayConfig.outbounds.pop();
  request.xrayConfig.inbounds[0].settings.clients.push({id: 'tracked-by-native-hash'});
  const before = structuredClone(request);
  assert.equal(scope.unchanged(active, request), true);
  assert.deepEqual(request, before);
});

test('all local dependencies and unsupported configurations retain native restart behavior', () => {
  for (const edit of [
    (c,m) => m.metadata.uuid = 'other',
    (c,m) => m.hashes.inbounds[0].tag = 'other',
    (c,m) => m.integrations = ['changed'],
    c => c.inbounds.push({tag: 'other'}),
    c => c.inbounds[0].port++,
    c => c.inbounds[0].protocol = 'vless',
    c => c.inbounds[0].streamSettings = {security: 'tls'},
    c => c.outbounds[1].settings.port++,
    c => c.outbounds[1].proxySettings = {tag: 'other'},
    c => c.outbounds[1].streamSettings = {sockopt: {dialerProxy: 'other'}},
    c => c.outbounds.unshift({tag: 'new', protocol: 'freedom'}),
    c => c.outbounds.splice(1,1),
    c => c.routing.rules[0].inboundTag.push('local'),
    c => c.routing.rules[1].port = '443',
    c => c.routing.rules[2].outboundTag = 'drop',
    c => c.routing.rules[3].outboundTag = 'drop',
    c => c.routing.rules[4].network = 'udp',
    c => c.routing.rules.reverse(),
    c => c.routing.balancers = [],
    c => c.dns.servers = [],
    c => c.reverse = {}
  ]) {
    const request = structuredClone(profile);
    edit(request.xrayConfig, request.internals);
    assert.equal(scope.unchanged(active, request), false, String(edit));
  }
});
