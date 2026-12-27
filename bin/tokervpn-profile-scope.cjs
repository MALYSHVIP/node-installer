'use strict';
// Local decision for a single Remnawave node. No request or Xray setting is rewritten.
// The stock account comparison still runs after the base configuration comparison.
const { createHash } = require('node:crypto');
// Pin the panel node and its sole listener independently of the local IPv4 check.
const target = '448bd9c2c5fb4965863c7b028e5f6c277ac138fab4d6214b9638ee8b536c89f1';
const keys = new Set(['log', 'dns', 'inbounds', 'outbounds', 'routing', 'policy']);
const literal = s => typeof s === 'string' && /^[A-Za-z0-9._-]+$/.test(s);
function capture(request) {
  try {
    const { internals: m, xrayConfig: c } = request;
    const inbound = c.inbounds?.[0];
    const tag = inbound?.tag;
    if (!literal(tag) || !Array.isArray(m.hashes.inbounds) ||
        m.hashes.inbounds.length !== 1 || m.hashes.inbounds[0].tag !== tag ||
        !m.hashes.inbounds[0].hash || Object.keys(c).some(k => !keys.has(k))) return null;
    if (!Array.isArray(c.inbounds) || c.inbounds.length !== 1 ||
        !Array.isArray(c.outbounds) || c.outbounds[0]?.protocol !== 'blackhole' ||
        !Array.isArray(c.routing?.rules) || !literal(c.dns?.tag) ||
        Object.keys(c.routing).some(k => !['rules','domainStrategy','domainMatcher'].includes(k))) return null;
    const identity = [m.metadata?.uuid, tag, inbound.protocol, inbound.port];
    if (createHash('sha256').update(JSON.stringify(identity)).digest('hex') !== target ||
        !Array.isArray(inbound.settings?.clients)) return null;
    const sources = new Set([tag, c.dns.tag, 'REMNAWAVE_API']);
    for (const ns of c.dns.servers || []) {
      if (ns?.tag !== undefined) {
        if (!literal(ns.tag)) return null;
        sources.add(ns.tag);
      }
    }
    const rules = [];
    const used = new Set([c.outbounds[0].tag]);
    for (const r of c.routing.rules) {
      if (r.balancerTag !== undefined || !literal(r.outboundTag)) return null;
      const tags = r.inboundTag;
      if (tags !== undefined && (!Array.isArray(tags) || !tags.every(literal))) return null;
      if (tags?.length && !tags.some(t => sources.has(t))) continue;
      rules.push(r);
      used.add(r.outboundTag);
    }
    const all = new Set();
    const outbounds = [];
    for (const o of c.outbounds) {
      if (!literal(o.tag) || all.has(o.tag)) return null;
      all.add(o.tag);
      if (!used.has(o.tag)) continue;
      if (o.proxySettings || o.streamSettings?.sockopt?.dialerProxy ||
          !['blackhole','freedom','shadowsocks'].includes(o.protocol)) return null;
      outbounds.push(o);
    }
    if (outbounds.length !== used.size || !rules.some(r => r.inboundTag?.includes(tag))) return null;
    // The panel hashes the base before adding clients. Live membership is tracked
    // by the native per-inbound HashedSet including add/remove events.
    const base = { ...c, inbounds: [{...inbound, settings: {...inbound.settings, clients: []}}],
      routing: {...c.routing, rules}, outbounds };
    return createHash('sha256').update(JSON.stringify([base, m.metadata, m.integrations])).digest('hex');
  } catch {
    return null;
  }
}
function unchanged(previous, request) {
  return typeof previous === 'string' && previous === capture(request);
}
module.exports = {capture, unchanged};

module.exports.updatePeers = (state, req) =>
  require('./tokervpn-peer-update.cjs').updatePeers(state, req, module.exports);
