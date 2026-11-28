#!/usr/bin/env python3
"""把 dylib 注入 IPA：拷贝到 .app/Frameworks + 加 LC_LOAD_DYLIB + 清签名 + 重打包。

用法:
  python3 inject_dylib.py in.ipa out.ipa NoAds.dylib [--exec CoolMarket] [--sign -]
"""
import argparse, os, shutil, struct, subprocess, sys, tempfile, zipfile

LC_LOAD_DYLIB = 0xC
MH_MAGIC_64 = 0xFEEDFACF


def read_header(data, off=0):
    magic = struct.unpack_from('<I', data, off)[0]
    if magic != MH_MAGIC_64:
        raise SystemExit('不是 64 位 Mach-O (magic=%#x)' % magic)
    ncmds, sizeofcmds = struct.unpack_from('<II', data, off + 16)
    return ncmds, sizeofcmds


def first_section_offset(data, off=0):
    ncmds, sizeofcmds = read_header(data, off)
    p = off + 32
    first = None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from('<II', data, p)
        if cmd == 0x19:  # LC_SEGMENT_64
            nsects = struct.unpack_from('<I', data, p + 64)[0]
            sp = p + 72
            for _ in range(nsects):
                s_off = struct.unpack_from('<I', data, sp + 48)[0]
                if s_off > 0 and (first is None or s_off < first):
                    first = s_off
                sp += 80
        p += size
    return first or 0x4000


def add_load_dylib(data, path):
    ncmds, sizeofcmds = read_header(data)
    end = 32 + sizeofcmds
    name = path.encode() + b'\0'
    lc_size = (24 + len(name) + 7) // 8 * 8
    limit = first_section_offset(data)
    if end + lc_size > limit:
        raise SystemExit('头部空间不足: need %d, only %d (end=%#x limit=%#x)'
                         % (lc_size, limit - end, end, limit))

    lc = struct.pack('<IIIIII', LC_LOAD_DYLIB, lc_size, 24, 2, 0x10000, 0x10000)
    lc += name
    lc += b'\0' * (lc_size - len(lc))
    data[end:end + lc_size] = lc
    struct.pack_into('<II', data, 16, ncmds + 1, sizeofcmds + lc_size)
    print('[inject] LC_LOAD_DYLIB %s (%d bytes) @ %#x' % (path, lc_size, end))


def strip_signatures(root):
    """递归清掉所有 _CodeSignature / SC_Info（含 Frameworks、PlugIns）"""
    n = 0
    for dirpath, dirs, files in os.walk(root):
        for d in list(dirs):
            if d in ('_CodeSignature', 'SC_Info'):
                shutil.rmtree(os.path.join(dirpath, d)); dirs.remove(d); n += 1
        for f in files:
            if f == 'embedded.mobileprovision':
                os.remove(os.path.join(dirpath, f)); n += 1
    return n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('ipa'); ap.add_argument('out'); ap.add_argument('dylib')
    ap.add_argument('--exec', default='CoolMarket')
    ap.add_argument('--load-path', default='@executable_path/Frameworks/NoAds.dylib')
    ap.add_argument('--sign', default=None, help='例如 - 表示 ad-hoc（仅 macOS）')
    a = ap.parse_args()

    tmp = tempfile.mkdtemp(prefix='noads_inject_')
    try:
        with zipfile.ZipFile(a.ipa) as z:
            names = z.namelist()
            appdir = next(n.split('/')[1] for n in names if n.startswith('Payload/'))
            app = os.path.join(tmp, 'Payload', appdir)
            z.extractall(tmp)
        binpath = os.path.join(app, a.exec)
        if not os.path.exists(binpath):
            raise SystemExit('找不到可执行文件 %s' % binpath)

        fw = os.path.join(app, 'Frameworks')
        os.makedirs(fw, exist_ok=True)
        shutil.copy2(a.dylib, os.path.join(fw, os.path.basename(a.dylib)))
        print('[inject] dylib -> Frameworks/%s' % os.path.basename(a.dylib))

        data = bytearray(open(binpath, 'rb').read())
        add_load_dylib(data, a.load_path)
        open(binpath, 'wb').write(data)

        print('[inject] removed %d signature/SC_Info paths' % strip_signatures(os.path.join(tmp, 'Payload')))

        if a.sign:
            if sys.platform != 'darwin':
                print('[inject] 非 macOS，跳过 codesign（TrollStore 装机时会自行签名）')
            else:
                subprocess.check_call(['codesign', '--force', '--deep', '--sign', a.sign, app])
                print('[inject] codesign --sign %s ok' % a.sign)

        out = os.path.abspath(a.out)
        if os.path.exists(out):
            os.remove(out)
        with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=6) as zo:
            for root, dirs, files in os.walk(os.path.join(tmp, 'Payload')):
                dirs.sort(); files.sort()
                for f in files:
                    full = os.path.join(root, f)
                    arc = os.path.relpath(full, tmp).replace(os.sep, '/')
                    zi = zipfile.ZipInfo(arc, date_time=(2024, 1, 1, 0, 0, 0))
                    zi.compress_type = zipfile.ZIP_DEFLATED
                    zi.external_attr = 0o644 << 16
                    with open(full, 'rb') as fh, zo.open(zi, 'w') as w:
                        shutil.copyfileobj(fh, w, 1 << 20)
        print('[inject] 输出 %s (%.1f MB)' % (out, os.path.getsize(out) / 1e6))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == '__main__':
    main()
