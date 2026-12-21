"""Offline S3-SH Linux 3.18 module signature and version checks on collected results."""
from pathlib import Path
import struct
import sys
import tarfile
import zlib
from cryptography import x509
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import padding

folder = Path(sys.argv[1])
cert = (folder/'signing_key.x509').read_bytes()
key = x509.load_der_x509_certificate(cert).public_key()
kernel = zlib.decompress((folder/'Image.gz-dtb').read_bytes(), 31)
if cert not in kernel:
    raise ValueError('module certificate not embedded')
symbols = {}
for line in (folder/'Module.symvers').read_text().splitlines():
    crc, name, *_ = line.split()
    symbols[name.encode()] = int(crc, 16)
magic = b'~Module signature appended~\n'


def verify(data):
    if not data.endswith(magic):
        raise ValueError('missing trailer')
    end = len(data)-len(magic)-12
    algo, digest, fmt, signer, kid, size = struct.unpack_from('>5B3xI', data, end)
    if (algo, digest, fmt) != (1, 6, 1) or size != key.key_size//8+2:
        raise ValueError('unexpected signature format')
    payload = data[:end-size-kid-signer]
    key.verify(data[end-size+2:end], payload, padding.PKCS1v15(), hashes.SHA512())
    shoff, = struct.unpack_from('<Q', payload, 40)
    stride, count, names = struct.unpack_from('<HHH', payload, 58)
    def section(i):
        start, length = struct.unpack_from('<QQ', payload, shoff+stride*i+24)
        return payload[start:start+length]
    strings = section(names)
    for i in range(count):
        offset, = struct.unpack_from('<I', payload, shoff+stride*i)
        if strings[offset:].split(b'\0',1)[0] == b'__versions':
            versions = section(i)
            if not versions or len(versions)%64:
                raise ValueError('invalid version records')
            for crc, raw in struct.iter_unpack('<Q56s', versions):
                name = raw.rstrip(b'\0')
                if symbols.get(name) != crc:
                    raise ValueError('symbol version mismatch: '+repr(name))
            return len(versions)//64
    raise ValueError('no __versions section')


with tarfile.open(folder/'modules.tar.gz','r:gz') as archive:
    checked = 0
    for item in archive:
        if not item.isfile() or not item.name.endswith('.ko'):
            raise ValueError(item.name)
        n = verify(archive.extractfile(item).read())
        print(Path(item.name).name,'signature OK, symbol versions:',n)
        checked += 1
    if not checked:
        raise ValueError('no modules')
    print('Verified modules:',checked)
