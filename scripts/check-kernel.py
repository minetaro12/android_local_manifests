"""Verify the ARM64 payload, concatenated DTBs and installed module inventory offline."""
from pathlib import Path
import hashlib
import struct
import sys
import tarfile
import zlib

def require(ok, reason):
    if not ok:
        raise ValueError(reason)

STOCK_DTB = 'c8a9a008b29ff33b5b361aa36a94a2ab212ab242e197b39e56748eb4477d03c6'

def split(data):
    dec = zlib.decompressobj(31)
    raw = dec.decompress(data, 128*1024**2)
    require(dec.eof and raw[56:60] == b'ARM\x64', 'invalid arm64 Image')
    require(hashlib.sha256(dec.unused_data).hexdigest() == STOCK_DTB, 'stock DTB mismatch')
    return dec.unused_data

def check(folder):
    release = (folder/'kernel.release').read_text().strip()
    print('release', release)
    require(release == '3.18.124-perf', 'unexpected kernel release')
    require((folder/'Module.symvers').stat().st_size > 0, 'missing symbol versions')
    dt = memoryview(split((folder/'Image.gz-dtb').read_bytes()))
    count = rome = 0
    while dt:
        magic, size = struct.unpack_from('>II', dt)
        require(magic == 0xd00dfeed and 40 <= size <= len(dt), 'invalid DTB')
        if b'qcom,sharp-qe44\0' in bytes(dt[:size]):
            rome += 1
        dt = dt[size:]
        count += 1
    print('DTBs', count, 'QE44', rome, 'stock DTB count 102')
    require(rome, 'QE44 DTB absent')
    modules = []
    with tarfile.open(folder/'modules.tar.gz', 'r:gz') as archive:
        for item in archive:
            require(item.isfile() and item.name.endswith('.ko') and item.size < 128*1024**2, item.name)
            data = archive.extractfile(item).read()
            require(data[:5] == b'\x7fELF\x02' and data[18:20] == b'\xb7\0', item.name)
            require(b'vermagic='+release.encode()+b' ' in data, 'vermagic '+item.name)
            require(data.endswith(b'~Module signature appended~\n'), 'unsigned '+item.name)
            modules.append(Path(item.name).name)
    print('modules with signature trailer:', len(modules), *sorted(modules))
    require('synaptics_ts.ko' in modules, 'touch module absent')
    print('Structure only. Signature trust, ABI compatibility and boot remain untested.')

if __name__ == '__main__':
    if sys.argv[1] == '--stock-dtb':
        dt = split(Path(sys.argv[2]).read_bytes())
        if len(sys.argv) == 4:
            Path(sys.argv[3]).write_bytes(dt)
        print('Stock DTB bundle verified:', len(dt), STOCK_DTB)
    else:
        check(Path(sys.argv[1]))
