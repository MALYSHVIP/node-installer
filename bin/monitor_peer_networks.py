"""Canonical public IPv4 prefixes shared by the monitor and its signed peer agents."""

import ipaddress
import json
from pathlib import Path

STORE = Path('/var/lib/monitor-ssh-peers/subnets/allowed-subnets.json')


def networks(values):
    if not isinstance(values, (list, tuple)) or len(values) > 512:
        raise ValueError('invalid subnet list')
    normalized = set()
    for value in values:
        if not isinstance(value, str):
            raise ValueError('invalid subnet')
        network = ipaddress.IPv4Network(value)
        if (str(network) != value or network.prefixlen < 8 or not network.is_global
                or network.is_multicast or network.network_address.is_reserved
                or network.broadcast_address.is_reserved):
            raise ValueError('subnets must be canonical public IPv4 prefixes from /8 to /32')
        if network in normalized:
            raise ValueError('duplicate subnet')
        normalized.add(network)
    return [str(item) for item in sorted(normalized)]


def stored_networks():
    if not STORE.exists():
        return []
    with STORE.open('r', encoding='utf-8') as stream:
        return networks(json.loads(stream.read(65537)))


def existing_agent_peers(peers, panel_peers, subnets):
    """Keep old agents working for complete small ranges that fit the signed host list."""
    expanded = set(peers)
    occupied = len(panel_peers)
    for subnet in map(ipaddress.IPv4Network, subnets):
        if subnet.num_addresses > 512:
            continue
        added = {str(address) for address in subnet} - expanded
        if occupied + len(added) <= 512:
            expanded.update(added)
            occupied += len(added)
    panel = set(panel_peers) | expanded
    key = lambda value: (ipaddress.ip_address(value).version, int(ipaddress.ip_address(value)))
    return sorted(expanded, key=key), sorted(panel, key=key)


def split_peers(raw):
    if len(raw) > 32768:
        raise ValueError('allowlist exceeds 32 KiB')
    hosts, prefixes = set(), set()
    for line in raw.splitlines():
        value = line.strip()
        if not value:
            continue
        if '/' in value:
            prefixes.add(value)
        else:
            address = ipaddress.IPv4Address(value)
            if not address.is_global or address.is_multicast:
                raise ValueError('non-public IPv4 address')
            hosts.add(str(address))
    if len(hosts) > 512:
        raise ValueError('invalid peer count')
    return sorted(hosts, key=ipaddress.IPv4Address), networks(sorted(prefixes))


def intervals(hosts, prefixes):
    return [str(entry) for entry in ipaddress.collapse_addresses([*map(ipaddress.IPv4Address, hosts),
                                                                 *map(ipaddress.IPv4Network, prefixes)])]


def nft_intervals(elements):
    parsed = []
    for value in elements:
        if isinstance(value, str):
            parsed.append(ipaddress.IPv4Network(value))
        elif 'range' in value:
            first, last = map(ipaddress.IPv4Address, value['range'])
            parsed.extend(ipaddress.summarize_address_range(first, last))
        elif 'prefix' in value:
            tagged = value['prefix']
            parsed.append(ipaddress.IPv4Network(f"{tagged['addr']}/{tagged['len']}"))
        else:
            raise ValueError('unexpected nftables IPv4 element')
    return [str(entry) for entry in ipaddress.collapse_addresses(parsed)]
