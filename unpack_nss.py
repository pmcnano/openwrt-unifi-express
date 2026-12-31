"""Take the kernel and root filesystem out of an OpenWrt initramfs-factory.ubi. Usage: unpack_nss.py UBI KERNEL_OUT ROOTFS_OUT"""
import lzma, re, struct, subprocess, sys

ubi, kernel_out, rootfs_out = sys.argv[1:]
b = open(ubi, 'rb').read()
peb = next(s for s in (0x20000, 0x40000) if b[s:s + 4] == b'UBI#')
blocks = {}
for o in range(0, len(b), peb):
    vid, data = struct.unpack('>II', b[o + 16:o + 24])
    if b[o:o + 4] == b'UBI#' and b[o + vid:o + vid + 4] == b'UBI!':
        volume, number = struct.unpack('>II', b[o + vid + 8:o + vid + 16])
        if volume == 0:
            blocks[number] = b[o + data:o + peb]
open('/tmp/fit', 'wb').write(b''.join(blocks[n] for n in sorted(blocks)))
subprocess.run(['dumpimage', '-T', 'flat_dt', '-p', '0', '-o', '/tmp/k', '/tmp/fit'], check=True, capture_output=True)
kernel = lzma.LZMADecompressor(lzma.FORMAT_ALONE).decompress(open('/tmp/k', 'rb').read())
open(kernel_out, 'wb').write(kernel)
for m in re.finditer(re.escape(b'\x28\xb5\x2f\xfd'), kernel):
    root = subprocess.run(['zstd', '-dcq'], input=kernel[m.start():], capture_output=True).stdout
    if root[:6] == b'070701' and len(root) > 5_000_000:
        open(rootfs_out, 'wb').write(root)
        raise SystemExit(print(f'kernel {len(kernel)} bytes, root filesystem {len(root)} bytes'))
raise SystemExit('no root filesystem found')
