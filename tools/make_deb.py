#!/usr/bin/env python3
"""打包 .deb（不依赖 dpkg-deb）：python3 make_deb.py NoAds.dylib out/ [--rootless]"""
import argparse, io, os, tarfile, time

CONTROL = """Package: com.coolapk.noads
Name: NoAds (酷安去广告)
Version: 1.0.0
Architecture: iphoneos-arm64
Description: 去掉酷安全部广告（本地/云端下发）与遥测上报
Maintainer: local
Author: local
Section: Tweaks
Depends: mobilesubstrate
"""

FILTER = """{ Filter = { Bundles = ( "com.coolapk.app" ); }; }
"""


def tar_gz(files):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w:gz', format=tarfile.GNU_FORMAT) as t:
        for name, (path, mode) in files.items():
            data = path if isinstance(path, bytes) else open(path, 'rb').read()
            ti = tarfile.TarInfo(name)
            ti.size = len(data); ti.mode = mode
            ti.mtime = int(time.time()); ti.uid = ti.gid = 0
            ti.uname = ti.gname = 'root'
            t.addfile(ti, io.BytesIO(data))
    return buf.getvalue()


def ar(members):
    out = io.BytesIO()
    out.write(b'!<arch>\n')
    for name, data in members:
        hdr = '%-16s%-12d%-6d%-6d%-8s%-10d`\n' % (name, int(time.time()), 0, 0, '100644', len(data))
        out.write(hdr.encode())
        out.write(data)
        if len(data) % 2:
            out.write(b'\n')
    return out.getvalue()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('dylib'); ap.add_argument('outdir')
    ap.add_argument('--rootless', action='store_true')
    ap.add_argument('--name', default='NoAds')
    a = ap.parse_args()
    os.makedirs(a.outdir, exist_ok=True)

    prefix = 'var/jb/' if a.rootless else ''
    libdir = prefix + 'Library/MobileSubstrate/DynamicLibraries/'
    control = {'./control': (CONTROL.encode(), 0o644)}
    data = {
        './' + libdir + a.name + '.dylib': (a.dylib, 0o755),
        './' + libdir + a.name + '.plist': (FILTER.encode(), 0o644),
    }
    deb = ar([
        ('debian-binary', b'2.0\n'),
        ('control.tar.gz', tar_gz(control)),
        ('data.tar.gz', tar_gz(data)),
    ])
    suffix = '_rootless' if a.rootless else ''
    out = os.path.join(a.outdir, 'com.coolapk.noads_1.0.0%s.deb' % suffix)
    open(out, 'wb').write(deb)
    print('wrote %s (%.1f KB)' % (out, len(deb) / 1024))


if __name__ == '__main__':
    main()
