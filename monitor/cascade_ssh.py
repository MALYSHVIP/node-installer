#!/usr/bin/env python3
"""Master side only. Reconcile TCP/22 exceptions from the signed node inventory."""
import argparse
import copy
import fcntl
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import runpy
import stat
import sys
import tempfile
import time
import uuid

STATE = Path('/var/lib/cascade-ssh')
AGENT = Path('/usr/local/sbin/remnanode-ssh-peers-pull')
ROOT = Path('/etc/cascade-ssh')
PREFIX = 'monitor-ssh22-v1-'
EXITS = {'shadowsocks', 'hysteria', 'vless', 'trojan', 'vmess', 'wireguard', 'socks'}
BASE = {'type', 'inboundTag', 'outboundTag', 'ruleTag', 'vlessRoute', 'network'}


def digest(obj):
    return hashlib.sha256(json.dumps(obj, sort_keys=True).encode()).hexdigest()


def trusted(path):
    st = path.lstat()
    if not stat.S_ISREG(st.st_mode) or st.st_uid or st.st_mode & 0o022:
        raise ValueError('unsafe ' + path.name)
    return path


def save(path, value):
    with tempfile.NamedTemporaryFile('w', dir=path.parent, delete=False) as f:
        json.dump(value, f)
        f.flush()
        os.fsync(f.fileno())
    os.replace(f.name, path)
    d = os.open(path.parent, os.O_DIRECTORY)
    try:
        os.fsync(d)
    finally:
        os.close(d)


def inventory():
    sys.path.insert(0, str(AGENT.parent))
    a = runpy.run_path(str(trusted(AGENT)))
    state = json.loads(trusted(a['STATE_FILE']).read_bytes())
    envelope = json.loads(trusted(a['snapshot_path']()).read_bytes())
    p = envelope['payload']
    wire = a['verify_signature'](p, envelope['signature'])
    if (p['generation'] != state['generation'] or
            hashlib.sha256(wire).hexdigest() != state['digest']):
        raise ValueError('uncommitted snapshot')
    # Never use the wider panel management allowlist.
    a['validate_payload'](p, a['node_identity']()[0])
    nets = a['normalize_networks'](p.get('peer_networks', []))
    if (not 2 <= len(p['peers']) <= 512 or len(set(p['peers'])) != len(p['peers'])
            or p['version'] != 1 or p['expires_at'] <= time.time()):
        raise ValueError('invalid signed snapshot')
    peers = [ipaddress.IPv4Address(x) for x in p['peers']]
    if any(not x.is_global or x.is_multicast for x in peers):
        raise ValueError('non-public peer')
    ranges = ipaddress.collapse_addresses(peers + list(map(ipaddress.IPv4Network, nets)))
    return p['generation'], [str(x) for x in ranges]


def name(tag, route):
    return PREFIX + digest([tag, route])[:20]


def owned(r):
    ins = r.get('inboundTag', [])
    return (len(ins) == 1 and r.get('ruleTag') == name(ins[0], r.get('vlessRoute'))
            and set(r) <= BASE | {'ip', 'port'} and r.get('port') == '22'
            and r.get('network') == 'tcp' and r.get('type') == 'field' and 'ip' in r)


def plan(config, active, addresses, legacy=None):
    """Match an assigned, tag-scoped exit. Leave direct-only and blocked flows intact."""
    if not addresses:
        raise ValueError('empty inventory')
    protocols = {o['tag']: o['protocol'] for o in config['outbounds'] if 'tag' in o}
    original = config.get('routing', {}).get('rules', [])
    removed, rules = [], []
    for r in original:
        if owned(r) and r['inboundTag'][0] in active:
            continue
        if legacy and digest(r) == legacy and set(r.get('inboundTag', [])) <= active:
            removed.append(r)
            continue
        rules.append(r)
    insert = {}
    covered, seen = [], set()
    for pos, end in enumerate(rules):
        if (protocols.get(end.get('outboundTag')) not in EXITS or set(end) - BASE
                or 'tcp' not in end.get('network', 'tcp').split(',')):
            continue
        for tag in sorted(set(end.get('inboundTag', [])) & active):
            route = end.get('vlessRoute')
            key = name(tag, route)
            if key in seen:
                raise ValueError('ambiguous exit for ' + tag)
            seen.add(key)
            first = None
            for i, r in enumerate(rules[:pos]):
                if r.get('inboundTag') and tag not in r['inboundTag']:
                    continue
                if 'vlessRoute' in r and r['vlessRoute'] != route:
                    continue
                if 'tcp' not in r.get('network', 'tcp').split(','):
                    continue
                proto = protocols.get(r.get('outboundTag'))
                if proto == 'freedom':
                    if not (r.get('ip') or r.get('domain')):
                        raise ValueError('unclassified direct rule for ' + tag)
                    if first is None:
                        first = i
                elif first is not None and r.get('outboundTag') != end['outboundTag']:
                    raise ValueError('interleaved policy for ' + tag)
            covered.append((tag, end['outboundTag'], first is not None))
            if first is None:
                continue  # already routed through the exit, no exceptions
            item = dict(type='field', ruleTag=key, inboundTag=[tag], network='tcp',
                        port='22', ip=addresses, outboundTag=end['outboundTag'])
            if 'vlessRoute' in end:
                item['vlessRoute'] = route
            if any(r.get('ruleTag') == key for r in rules):
                raise ValueError('rule name conflict')
            insert.setdefault(first, []).append(item)
    new = []
    for i, r in enumerate(rules):
        new.extend(insert.get(i, []))
        new.append(r)
    for r in removed:
        if not any(owned(t) and t['inboundTag'] == r['inboundTag'] and
                   t['outboundTag'] == r['outboundTag'] for t in new):
            raise ValueError('legacy route not matched')
    if new == original:
        return config, covered
    result = copy.deepcopy(config)
    result['routing']['rules'] = new
    return result, covered


def nodes():
    items = api('GET', 'nodes')
    if isinstance(items, dict):
        items = items['nodes']
    result = {}
    for n in items:
        cp = n['configProfile']
        key = cp.get('activeConfigProfileUuid')
        if not key or n['isDisabled']:
            continue
        tags = sorted(b['tag'] for b in cp['activeInbounds'])
        result.setdefault(str(uuid.UUID(key)), {})[n['uuid']] = (
            tags, bool(n['isConnected']), int(n.get('xrayUptime') or 0))
    if not result:
        raise ValueError('empty panel inventory')
    return result


def read(key):
    obj = api('GET', 'config-profiles/' + str(uuid.UUID(key)))
    if obj['uuid'] != key:
        raise ValueError('profile identity mismatch')
    return obj['config'], {i['uuid']: i['tag'] for i in obj['inbounds']}


def active(group):
    return set(t for tags, _, _ in group.values() for t in tags)


def ok(key, want, ids, healthy):
    # Wait through the panel reload and require two healthy readings.
    success = 0
    for _ in range(24 if healthy else 3):
        time.sleep(4 if healthy else 1)
        try:
            cfg, current = read(key)
            if digest(cfg) != want or ids != current:
                return False
            now = nodes().get(key, {})
            if all(uid in now and now[uid][1] and now[uid][2] > 0 and
                   now[uid][0] == tags for uid, tags in healthy.items()):
                success += 1
                if success >= (5 if healthy else 1):
                    return True
            else:
                success = 0
        except Exception:
            success = 0
    return False


def patch(key, cfg):
    api('PATCH', 'config-profiles', {'uuid': key, 'config': cfg})


def finish(file):
    txn = json.loads(trusted(file).read_text())
    key = txn['key']
    old, want = digest(txn['config']), txn['want']
    actual = digest(read(key)[0])
    if actual == want and ok(key, want, txn['ids'], txn['healthy']):
        print('verified', key, len(txn['healthy']), flush=True)
        file.unlink()
        return
    actual = digest(read(key)[0])
    if actual == want:
        patch(key, txn['config'])
        if not ok(key, old, txn['ids'], txn['healthy']):
            raise RuntimeError('rollback needs inspection ' + key)
    elif actual != old:
        raise RuntimeError('profile edited concurrently ' + key)
    save(STATE / (key + '.retry'), [want, time.time() + 1800])
    file.unlink()
    raise RuntimeError('change not applied or rolled back ' + key)


def reconcile(apply):
    pending = STATE / 'pending.json'
    if pending.exists():
        if not apply:
            raise RuntimeError('pending transaction')
        finish(pending)
    gen, addresses = inventory()
    print('signed', gen, 'prefixes', len(addresses), flush=True)
    legacyfile = ROOT / 'legacy.sha256'
    legacy = trusted(legacyfile).read_text().strip() if legacyfile.exists() else None
    changed = total = rules = 0
    failed = []
    groups = nodes()
    for key, group in sorted(groups.items()):
        cfg, ids = read(key)
        try:
            new, covered = plan(cfg, active(group), addresses, legacy)
        except ValueError as exc:
            if not apply:
                raise
            print('unsupported policy', key, str(exc)[:96], flush=True)
            failed.append(key)
            continue
        count = sum(x[2] for x in covered)
        total += len(covered)
        rules += count
        if not apply and covered:
            print(key[:8], 'routes', len(covered), 'exceptions', count, 'diff', cfg != new)
        if cfg == new:
            continue
        changed += 1
        if not apply:
            continue
        want = digest(new)
        retry = STATE / (key + '.retry')
        if retry.exists():
            failed, until = json.loads(trusted(retry).read_bytes())
            if failed == want and until > time.time():
                failed.append(key)
                print('cooldown', key, flush=True)
                continue
        if inventory() != (gen, addresses):
            raise RuntimeError('inventory changed')
        now = nodes().get(key, {})
        if active(now) != active(group) or read(key) != (cfg, ids):
            raise RuntimeError('concurrent change')
        healthy = {uid:tags for uid,(tags,up,_) in now.items() if up}
        txn = dict(key=key, config=cfg, ids=ids, want=want, healthy=healthy)
        save(STATE / (key + '.previous'), txn)
        save(pending, txn)
        print('updating', key, count, 'online', len(healthy), flush=True)
        try:
            patch(key, new)
        except Exception:
            # The panel may have committed the update before an HTTP timeout.
            print('checking patch outcome', key, flush=True)
            time.sleep(3)
        try:
            finish(pending)
        except RuntimeError:
            if pending.exists():
                raise
            failed.append(key)
            print('rolled back or not applied', key, flush=True)
            continue
        retry.unlink(missing_ok=True)
    print('cascades', total, 'managed', rules, 'already routed', total-rules,
          'planned', changed, 'failed', len(failed), flush=True)
    if failed:
        raise RuntimeError('profiles require attention: ' + ','.join(failed))


if __name__ == '__main__':
    args = argparse.ArgumentParser()
    args.add_argument('--apply', action='store_true')
    opt = args.parse_args()
    os.umask(0o077)
    STATE.mkdir(mode=0o700, exist_ok=True)
    if STATE.is_symlink() or STATE.stat().st_uid or STATE.stat().st_mode & 0o077:
        raise PermissionError('unsafe state directory')
    with (STATE / 'sync.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        api = runpy.run_path(str(trusted(ROOT / 'api.py')))['api']
        reconcile(opt.apply)
