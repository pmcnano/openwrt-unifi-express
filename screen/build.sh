#!/bin/sh
# Build the static arm64 screen program into build/ux-screen. Needs dl/qrcodegen and dl/font.
set -e
cd "$(dirname "$0")/.."
python3 - <<'PY'
import re
out='#include <stdint.h>\n'
for n,f in (('font8x16','font8x16.c'),('font6x10','font6x10.c')):
    s=open('dl/font/'+f).read(); s=s[s.index('{ 0, 0, FONTDATAMAX'):] if 'FONTDATAMAX, 0 }' in s else s
    s=re.sub(r'/\*.*?\*/','',s[s.index('FONTDATAMAX, 0 },')+17:s.index('};') if '};' in s else None],flags=re.S)
    v=re.findall(r'0x[0-9a-fA-F]{2}',s); assert len(v)==256*int(n[-2:]),(n,len(v))
    out+=f'static const uint8_t {n}[]={{{",".join(v)}}};\n'
open('build/fonts.h','w').write(out)
PY
docker run --rm -v "$PWD:/w" -w /w alpine:3 sh -c 'apk add -q gcc musl-dev linux-headers && gcc -O2 -Wall -Wextra -static -s -Ibuild -Idl/qrcodegen -o build/ux-screen screen/ux-screen.c dl/qrcodegen/qrcodegen.c'
ls -l build/ux-screen
