"""Clear the option byte at 0x45c in a raw ath11k tuning or calibration file and fix its checksum.
Every Ubiquiti QCN6122 file sets it to 3 and no board OpenWrt supports does. Usage: bdf_patch.py IN OUT [--board2]"""
import struct, sys
import board2

FLAG = 0x45c

def checksum(b):
    x = 0
    for (v,) in struct.iter_unpack('<H', b):
        x ^= v
    return x

def patch(data):
    b = bytearray(data)
    assert len(b) == 0x20000 and checksum(b) == 0xffff and b[FLAG] == 3
    b[FLAG] = 0
    b[0xa:0xc] = b'\0\0'
    b[0xa:0xc] = struct.pack('<H', checksum(b) ^ 0xffff)
    assert checksum(b) == 0xffff
    return bytes(b)

if __name__ == '__main__':
    out = patch(open(sys.argv[1], 'rb').read())
    open(sys.argv[2], 'wb').write(board2.board2(out, (0x60, 255)) if '--board2' in sys.argv else out)
