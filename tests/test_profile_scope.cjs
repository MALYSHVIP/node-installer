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

const multiPath = join(__dirname, '../bin/tokervpn-profile-multi.cjs');
const multiSource = fs.readFileSync(multiPath, 'utf8');
const multiRequest = structuredClone(profile);
const config = multiRequest.xrayConfig;
config.inbounds.push({tag:'second', protocol:'vless', settings:{clients:[]}},
                     {tag:'bridge', protocol:'shadowsocks', settings:{clients:[{id:'one'}]}});
config.routing.rules.push({inboundTag:['second'], outboundTag:'second-exit'});
config.outbounds.push({tag:'second-exit', protocol:'vless', settings:{port:9001}});
multiRequest.internals.hashes.inbounds.push({tag:'second',hash:'second-group'});
const multiPin = createHash('sha256').update(JSON.stringify(['test-node',['bridge','local','second']])).digest('hex');
const multiCopy = {exports:{}};
runInNewContext(multiSource.replace('__NODE_PIN__',multiPin),{module:multiCopy,require});
const multi = multiCopy.exports;
const start = multi.capture(multiRequest);

test('multi-inbound scope stays bound to its node and exact tag set', () => {
  assert.match(start,/^[0-9a-f]{64}$/);
  assert.equal(require(multiPath).capture(multiRequest), null);
  const x = structuredClone(multiRequest);
  x.xrayConfig.inbounds.pop();
  assert.equal(multi.capture(x),null);
  const y = structuredClone(multiRequest);
  y.internals.metadata.uuid = 'other';
  assert.equal(multi.capture(y),null);
  const z = structuredClone(multiRequest);
  z.xrayConfig.inbounds[1].tag='local';
  assert.equal(multi.capture(z), null);
  assert.equal(multi.unchanged(null,multiRequest), false);
});

test('each local inbound, static account, priority, DNS and dependency matters', () => {
  for (const edit of [
    c=>c.inbounds[0].port++,
    c=>c.inbounds[1].streamSettings={network:'xhttp'},
    c=>c.inbounds[2].settings.clients[0].id='changed',
    c=>c.outbounds.at(-1).settings.port++,
    c=>c.routing.rules[0].inboundTag.push('second'),
    c=>c.routing.rules[2].outboundTag='drop',
    c=>c.routing.rules.reverse(),
    c=>c.outbounds[0].protocol='freedom',
    c=>c.outbounds[1].proxySettings={tag:'foreign'},
    c=>c.outbounds[1].streamSettings={sockopt:{dialerProxy:'foreign'}},
    c=>c.routing.rules[0].inboundTag=['regexp:.*'],
    c=>c.routing.balancers=[],
    c=>c.reverse={},
    c=>c.dns.servers=[],
  ]) {
    const x=structuredClone(multiRequest);
    edit(x.xrayConfig);
    assert.equal(multi.unchanged(start,x),false,String(edit));
  }
});

test('ignore changes limited to foreign routes, keeping untracked users in the digest', () => {
  const x=structuredClone(multiRequest);
  x.xrayConfig.routing.rules.shift();
  x.xrayConfig.outbounds.splice(2,1);
  x.xrayConfig.inbounds[1].settings.clients.push({id:'updated'});
  const before=structuredClone(x);
  assert.equal(multi.unchanged(start,x),true);
  assert.deepEqual(x,before);
  x.internals.hashes.inbounds.pop();
  assert.equal(multi.unchanged(start,x),false);
  x.internals.hashes.inbounds.push({tag:'other',hash:'unknown'});
  assert.equal(multi.capture(x),null);
});

test('ambiguous accounts, missing exits and duplicate tags fall back to native logic', () => {
  for (const edit of [
    ({internals:m}) => m.hashes.inbounds.push(m.hashes.inbounds[0]),
    ({internals:m}) => delete m.hashes.inbounds[0].hash,
    ({xrayConfig:c}) => c.outbounds.pop(),
    ({xrayConfig:c}) => c.outbounds.push(c.outbounds[0]),
    ({xrayConfig:c}) => c.routing.rules.push({inboundTag:'local', outboundTag:'exit'}),
    ({xrayConfig:c}) => c.routing.rules.push({inboundTag:['local'], balancerTag:'pool'}),
  ]) {
    const request = structuredClone(multiRequest);
    edit(request);
    assert.equal(multi.capture(request), null, String(edit));
    assert.equal(multi.unchanged(start, request), false, String(edit));
  }
});
