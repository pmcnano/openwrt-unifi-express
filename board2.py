"""Wrap the UX's stock radio tuning files as ath11k board-2.bin files. Usage: board2.py STOCK_FW_DIR OUT_DIR"""
import os, struct, sys

def ie(kind, data):
    return struct.pack('<II', kind, len(data)) + data + b'm' * (-len(data) % 4)

def board2(bdf, ids):
    names = [f'bus=ahb,qmi-chip-id=0,qmi-board-id={i},variant=Ubiquiti-UniFi-Express'.encode() for i in ids]
    return b'QCA-ATH11K-BOARD\0mmm' + ie(0, b''.join(ie(0, n) for n in names) + ie(1, bdf))

if __name__ == '__main__':
    import bdf_patch
    src, out = sys.argv[1:]
    # the stock file suffix is the board id; 255 is what firmware reports when none is programmed
    for chip, path, board in (('IPQ5018', 'IPQ5018/UX/bdwlan.b23', 0x23), ('QCN6122', 'qcn6122/UX/bdwlan.b60', 0x60)):
        bdf = open(f'{src}/{path}', 'rb').read()
        assert len(bdf) == 0x20000, path
        if chip == 'QCN6122':
            bdf = bdf_patch.patch(bdf)
        d = f'{out}/lib/firmware/ath11k/{chip}/hw1.0'
        os.makedirs(d, exist_ok=True)
        open(f'{d}/board-2.bin', 'wb').write(board2(bdf, (board, 255)))
