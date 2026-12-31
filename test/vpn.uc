
// appended to the travel backend by test_overlay.sh, after an old single VPN was migrated
let o = api['ux.travel'], K = 'CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
let ok = (n, v) => print(v ? 'ok   ' : 'FAIL ', n, '\n'), go = (m, args) => o[m].call({ args });
let net = (s, k) => cursor().get('network', s, k), fw = (s) => cursor().get('firewall', s, 'enabled');
let conf = (ip, allowed) => `[Interface]\nPrivateKey = ${K}\nAddress = 10.9.0.2/32\n[Peer]\nPublicKey = ${K}\nPresharedKey = ${K}\nEndpoint = ${ip}:51820\nAllowedIPs = ${allowed}\n`;
let st = o.status.call({}).vpn;
ok('old VPN kept and still on', length(st.saved) == 1 && st.active == 'v1' && st.on);
let got = go('vpn_get', { id: 'v1' });
ok('keys are not shown', index(got.config, 'PrivateKey = (saved)') > 0 && index(got.config, 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=') < 0);
go('vpn_save', { id: 'v1', name: 'Home', config: replace(got.config, '192.0.2.1', '192.0.2.5') });
ok('edit keeps the key, applies at once', net('ux_vpn', 'private_key') == 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=' && net('ux_vpn_peer', 'endpoint_host') == '192.0.2.5' && net('ux_vpn', 'disabled') == '0');
ok('second one saved, first stays active', go('vpn_save', { id: '', name: 'Work', config: conf('192.0.2.7', '10.0.0.0/8') }).ok && net('ux_vpn_peer', 'endpoint_host') == '192.0.2.5');
go('vpn_use', { id: 'v2' });
ok('switching stays on, split tunnel keeps internet', net('ux_vpn_peer', 'endpoint_host') == '192.0.2.7' && net('ux_vpn', 'disabled') == '0' && fw('ux_lan_wan') == '1' && fw('ux_lan_vpn') == '1');
go('vpn_use', { id: 'v1' });
ok('full tunnel blocks leaks, no old preshared key left', fw('ux_lan_wan') == '0' && !net('ux_vpn_peer', 'preshared_key'));
ok('bad input refused', go('vpn_save', { id: '', name: 'x', config: 'junk' }).error && go('vpn_save', { id: '', name: '', config: conf('192.0.2.7', '10.0.0.0/8') }).error && go('vpn_save', { id: '', name: 'x', config: got.config }).error && go('vpn_use', { id: 'main' }).error && go('set_time', { time: 5 }).error);
go('vpn_delete', { id: 'v1' });
ok('deleting the active one turns the VPN off', net('ux_vpn', 'disabled') == '1' && fw('ux_lan_wan') == '1' && o.status.call({}).vpn.active == 'v2');
go('vpn_delete', { id: 'v2' });
ok('none left', !net('ux_vpn', 'proto') && !length(o.status.call({}).vpn.saved));
