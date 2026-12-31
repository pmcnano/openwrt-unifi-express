// Backend of the travel page (/www/index.html), as the ubus object "ux.travel".
'use strict';

import { readfile, popen, writefile, unlink } from 'fs';
import { cursor } from 'uci';
import { connect } from 'ubus';

const STA = 'ux_sta', VPN = 'ux_vpn', PEER = 'ux_vpn_peer';
const RADIO = { '2g': 'radio0', '5g': 'radio1' };

function run(cmd) {
	let p = popen(cmd + ' 2>/dev/null'), out = p?.read('all') ?? '';
	p?.close();
	return out;
}

function background(cmd) { system(`(${cmd}) >/dev/null 2>&1 </dev/null &`); }

// connections are not closed when they go out of scope: with one per request, ubusd ran out of files
let bus;

function served(fn) {
	return (r) => {
		bus = connect();
		let reply;
		try { reply = fn(r.args); } catch (e) { warn(`ux-travel: ${e}\n`); reply = { error: 'Something went wrong on the router' }; }
		bus?.disconnect();
		bus = null;
		return reply;
	};
}

function iface(name) { return bus?.call('network.interface.' + name, 'status') ?? {}; }

function text(v, min, max) { return type(v) == 'string' && length(v) >= min && length(v) <= max && !match(v, /[[:cntrl:]]/); }

function ap(uci, band) { return uci.get_all('wireless', 'default_' + RADIO[band]); }

// answered from the last check, so that this call never waits for the network
function internet(up) {
	let last = json(readfile('/tmp/ux-internet') || '{}'), age = time() - (last.at ?? 0);
	if (up && (age > 6 || age < 0)) background('flock -n /tmp/ux-internet.lock ux-travel-probe internet');
	return up && last.state && age >= 0 && age < 30 ? { state: last.state, url: last.url } : { state: up ? 'checking' : 'offline' };
}

function scan(a) {
	if (a.start) { unlink('/tmp/ux-scan'); background('flock -n /tmp/ux-scan.lock ux-travel-probe scan'); }
	return json(readfile('/tmp/ux-scan') || '{"running":true}');
}

function image(cmd) {
	let out = run('ux-boot ' + cmd + ' || echo "error=The image could not be used"'), r = {};
	for (let line in split(trim(out), '\n')) { let kv = match(line, /^([a-z]+)=(.*)$/); if (kv) r[kv[1]] = kv[2]; }
	return r;
}

function image_install() {
	let r = image('check /tmp/ux-upload.itb');
	if (r.error) { unlink('/tmp/ux-upload.itb'); return r; }
	background('sleep 1; ux-boot install /tmp/ux-upload.itb && ux-boot try && reboot');
	return { ok: true, version: r.version };
}

function vpn_status(uci) {
	let v = uci.get_all('network', VPN), saved = [];
	uci.foreach('ux-travel', 'vpn', (s) => push(saved, { id: s['.name'], name: s.name, endpoint: s.endpoint_host }));
	if (!v) return { configured: false, saved };
	let on = v.disabled != '1', seen = 0;
	if (on) seen = +(split(trim(run(`wg show ${VPN} latest-handshakes`)), '\t')[1] ?? 0);
	return { configured: true, saved, active: uci.get('ux-travel', 'main', 'vpn'), on, connected: seen > 0 && time() - seen < 200, endpoint: uci.get('network', PEER, 'endpoint_host') };
}

function number(ip) {
	let m = match(ip ?? '', /^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$/);
	if (!m || length(filter(slice(m, 1), (x) => +x > 255))) return null;
	return +m[1] * 16777216 + +m[2] * 65536 + +m[3] * 256 + +m[4];
}

// the upstream network that shares addresses with ip/24, if any
function clash(ip) {
	for (let name in [ 'wan', 'wwan', VPN ])
		for (let a in iface(name)?.['ipv4-address'] ?? []) {
			let size = 2 ** (32 - min(a.mask, 24));
			if (int(number(ip) / size) == int(number(a.address) / size)) return `${a.address}/${a.mask}`;
		}
	return null;
}

function lan_address() { return iface('lan')?.['ipv4-address']?.[0]?.address; }

function set_lan(a) {
	let n = number(a.ip), host = n % 256;
	let private = n != null && (int(n / 16777216) == 10 || int(n / 1048576) == 2753 || int(n / 65536) == 49320);
	if (!private) return { error: 'Use a private address: 10.x.x.x, 172.16.x.x to 172.31.x.x, or 192.168.x.x' };
	if (host < 1 || host > 99) return { error: 'The last number must be between 1 and 99' };
	let other = clash(a.ip);
	if (other) return { error: `That range is already used by the network you are connected to (${other})` };
	let uci = cursor();
	uci.delete('network', 'lan', 'netmask');
	uci.set('network', 'lan', 'ipaddr', [ a.ip + '/24' ]);
	uci.commit('network');
	// devices only ask for a new address after their link drops
	background('sleep 2; ubus call network reload; sleep 2; ip link set lan down; wifi down; sleep 3; ip link set lan up; wifi up');
	return { ok: true };
}

function status() {
	let uci = cursor(), wan = iface('wan'), wwan = iface('wwan');
	let up = wan.up ? wan : wwan.up ? wwan : null;
	let dev = up?.l3_device, sta = uci.get_all('wireless', STA);
	let stat = (n) => +(readfile(`/sys/class/net/${dev}/statistics/${n}`) ?? 0);
	let known = [];
	uci.foreach('ux-travel', 'network', (s) => push(known, s.ssid));
	return {
		time: time(),
		internet: internet(up),
		via: wan.up ? 'cable' : wwan.up ? 'wifi' : null,
		address: up?.['ipv4-address']?.[0]?.address,
		rx: dev ? stat('rx_bytes') : 0, tx: dev ? stat('tx_bytes') : 0,
		uplink: sta && sta.disabled != '1' ? sta.ssid : null,
		join: json(readfile('/tmp/ux-join') || '{}'),
		wifi: { ssid2g: ap(uci, '2g')?.ssid, ssid5g: ap(uci, '5g')?.ssid, key: ap(uci, '5g')?.key },
		lan: { ip: lan_address(), clash: lan_address() ? clash(lan_address()) : null },
		known, vpn: vpn_status(uci)
	};
}

function known_section(uci, ssid) {
	let id;
	uci.foreach('ux-travel', 'network', (s) => { if (s.ssid == ssid) id = s['.name']; });
	return id;
}

function join_network(a) {
	let uci = cursor(), sec = a.security;
	if (!text(a.ssid, 1, 32) || !RADIO[a.band]) return { error: 'Unknown network' };
	if (!(sec in [ 'none', 'psk', 'psk2', 'sae', 'sae-mixed' ])) return { error: 'This kind of network login is not supported' };
	let id = known_section(uci, a.ssid), key = a.key || (id ? uci.get('ux-travel', id, 'key') : null);
	if (sec != 'none' && !text(key, 8, 63)) return { error: 'The password must have 8 to 63 characters' };

	uci.set('wireless', STA, 'wifi-iface');
	for (let k, v in { device: RADIO[a.band], mode: 'sta', network: 'wwan', ssid: a.ssid, encryption: sec, disabled: '0' })
		uci.set('wireless', STA, k, v);
	if (sec == 'none') uci.delete('wireless', STA, 'key'); else uci.set('wireless', STA, 'key', key);
	uci.commit('wireless');
	background('/usr/sbin/ux-sta-guard join');
	return { ok: true };
}

function leave() {
	let uci = cursor();
	if (uci.get('wireless', STA)) { uci.set('wireless', STA, 'disabled', '1'); uci.commit('wireless'); }
	writefile('/tmp/ux-join', '{}');
	background('sleep 1; wifi reload');
	return { ok: true };
}

function forget(a) {
	let uci = cursor(), id = known_section(uci, a.ssid);
	if (id) { uci.delete('ux-travel', id); uci.commit('ux-travel'); }
	return { ok: true };
}

function set_wifi(a) {
	let uci = cursor();
	if (!text(a.ssid2g, 1, 32) || !text(a.ssid5g, 1, 32)) return { error: 'The name must have 1 to 32 characters' };
	if (!text(a.key, 8, 63)) return { error: 'The password must have 8 to 63 characters' };
	for (let band in [ '2g', '5g' ]) {
		uci.set('wireless', 'default_' + RADIO[band], 'ssid', a['ssid' + band]);
		uci.set('wireless', 'default_' + RADIO[band], 'key', a.key);
	}
	uci.commit('wireless');
	background('sleep 2; wifi reload');
	return { ok: true };
}

function devices() {
	let names = {}, list = [], wifi = {};
	for (let line in split(readfile('/tmp/dhcp.leases') ?? '', '\n')) {
		let f = split(line, ' ');
		if (length(f) >= 4) names[lc(f[1])] = { name: f[3] == '*' ? null : f[3], ip: f[2] };
	}
	for (let name, radio in bus.call('network.wireless', 'status') ?? {})
		for (let i in radio.interfaces ?? [])
			if (i.config?.mode == 'ap' && i.ifname)
				for (let part in slice(split(run(`iw dev ${i.ifname} station dump`), /(^|\n)Station /), 1)) {
					let mac = lc(substr(part, 0, 17));
					if (!match(mac, /^[0-9a-f:]{17}$/)) continue;
					wifi[mac] = true;
					push(list, { ...(names[mac] ?? {}), mac, link: radio.config?.band == '5g' ? '5 GHz' : '2.4 GHz', signal: +(match(part, /signal: *(-[0-9]+)/)?.[1] ?? 0) });
				}
	for (let line in split(run('ip neigh show dev br-lan nud reachable nud stale nud delay'), '\n')) {
		let f = match(line, /^([0-9.]+) lladdr ([0-9a-f:]+)/);
		if (f && !wifi[f[2]] && names[f[2]]) push(list, { ...names[f[2]], mac: f[2], link: 'Cable' });
	}
	return { devices: list };
}

const B64 = /^[A-Za-z0-9+\/]{43}=$/, SAVED = '(saved)';
const TUNNEL = [ 'private_key', 'addresses', 'dns', 'mtu' ];
const REMOTE = [ 'public_key', 'preshared_key', 'endpoint_host', 'endpoint_port', 'allowed_ips', 'persistent_keepalive' ];

function vpn_profile(uci, id) {
	return type(id) == 'string' && match(id, /^v[0-9a-f]+$/) && uci.get('ux-travel', id) == 'vpn' ? uci.get_all('ux-travel', id) : null;
}

function vpn_apply(uci, id, on) {
	let v = vpn_profile(uci, id);
	uci.delete('network', VPN); uci.delete('network', PEER);
	if (v) {
		uci.set('network', VPN, 'interface');
		uci.set('network', VPN, 'proto', 'wireguard');
		uci.set('network', VPN, 'disabled', on ? '0' : '1');
		uci.set('network', PEER, 'wireguard_' + VPN);
		uci.set('network', PEER, 'route_allowed_ips', '1');
		for (let k in TUNNEL) if (v[k]) uci.set('network', VPN, k, v[k]);
		for (let k in REMOTE) if (v[k]) uci.set('network', PEER, k, v[k]);
	}
	uci.commit('network');
	uci.set('ux-travel', 'main', 'travel');
	if (v) uci.set('ux-travel', 'main', 'vpn', id); else uci.delete('ux-travel', 'main', 'vpn');
	uci.commit('ux-travel');
	// with everything routed through the VPN, devices get no internet if it drops, instead of leaking
	let full = v && ('0.0.0.0/0' in v.allowed_ips || '0.0.0.0/1' in v.allowed_ips);
	uci.set('firewall', 'ux_lan_vpn', 'enabled', on ? '1' : '0');
	uci.set('firewall', 'ux_lan_wan', 'enabled', on && full ? '0' : '1');
	uci.commit('firewall');
	// netifd does not notice a changed peer, so bring the tunnel up again
	background('sleep 1; /etc/init.d/firewall reload; ubus call network reload' + (on ? `; sleep 1; ifup ${VPN}` : ''));
	return { ok: true };
}

function vpn_on(uci) { return uci.get('network', VPN) && uci.get('network', VPN, 'disabled') != '1'; }

function vpn_switch(a) {
	let uci = cursor(), id = uci.get('ux-travel', 'main', 'vpn');
	return vpn_profile(uci, id) ? vpn_apply(uci, id, !!a.on) : { error: 'Add a WireGuard configuration first' };
}

function vpn_use(a) {
	let uci = cursor();
	return vpn_profile(uci, a.id) ? vpn_apply(uci, a.id, vpn_on(uci)) : { error: 'That configuration no longer exists' };
}

function vpn_get(a) {
	let v = vpn_profile(cursor(), a.id);
	if (!v) return { error: 'That configuration no longer exists' };
	let host = index(v.endpoint_host, ':') >= 0 ? `[${v.endpoint_host}]` : v.endpoint_host;
	let lines = [ '[Interface]', `PrivateKey = ${SAVED}`, 'Address = ' + join(', ', v.addresses) ];
	if (v.dns) push(lines, 'DNS = ' + join(', ', v.dns));
	if (v.mtu) push(lines, 'MTU = ' + v.mtu);
	push(lines, '', '[Peer]', 'PublicKey = ' + v.public_key);
	if (v.preshared_key) push(lines, `PresharedKey = ${SAVED}`);
	push(lines, 'AllowedIPs = ' + join(', ', v.allowed_ips), `Endpoint = ${host}:${v.endpoint_port}`, 'PersistentKeepalive = ' + v.persistent_keepalive);
	return { name: v.name, config: join('\n', lines) + '\n' };
}

function vpn_parse(config, old) {
	let part, conf = { interface: {}, peer: {} }, peers = 0;
	if (type(config) != 'string' || length(config) > 8192) return { error: 'Not a WireGuard configuration' };
	for (let line in split(config, /\r?\n/)) {
		line = trim(replace(line, /[#;].*$/, ''));
		let head = match(line, /^\[(.+)\]$/), kv = match(line, /^([A-Za-z]+) *= *(.+)$/);
		if (head) { part = lc(head[1]); if (part == 'peer') peers++; }
		else if (kv && conf[part]) {
			let k = lc(kv[1]);
			// Address, DNS and AllowedIPs may be repeated
			conf[part][k] = conf[part][k] && k in [ 'address', 'dns', 'allowedips' ] ? conf[part][k] + ',' + kv[2] : kv[2];
		}
	}
	let i = conf.interface, p = conf.peer;
	if (i.privatekey == SAVED) i.privatekey = old?.private_key;
	if (p.presharedkey == SAVED) p.presharedkey = old?.preshared_key;
	let list = (v) => filter(map(split(v ?? '', ','), (x) => trim(x)), (x) => match(x, /^[0-9A-Fa-f.:]+(\/[0-9]+)?$/));
	let end = match(p.endpoint ?? '', /^\[?([A-Za-z0-9.:-]+)\]?:([0-9]+)$/);
	if (peers != 1) return { error: 'The configuration must have exactly one [Peer]' };
	if (!match(i.privatekey ?? '', B64) || !match(p.publickey ?? '', B64)) return { error: 'The configuration is missing a valid key' };
	if (p.presharedkey && !match(p.presharedkey, B64)) return { error: 'The preshared key is not valid' };
	if (!end || !length(list(i.address)) || !length(list(p.allowedips))) return { error: 'The configuration needs an Address, an Endpoint and AllowedIPs' };
	return {
		private_key: i.privatekey, addresses: list(i.address), dns: length(list(i.dns)) ? list(i.dns) : null,
		mtu: match(i.mtu ?? '', /^[0-9]+$/) ? i.mtu : null, public_key: p.publickey, preshared_key: p.presharedkey,
		endpoint_host: end[1], endpoint_port: end[2], allowed_ips: list(p.allowedips),
		persistent_keepalive: match(p.persistentkeepalive ?? '', /^[0-9]+$/) ? p.persistentkeepalive : '25'
	};
}

function vpn_save(a) {
	let uci = cursor(), id = a.id, old = vpn_profile(uci, id);
	if (id && !old) return { error: 'That configuration no longer exists' };
	if (!text(a.name, 1, 32)) return { error: 'Give it a name of up to 32 characters' };
	let conf = vpn_parse(a.config, old);
	if (conf.error) return conf;
	if (!old) for (let n = 1; !id || uci.get('ux-travel', id); n++) id = sprintf('v%x', n);
	uci.delete('ux-travel', id);
	uci.set('ux-travel', id, 'vpn');
	uci.set('ux-travel', id, 'name', a.name);
	for (let k, v in conf) if (v) uci.set('ux-travel', id, k, v);
	uci.commit('ux-travel');
	let active = uci.get('ux-travel', 'main', 'vpn');
	return !active || active == id ? vpn_apply(uci, id, vpn_on(uci)) : { ok: true };
}

function vpn_delete(a) {
	let uci = cursor();
	if (!vpn_profile(uci, a.id)) return { ok: true };
	let active = uci.get('ux-travel', 'main', 'vpn') == a.id, other;
	uci.delete('ux-travel', a.id);
	uci.commit('ux-travel');
	uci.foreach('ux-travel', 'vpn', (s) => { other ??= s['.name']; });
	return active ? vpn_apply(uci, other, false) : { ok: true };
}

function set_time(a) {
	if (type(a.time) != 'int' || a.time < 1767225600 || a.time > 4102444800) return { error: 'Your device sent a date that cannot be right' };
	return system(`date -u -s @${a.time} >/dev/null 2>&1`) == 0 ? { ok: true } : { error: 'The clock could not be set' };
}

return {
	'ux.travel': {
		status: { call: served(() => status()) },
		scan: { args: { start: true }, call: served(scan) },
		images: { call: served(() => image('images')) },
		image_install: { call: served(() => image_install()) },
		image_backup: { call: served(() => image('backup')) },
		devices: { call: served(() => devices()) },
		join: { args: { ssid: '', band: '', security: '', key: '' }, call: served(join_network) },
		leave: { call: served(() => leave()) },
		forget: { args: { ssid: '' }, call: served(forget) },
		wifi: { args: { ssid2g: '', ssid5g: '', key: '' }, call: served(set_wifi) },
		lan: { args: { ip: '' }, call: served(set_lan) },
		vpn_get: { args: { id: '' }, call: served(vpn_get) },
		vpn_save: { args: { id: '', name: '', config: '' }, call: served(vpn_save) },
		vpn_delete: { args: { id: '' }, call: served(vpn_delete) },
		vpn_use: { args: { id: '' }, call: served(vpn_use) },
		set_time: { args: { time: 0 }, call: served(set_time) },
		vpn: { args: { on: true }, call: served(vpn_switch) }
	}
};
