"""Pretend router for looking at overlay/www/index.html: python3 test/mock.py [portal|offline|vpn], then http://127.0.0.1:8099 (password "x")."""
import json, sys, tarfile, http.server
ARG = sys.argv[1] if len(sys.argv) > 1 else 'online'
STATE = 'offline' if ARG == 'vpn' else ARG  # vpn: joined, but the VPN cannot connect
UQR = tarfile.open('build/luci.tar').extractfile('./www/luci-static/resources/uqr.js').read()
import time
vpns = [{'id': 'v1', 'name': 'Home', 'endpoint': 'home.example.com'}, {'id': 'v2', 'name': '<b>Work</b> with a long name here', 'endpoint': '192.0.2.7'}]; active = ['v1']; skew = [-780 if ARG == 'vpn' else 0]
n = [0]; upload = [0]; join = {'on': False}
def call(m, a):
    n[0] += 1
    if m == 'status':
        return {'time': int(time.time()) + skew[0], 'internet': {'state': STATE, 'url': 'http://login.hotel.example/'}, 'via': 'wifi' if ARG == 'vpn' else None if STATE == 'offline' else 'wifi' if join['on'] or STATE == 'portal' else 'cable', 'address': '10.0.0.5', 'rx': n[0] * 40000000, 'tx': n[0] * 3000000,
                'uplink': 'Hotel Guest' if join['on'] or STATE == 'portal' else None, 'join': {'state': 'failed', 'reason': 'Could not connect. Check the password and the signal'} if STATE == 'offline' else {}, 'known': ['Hotel Guest'], 'lan': {'ip': '192.168.1.1', 'clash': '192.168.1.77/24' if STATE == 'portal' else None},
                'wifi': {'ssid2g': 'Home-2G', 'ssid5g': 'Home', 'key': 'example12345'}, 'vpn': {'saved': [] if ARG == 'offline' else vpns, 'active': active[0], 'configured': ARG != 'offline', 'on': ARG in ('online', 'vpn'), 'connected': True, 'endpoint': 'home.example.com'}}
    if m == 'scan':
        return {'networks': [{'ssid': 'Hotel Guest', 'band': '5g', 'signal': -52, 'security': 'none'}, {'ssid': '<img src=x onerror=alert(1)> a very long name', 'band': '5g', 'signal': -66, 'security': 'psk2'}, {'ssid': 'Corp', 'band': '2g', 'signal': -80, 'security': 'enterprise'}]}
    if m == 'set_time': skew[0] = 0
    if m == 'vpn_use': active[0] = a['id']
    if m == 'vpn_get': return {'name': 'Home', 'config': '[Interface]\nPrivateKey = (saved)\n'}
    if m == 'vpn_delete': vpns[:] = [v for v in vpns if v['id'] != a['id']]
    if m == 'vpn_save':
        if 'Peer' not in a['config']: return {'error': 'The configuration must have exactly one [Peer]'}
        vpns.append({'id': 'v3', 'name': a['name'], 'endpoint': '192.0.2.9'})
    if m == 'images': return {'running': 'good' if STATE == 'portal' else 'current', 'current': '2026-12-30 22:40 (abc1234)', 'backup': '2026-12-30 22:06 (0f565c0)'}
    if m == 'image_install': return {'error': 'This is not a complete image for this router'} if upload[0] < 5000 else {'ok': True, 'version': 'new'}
    if m == 'devices': return {'devices': [{'name': 'Phone', 'ip': '192.168.1.2', 'link': '5 GHz'}, {'name': None, 'ip': '192.168.1.3', 'link': 'Cable'}]}
    if m == 'lan' and not a['ip'].startswith('10.'): return {'error': 'That range is already used'}
    if m == 'join':
        if len(a['key']) < 8 and a['security'] != 'none': return {'error': 'The password must have 8 to 63 characters'}
        join['on'] = True
    return {'ok': True}
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def out(self, b, t): self.send_response(200); self.send_header('Content-Type', t); self.end_headers(); self.wfile.write(b)
    def do_GET(self): self.out(UQR, 'text/javascript') if 'uqr' in self.path else self.out(open('overlay/www' + self.path, 'rb').read(), 'image/svg+xml' if 'svg' in self.path else 'image/png') if 'ux-icon' in self.path else self.out(open('overlay/www/index.html', 'rb').read(), 'text/html')
    def do_POST(self):
        if 'cgi-upload' in self.path: upload[0] = len(self.rfile.read(int(self.headers['Content-Length']))); return self.out(b'{}', 'application/json')
        tok, obj, m, a = json.loads(self.rfile.read(int(self.headers['Content-Length'])))['params']
        if m == 'login': r = [0, {'ubus_rpc_session': 'good'}] if a['password'] == 'x' else [6]
        elif tok != 'good': return self.out(json.dumps({'error': {'code': -32002}}).encode(), 'application/json')
        else: r = [0, call(m, a)]
        self.out(json.dumps({'result': r}).encode(), 'application/json')
http.server.ThreadingHTTPServer(('127.0.0.1', 8099 + ['online', 'portal', 'offline', 'vpn'].index(ARG)), H).serve_forever()
