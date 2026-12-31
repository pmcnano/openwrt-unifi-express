"""Take the root filesystem out of an OpenWrt initramfs FIT image. Usage: unpack_initramfs.py IMAGE OUT"""
import lzma, re, subprocess, sys, zlib

image, out = sys.argv[1:]
subprocess.run(['dumpimage', '-T', 'flat_dt', '-p', '0', '-o', '/tmp/kernel.gz', image], check=True, capture_output=True)
kernel = zlib.decompressobj(31).decompress(open('/tmp/kernel.gz', 'rb').read())

def zstd(data):
    # the compressed archive is followed by the rest of the kernel, so zstd ends with an error
    return subprocess.run(['zstd', '-dcq'], input=data, capture_output=True).stdout

KINDS = ((b'\xfd7zXZ\0', lambda d: lzma.LZMADecompressor().decompress(d)), (b'\x28\xb5\x2f\xfd', zstd),
         (b'\x1f\x8b\x08', lambda d: zlib.decompressobj(31).decompress(d)),
         (b'\x5d\0\0', lambda d: lzma.LZMADecompressor(lzma.FORMAT_ALONE).decompress(d)))
for magic, unpack in KINDS:
    for m in re.finditer(re.escape(magic), kernel):
        try:
            data = unpack(kernel[m.start():])
        except Exception:
            continue
        if data[:6] == b'070701' and len(data) > 5_000_000:
            open(out, 'wb').write(data)
            raise SystemExit(print(f'{out}: {len(data)} bytes'))
raise SystemExit('no root filesystem found in the kernel')
