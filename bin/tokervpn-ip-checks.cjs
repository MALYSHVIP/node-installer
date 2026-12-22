'use strict';

const http = require('node:http');
const path = require('node:path');

const CONFIG_PATH = '/internal/get-config';
const NODE_MAIN = '/opt/app/dist/main.js';
const RULE_TAG = 'TOKERVPN-IP-CHECKS-BLOCK';
const LEGACY_DNS_DOMAIN = 'full:api.ipify.org';
const ADDRESS_TAG = 'TOKERVPN-LOVIT-ADDRESS-BLOCK';
// Exact destination only. Do not resolve untrusted DNS answers into deny rules.
const LOVIT_IP = '95.131.144.54/32';
const PREVIOUS_DOMAINS = [
  'full:ipv4-internet.yandex.net', 'full:ipv6-internet.yandex.net',
  'full:ifconfig.me', LEGACY_DNS_DOMAIN, 'full:checkip.amazonaws.com',
  'full:ip.mail.ru', 'full:trace-flow.ru',
  'full:tracker-api.vk-analytics.ru', 'full:sdk-api.apptracer.ru',
];
const DOMAINS = [...PREVIOUS_DOMAINS, 'full:zapret.lovit.ru', 'full:web-sp01.tut.net'];
const DNS_ALIASES = new Set(DOMAINS.flatMap(domain => [domain, domain.slice('full:'.length)]));
const PROXY_PROTOCOLS = new Set([
  'vless', 'vmess', 'trojan', 'hysteria', 'shadowsocks', 'socks', 'wireguard',
]);

function isManagedDnsRule(rule) {
  if (rule?.action !== 'return' || rule.rCode !== 3
    || Object.keys(rule).some(key => !['action', 'rCode', 'domain'].includes(key))) {
    return false;
  }
  const domains = rule.domain;
  return (domains?.length === 1 && domains[0] === LEGACY_DNS_DOMAIN)
    || [PREVIOUS_DOMAINS, DOMAINS].some(list => domains?.length === list.length
      && list.every(domain => domains.includes(domain)));
}

function withIpCheckPolicy(config) {
  if (!Array.isArray(config?.inbounds) || !Array.isArray(config.outbounds)) {
    return config;
  }
  const isClientInbound = inbound => PROXY_PROTOCOLS.has(inbound.protocol) && inbound.tag;
  const inboundTags = config.inbounds.filter(isClientInbound).map(inbound => inbound.tag);
  if (inboundTags.length === 0) {
    return config;
  }

  const hosts = { ...config.dns?.hosts };
  for (const name of Object.keys(hosts)) {
    if (DNS_ALIASES.has(name.toLowerCase().replace(/\.$/, ''))) {
      delete hosts[name];
    }
  }
  for (const domain of DOMAINS) {
    hosts[domain] = '#3';
  }

  const outbounds = config.outbounds.map(outbound => {
    const settings = outbound.settings ?? {};
    if (outbound.protocol !== 'dns' || settings.nonIPQuery != null || settings.blockTypes != null) {
      return outbound;
    }
    return {
      ...outbound,
      settings: {
        ...settings,
        rules: [
          { domain: DOMAINS, action: 'return', rCode: 3 },
          ...(settings.rules ?? []).filter(rule => !isManagedDnsRule(rule)),
        ],
      },
    };
  });
  let blockTag = outbounds.find(outbound => outbound.protocol === 'blackhole' && outbound.tag)?.tag;
  if (!blockTag) {
    const tags = new Set(outbounds.map(outbound => outbound.tag));
    blockTag = 'TOKERVPN-IP-CHECKS-DROP';
    while (tags.has(blockTag)) {
      blockTag += '-local';
    }
    if (outbounds.length === 0) {
      // Adding the blackhole must never make it the default outbound.
      outbounds.push({ protocol: 'freedom', tag: 'TOKERVPN-DEFAULT-DIRECT' });
    }
    outbounds.push({ protocol: 'blackhole', tag: blockTag });
  }

  const rules = [...(config.routing?.rules ?? [])];
  const firstUserRule = rules[0]?.outboundTag === 'REMNAWAVE_API' ? 1 : 0;
  // Xray ANDs different fields of a rule. Separate destination IP and
  // domain rules cover both name-based and already resolved TCP/UDP traffic.
  function putBlockRule(position, baseTag, field, values) {
    const index = rules.findIndex(rule => {
      const current = rule[field];
      return new RegExp('^' + baseTag + '(?:-local)*$').test(rule.ruleTag)
        && outbounds.some(outbound => outbound.protocol === 'blackhole' && outbound.tag === rule.outboundTag)
        && Array.isArray(rule.inboundTag) && Array.isArray(current)
        && (values.every(value => current.includes(value))
          || (field === 'domain' && current.length === PREVIOUS_DOMAINS.length
            && PREVIOUS_DOMAINS.every(value => current.includes(value))))
        && Object.keys(rule).every(key => ['type', 'ruleTag', 'inboundTag', field, 'outboundTag'].includes(key));
    });
    const old = index === -1 ? null : rules.splice(index, 1)[0];
    let ruleTag = old?.ruleTag ?? baseTag;
    while (rules.some(rule => rule.ruleTag === ruleTag)) {
      ruleTag += '-local';
    }
    rules.splice(position, 0, {
      type: 'field', ruleTag,
      inboundTag: [...new Set([...(old?.inboundTag ?? []), ...inboundTags])],
      [field]: [...new Set([...(old?.[field] ?? []), ...values])],
      outboundTag: old?.outboundTag ?? blockTag,
    });
  }
  putBlockRule(firstUserRule, RULE_TAG, 'domain', DOMAINS);
  putBlockRule(firstUserRule + 1, ADDRESS_TAG, 'ip', [LOVIT_IP]);
  const inbounds = config.inbounds.map(inbound => {
    if (!isClientInbound(inbound) || inbound.sniffing != null) {
      return inbound;
    }
    return {
      ...inbound,
      sniffing: { enabled: true, routeOnly: true, destOverride: ['http', 'tls', 'quic'] },
    };
  });
  return { ...config, inbounds, dns: { ...config.dns, hosts }, outbounds, routing: { ...config.routing, rules } };
}

function installConfigPolicy(socketName) {
  if (!/^rwint-[a-zA-Z0-9_-]+$/.test(socketName ?? '')) {
    throw new Error('RemnaNode internal config socket is unavailable');
  }
  const emit = http.Server.prototype.emit;
  http.Server.prototype.emit = function (event, ...args) {
    if (event === 'request' && this.address() === '\0' + socketName) {
      const [request, response] = args;
      if (request.method === 'GET' && request.url.split('?', 1)[0] === CONFIG_PATH) {
        request.headers['accept-encoding'] = 'identity';
        const writeHead = response.writeHead;
        const write = response.write;
        const end = response.end;
        // Express declares the headers before passing its complete JSON buffer
        // to end(). Defer that implicit header write so the length can be set.
        response.writeHead = function (status, ...headers) {
          if (!this.headersSent && headers.length === 0 && status === 200) {
            this.statusCode = status;
            return this;
          }
          return writeHead.call(this, status, ...headers);
        };
        response.write = function (...chunks) {
          this.writeHead = writeHead;
          return write.apply(this, chunks);
        };
        response.end = function (body, ...rest) {
          this.writeHead = writeHead;
          if (this.statusCode === 200 && !this.headersSent
            && (typeof body === 'string' || Buffer.isBuffer(body))) {
            try {
              const data = JSON.parse(body);
              const config = data?.response ?? data;
              const updated = withIpCheckPolicy(config);
              if (updated !== config) {
                const output = Buffer.from(JSON.stringify(data.response ? { ...data, response: updated } : updated));
                this.removeHeader('ETag');
                this.setHeader('Content-Length', output.length);
                return end.call(this, output, ...rest);
              }
            } catch {
              console.error('[TokerVPN] Failed to apply the IP-check policy to the local Xray configuration.');
              this.statusCode = 500;
              this.removeHeader('ETag');
              this.setHeader('Content-Length', 0);
              return end.call(this);
            }
          }
          return end.call(this, body, ...rest);
        };
      }
    }
    return emit.call(this, event, ...args);
  };
}

module.exports = { withIpCheckPolicy, installConfigPolicy };

if (process.argv[1] && path.resolve(process.argv[1]) === NODE_MAIN) {
  installConfigPolicy(process.env.INTERNAL_SOCKET_PATH);
}
