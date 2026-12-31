"""Fetch the kernel's ipq5018 DT sources, apply OpenWrt's patches to them, and compile the UX DTB."""
import glob, json, os, re, shutil, subprocess, urllib.request
R = os.path.dirname(os.path.abspath(__file__))
KERNEL = json.load(open(f'{R}/dl/profiles.json'))['linux_kernel']['version']
T, C, O = f'{R}/build/tree-{os.getpid()}', f'{R}/build/cache-{KERNEL}', f'{R}/src/target/linux/qualcommax'
RAW = f'https://raw.githubusercontent.com/gregkh/linux/v{KERNEL}/'
D = 'arch/arm64/boot/dts/qcom/'

def fetch(path, src=None):
    c = f'{C}/{path}'
    if not os.path.exists(c):
        os.makedirs(os.path.dirname(c), exist_ok=True)
        data = urllib.request.urlopen(RAW + (src or path), timeout=20).read()
        open(c, 'wb').write(data)
    os.makedirs(os.path.dirname(f'{T}/{path}'), exist_ok=True)
    shutil.copy(c, f'{T}/{path}')

def docker(cmd):
    r = subprocess.run(['docker', 'run', '--rm', '--network', 'none', '-v', f'{R}:/w', '-w', f'/w/build/tree-{os.getpid()}',
                        'ux-tools', 'sh', '-c', cmd], text=True, capture_output=True)
    print((r.stdout + r.stderr).strip()[-5000:])
    return r.returncode

shutil.rmtree(T, ignore_errors=True)
base, hunks = {D + 'ipq5018.dtsi'}, []
for p in sorted(glob.glob(f'{O}/patches-{KERNEL.rsplit(".", 1)[0]}/*.patch')):
    for h in re.split(r'(?m)^(?=--- (?:a/|/dev/null))', open(p, errors='replace').read())[1:]:
        h = re.split(r'(?m)^diff --git ', h)[0]
        name = re.search(r'^\+\+\+ b/(\S+)', h, re.M)
        if name and (name[1] == D + 'ipq5018.dtsi' or name[1].startswith('include/dt-bindings/')):
            hunks.append(h.rstrip('\n') + '\n')
            if not h.startswith('--- /dev/null'):
                base.add(name[1])
created = {re.search(r'^\+\+\+ b/(\S+)', h, re.M)[1] for h in hunks if h.startswith('--- /dev/null')}
for f in base - created:
    fetch(f)
open(f'{R}/build/all.patch', 'w').write(''.join(hunks))
print(len(hunks), 'patch sections')
if docker('patch -p1 --no-backup-if-mismatch -i /w/build/all.patch'):
    raise SystemExit('patching failed')

shutil.copytree(f'{O}/files', T, dirs_exist_ok=True)
for f in glob.glob(f'{O}/dts/ipq5018-*.dtsi') + [f'{R}/dts/ipq5018-unifi-express.dts']:
    shutil.copy(f, f'{T}/{D}')
queue, seen = glob.glob(f'{T}/{D}ipq5018*'), set()
while queue:
    s = open(queue.pop()).read()
    inc = re.findall(r'#include\s+<(dt-bindings/[^>]+)>', s)
    if '"linux-event-codes.h"' in s:
        inc.append('dt-bindings/input/linux-event-codes.h')
    for i in set(inc) - seen:
        seen.add(i)
        f = 'include/' + i
        if not os.path.exists(f'{T}/{f}'):
            fetch(f, 'include/uapi/linux/input-event-codes.h' if i.endswith('linux-event-codes.h') else None)
        queue.append(f'{T}/{f}')
rc = docker(f'cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I include -I {D} {D}ipq5018-unifi-express.dts'
            ' -o /w/build/ux.pp && dtc -I dts -O dtb -o /w/build/ux.dtb /w/build/ux.pp && ls -l /w/build/ux.dtb')
shutil.rmtree(T, ignore_errors=True)
raise SystemExit(rc)
