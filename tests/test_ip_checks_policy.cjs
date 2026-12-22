'use strict';

const assert = require('node:assert/strict');
const http = require('node:http');
const { once } = require('node:events');
const { test } = require('node:test');
const { withIpCheckPolicy, installConfigPolicy } = require('../bin/tokervpn-ip-checks.cjs');

const presetRule = { type: 'field', inboundTag: ['REMNAWAVE_INBOUND_API'], outboundTag: 'REMNAWAVE_API' };
const localDnsRule = { domain: ['full:safe.example'], action: 'direct' };
const legacyDnsRule = { domain: ['full:api.ipify.org'], action: 'return', rCode: 3 };
const profile = {
  inbounds: [
    { tag: 'REMNAWAVE_INBOUND_API', protocol: 'dokodemo-door' },
    { tag: 'first', protocol: 'vless', settings: { clients: [{ id: 'test-client' }] } },
    { tag: 'second', protocol: 'hysteria', sniffing: { enabled: false } },
  ],
  outbounds: [
    { tag: 'DIRECT', protocol: 'freedom' },
    { tag: 'EXISTING-DNS', protocol: 'dns', settings: { rules: [legacyDnsRule, localDnsRule] } },
  ],
  routing: { domainStrategy: 'AsIs', rules: [presetRule, { type: 'field', port: '443', outboundTag: 'DIRECT' }] },
  dns: { servers: ['127.0.0.1'], hosts: { 'safe.example': '192.0.2.9', 'TRACKER-API.VK-ANALYTICS.RU.': '192.0.2.10' } },
  stats: {},
};

test('preserves panel services and updates only the relevant DNS and routing rules', () => {
  const baseline = structuredClone(profile);
  const filtered = withIpCheckPolicy(profile);
  const rule = filtered.routing.rules[1];
  assert.equal(rule.ruleTag, 'TOKERVPN-IP-CHECKS-BLOCK');
  assert.deepEqual(rule.inboundTag, ['first', 'second']);
  assert.equal(rule.domain.length, 11);
  assert.ok(rule.domain.includes('full:zapret.lovit.ru'));
  assert.ok(rule.domain.includes('full:web-sp01.tut.net'));
  assert.ok(!rule.domain.includes('full:lovit.ru'));
  assert.ok(!rule.domain.includes('full:lk.lovit.ru'));
  const address = filtered.routing.rules[2];
  assert.deepEqual(address.ip, ['95.131.144.54/32']);
  assert.deepEqual(address.inboundTag, rule.inboundTag);
  assert.equal(address.outboundTag, rule.outboundTag);
  assert.equal(address.domain, undefined);
  assert.equal(rule.ip, undefined);
  for (const block of [rule, address]) {
    assert.equal(block.network, undefined);
    assert.equal(block.port, undefined);
  }
  assert.ok(rule.domain.includes('full:api.ipify.org'));
  assert.ok(rule.domain.includes('full:tracker-api.vk-analytics.ru'));
  assert.ok(rule.domain.includes('full:sdk-api.apptracer.ru'));
  assert.ok(!rule.domain.includes('full:www.gosuslugi.ru'));
  assert.ok(!rule.domain.includes('full:mobileproxy.passport.yandex.net'));
  assert.ok(!rule.domain.includes('full:relay-api.eu.2gis.com'));
  assert.deepEqual(filtered.inbounds[1].settings, profile.inbounds[1].settings);
  assert.equal(filtered.inbounds[1].sniffing.routeOnly, true);
  assert.equal(filtered.inbounds[2], profile.inbounds[2]);
  const blockedHosts = Object.fromEntries(rule.domain.map(domain => [domain, '#3']));
  assert.deepEqual(filtered.dns.hosts, { 'safe.example': '192.0.2.9', ...blockedHosts });
  assert.deepEqual(filtered.dns.servers, profile.dns.servers);
  assert.deepEqual(filtered.routing.rules.filter((_, index) => index !== 1 && index !== 2), profile.routing.rules);
  assert.deepEqual(filtered.outbounds[0], profile.outbounds[0]);
  assert.deepEqual(filtered.outbounds[2], { protocol: 'blackhole', tag: rule.outboundTag });
  assert.deepEqual(filtered.outbounds[1].settings.rules, [
    { domain: rule.domain, action: 'return', rCode: 3 }, localDnsRule,
  ]);
  assert.deepEqual(withIpCheckPolicy(filtered), filtered);
  assert.deepEqual(profile, baseline);
});

test('reuses safe existing rules, including a profile already updated in the panel', () => {
  const filtered = withIpCheckPolicy(profile);
  const samePolicyLater = {
    ...filtered, routing: { rules: [presetRule, ...filtered.routing.rules.slice(1).reverse()] },
  };
  assert.deepEqual(withIpCheckPolicy(samePolicyLater).routing.rules, filtered.routing.rules);
  const legacy = { tag: 'legacy', protocol: 'dns', settings: { nonIPQuery: 'skip' } };
  assert.equal(withIpCheckPolicy({ ...profile, outbounds: [legacy] }).outbounds[0], legacy);
  assert.deepEqual(withIpCheckPolicy({ ...profile, outbounds: [] }).outbounds.map(item => item.protocol),
    ['freedom', 'blackhole']);
  assert.deepEqual(withIpCheckPolicy({}), {});
});

test('upgrades the nine-domain policy, preserving user routes and filtering new inbounds', () => {
  const prior = withIpCheckPolicy(profile);
  prior.routing.rules.splice(2, 1);
  prior.routing.rules[1].domain = prior.routing.rules[1].domain.slice(0, 9);
  prior.outbounds[1].settings.rules[0].domain = prior.routing.rules[1].domain;
  prior.dns.hosts['ZAPRET.LOVIT.RU.'] = '192.0.2.1';
  prior.inbounds.push({ protocol: 'vless', tag: 'new-xhttp' });
  const result = withIpCheckPolicy(prior);
  assert.equal(result.routing.rules.length, 4);
  assert.equal(result.outbounds[1].settings.rules.length, 2);
  assert.equal(result.dns.hosts['ZAPRET.LOVIT.RU.'], undefined);
  assert.equal(result.dns.hosts['full:zapret.lovit.ru'], '#3');
  assert.equal(result.routing.rules[0], presetRule);
  assert.deepEqual(result.routing.rules[3], profile.routing.rules[1]);
  for (const entry of result.routing.rules.slice(1, 3)) {
    assert.deepEqual(entry.inboundTag, ['first', 'second', 'new-xhttp']);
  }
  assert.deepEqual(withIpCheckPolicy(result), result);
});

test('rewrites only the config response on the Linux abstract socket', { skip: process.platform !== 'linux' }, async () => {
  const name = `rwint-policy-test-${process.pid}`;
  const socketPath = '\0' + name;
  const configPath = '/internal/get-config?token=synthetic';
  installConfigPolicy(name);
  const body = JSON.stringify({ response: profile });
  const respond = (req, res) => {
    if (req.url === configPath && req.headers['accept-encoding'] === 'identity') {
      res.setHeader('X-Identity', '1');
    }
    res.setHeader('Content-Length', Buffer.byteLength(body));
    res.setHeader('ETag', 'test-config');
    res.writeHead(200);
    res.end(body);
  };
  const internal = http.createServer(respond).listen(socketPath);
  const external = http.createServer(respond).listen(0, '127.0.0.1');
  try {
    await Promise.all([once(internal, 'listening'), once(external, 'listening')]);
    const request = (options, path) => new Promise((resolve, reject) => {
      http.get({ ...options, path, headers: { 'Accept-Encoding': 'gzip' } }, res => {
        let data = '';
        res.setEncoding('utf8');
        res.on('data', chunk => { data += chunk; });
        res.on('end', () => resolve({ headers: res.headers, data }));
      }).on('error', reject);
    });
    const transformed = await request({ socketPath }, configPath);
    assert.equal(transformed.headers['x-identity'], '1');
    assert.equal(transformed.headers.etag, undefined);
    assert.equal(Number(transformed.headers['content-length']), Buffer.byteLength(transformed.data));
    assert.deepEqual(JSON.parse(transformed.data).response, withIpCheckPolicy(profile));
    assert.equal((await request({ socketPath }, '/internal/webhook')).data, body);
    assert.equal((await request({ host: '127.0.0.1', port: external.address().port }, configPath)).data, body);
  } finally {
    internal.close();
    external.close();
  }
});
