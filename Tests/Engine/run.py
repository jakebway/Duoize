#!/usr/bin/env python3
"""Tests the engine: python3 Tests/Engine/run.py [some.ipa ...]   Needs clang and zlib; works on Linux and Mac."""
import os, random, struct, subprocess, sys, tempfile, zipfile

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.join(HERE, "..", "..")
T = tempfile.mkdtemp(); CLI = os.path.join(T, "cli")
subprocess.run([os.environ.get("CC", "clang"), "-g", "-O1", "-Wall", "-Wextra", "-Werror", "-fsanitize=address,undefined", "-fno-sanitize-recover=undefined", "-D_GNU_SOURCE",
                f"{HERE}/engine_cli.c", f"{ROOT}/Duoize/Engine/macho.c", f"{ROOT}/Duoize/Engine/ipazip.c", "-lz", "-o", CLI], check=True)
HELPER = "@executable_path/Frameworks/Duo.dylib"
NEW = 0x1b0100

def cli(*a, ok=True):
    r = subprocess.run([CLI, *map(str, a)], capture_output=True, text=True)
    assert r.returncode in (0, 1), r.stderr[-3000:]
    if ok is not None: assert (r.returncode == 0) == ok, (a, r.stdout)
    return r.stdout.strip()

def info(p): return {k: int(v, 16 if k in ("sdk", "minos") else 10) for k, v in (x.split("=") for x in cli("inspect", p).split())}

def macho(sdk=0x120000, version="build", room=512, crypt=0, cpu=0x100000c, signed=False, text=b"", notes=False):
    cmds = [struct.pack("<4I", c, 16, 7, 7) for c in (0x26, 0x2a, 0x29)] if notes else []
    if notes: cmds.insert(1, struct.pack("<2I16s", 0x1b, 24, b"U" * 16))
    if version == "build": cmds.append(struct.pack("<6I", 0x32, 24, 2, 0xd0000, sdk, 0))
    if version == "min": cmds.append(struct.pack("<4I", 0x25, 16, 0xa0000, sdk))
    cmds.append(struct.pack("<6I", 0x2c, 24, 0, 0, crypt, 0))
    if signed: cmds.append(struct.pack("<4I", 0x1d, 16, 0, 0))
    size = sum(map(len, cmds)) + 152
    start = 32 + size + room
    seg = struct.pack("<2I16s4Q4I", 0x19, 152, b"__TEXT", 0, 0x4000, 0, 0x4000, 5, 5, 1, 0)
    sec = struct.pack("<16s16s2Q8I", b"__text", b"__TEXT", start, 64, start, 2, 0, 0, 0x80000400, 0, 0, 0)
    body = seg + sec + b"".join(cmds)
    head = struct.pack("<8I", 0xfeedfacf, cpu, 0, 2, len(cmds) + 1, len(body), 0, 0)
    return (head + body + b"\0" * room + b"\xAA" * 64 + text).ljust(0x4000, b"\xBB")

def save(name, data):
    p = os.path.join(T, name); open(p, "wb").write(data); return p

def diff(a, b): return [i for i in range(len(a)) if a[i] != b[i]]

# --- programs
a = macho(); p = save("a", a); cli("patch", p, hex(NEW)); b = open(p, "rb").read()
assert info(p)["sdk"] == NEW and len(diff(a, b)) <= 4 and len(a) == len(b)                          # only the version changes
for v in ("min", "none"):
    p = save(v, macho(version=v)); cli("patch", p, hex(NEW)); assert info(p)["sdk"] == NEW, v
p = save("newer", macho(sdk=0x1b0300)); cli("patch", p, hex(NEW)); assert info(p)["sdk"] == 0x1b0300   # never lowers a version
cli("exact", p, "1b0000"); assert info(p)["sdk"] == 0x1b0000                                          # unless asked to
p = save("h", a); cli("patch", p, hex(NEW), HELPER); one = open(p, "rb").read(); assert info(p)["helper"] == 1
cli("patch", p, hex(NEW), HELPER); assert open(p, "rb").read() == one                                  # a second time changes nothing
need = (24 + len(HELPER) + 1 + 7) & ~7
for room, signed, ok in ((need + 16, False, True), (need + 8, False, False), (need, True, True), (need - 8, True, False)):
    data = macho(room=room, signed=signed); p = save("r", data); cli("patch", p, hex(NEW), HELPER, ok=ok)
    if not ok: assert open(p, "rb").read() == data                                                     # refused means untouched
data = macho(room=32, notes=True); p = save("tight", data); cli("patch", p, hex(NEW), HELPER); now = open(p, "rb").read()   # the usual minimum still fits
assert info(p)["helper"] == 1 and info(p)["sdk"] == NEW and b"U" * 16 in now and now[600:] == data[600:]
data = macho(crypt=1); p = save("c", data); assert "locked" in cli("patch", p, hex(NEW), ok=False) and open(p, "rb").read() == data
p = save("32", struct.pack("<8I", 0xfeedface, 12, 0, 2, 0, 0, 0, 0)); assert info(p)["arm64"] == 0; assert "32-bit" in cli("patch", p, hex(NEW), ok=False)
p = save("ui", macho(text=b"\0_$s7SwiftUI3AppPAAE4mainyyFZ\0")); assert info(p)["swiftui"] == 1
fat = lambda *s: struct.pack(">2I", 0xcafebabe, len(s)) + b"".join(struct.pack(">5I", c, 0, 0x4000 * (i + 1), 0x4000, 14) for i, (c, _) in enumerate(s))
old = macho(cpu=12)
both = fat((12, old), (0x100000c, a)).ljust(0x4000, b"\0") + old + a
p = save("fat", both); assert info(p)["slices"] == 2; cli("patch", p, hex(NEW), HELPER)
g = open(p, "rb").read(); assert g[:0x8000] == both[:0x8000] and info(p)["sdk"] == NEW                    # the 32-bit half is untouched
p = save("fatbad", fat((0x100000c, a), (0x100000c, a)).ljust(0x4000, b"\0") + a + macho(crypt=1)); before = open(p, "rb").read()
cli("patch", p, hex(NEW), ok=False); assert open(p, "rb").read() == before                             # all or nothing

# --- zips
def records(z): return {i.filename: (i.CRC, i.file_size, i.compress_size, i.compress_type, i.external_attr, i.date_time) for i in z.infolist()}

def check_copy(ipa, names):
    out = os.path.join(T, "out.ipa"); f1 = save("new1", os.urandom(300_000) + b"x" * 700_000); edits = []
    for n in names: edits += [n, f1]
    cli("copy", ipa, out, *edits, "Payload/Added.dylib", f1)
    with zipfile.ZipFile(ipa) as x, zipfile.ZipFile(out) as y:
        assert y.testzip() is None
        rx, ry = records(x), records(y)
        assert [n for n in rx] == [n for n in ry if n != "Payload/Added.dylib"]
        for n in rx:
            if n not in names: assert rx[n] == ry[n], n
            else: assert y.read(n) == open(f1, "rb").read() and rx[n][4] == ry[n][4]
        assert y.getinfo("Payload/Added.dylib").external_attr >> 16 == 0o100755
    if subprocess.run(["which", "unzip"], capture_output=True).returncode == 0: subprocess.run(["unzip", "-tqq", out], check=True)
    os.remove(out)

ipa = os.path.join(T, "t.ipa")
with zipfile.ZipFile(ipa, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("Payload/", b"")
    z.writestr("Payload/A.app/A", a); z.writestr("Payload/A.app/empty", b""); z.writestr("Payload/A.app/Info.plist", b"<plist/>", zipfile.ZIP_STORED)
    z.writestr("Payload/A.app/é 文.txt", b"hi" * 9999)
    with z.open("Payload/A.app/stream", "w", force_zip64=True) as s: s.write(b"z" * 100_000)
    link = zipfile.ZipInfo("Payload/A.app/link"); link.external_attr = 0o120777 << 16; z.writestr(link, "A")
check_copy(ipa, ["Payload/A.app/A", "Payload/A.app/Info.plist", "Payload/A.app/empty"])
class Pipe:                                                                                            # forces sizes written after the data
    def __init__(s, f): s.f = f
    def write(s, b): return s.f.write(b)
    def flush(s): s.f.flush()
with open(ipa + "s", "wb") as f, zipfile.ZipFile(Pipe(f), "w", zipfile.ZIP_DEFLATED) as z: z.writestr("Payload/A.app/A", a); z.writestr("b", b"b" * 5000)
check_copy(ipa + "s", ["Payload/A.app/A"])
with zipfile.ZipFile(ipa + "m", "w") as z:
    for i in range(66_000): z.writestr(f"Payload/{i}", b"")
check_copy(ipa + "m", ["Payload/7"])

if "--big" in sys.argv:                                                                                # an app over 4 GB
    sys.argv.remove("--big"); big = os.path.join(T, "big.ipa"); blob = os.urandom(1 << 20)
    with zipfile.ZipFile(big, "w", zipfile.ZIP_STORED) as z:
        z.writestr("Payload/A.app/A", a)
        with z.open("Payload/A.app/data", "w", force_zip64=True) as s:
            for _ in range(4300): s.write(blob)
        z.writestr("Payload/A.app/last", b"end")
    check_copy(big, ["Payload/A.app/A", "Payload/A.app/last"]); os.remove(big)

# --- damaged files must give an error or a valid result, never a crash
random.seed(1); raw = open(ipa, "rb").read()
for i in range(400):
    d = bytearray(raw); lo = len(d) - 900 if i % 2 else 0
    for _ in range(random.randint(1, 12)): d[random.randrange(lo, len(d))] = random.choice((0, 0xff, 0x7f, random.randrange(256)))
    if i % 7 == 0: d = d[:random.randrange(len(d))]
    q = save("bad.ipa", d); cli("copy", q, os.path.join(T, "bad.out"), "Payload/A.app/A", p, ok=None); cli("extract", q, "Payload/A.app/A", os.path.join(T, "x"), ok=None)
for i in range(600):
    d = bytearray(random.choice((a, both)))
    base = random.choice((0, 0x8000)) if len(d) > 0x4000 else 0
    for _ in range(random.randint(1, 8)): d[base + random.randrange(0, 360)] = random.choice((0, 0xff, 0x7f, random.randrange(256)))
    q = save("bad", d); cli("inspect", q, ok=None); cli("patch", q, hex(NEW), HELPER, ok=None)

# --- real apps
for ipa in sys.argv[1:]:
    with zipfile.ZipFile(ipa) as z: names = [i.filename for i in z.infolist() if i.filename.count("/") == 2 and z.open(i).read(4) in (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe")]
    main = names[0]; q = os.path.join(T, "main")
    cli("extract", ipa, main, q); print(os.path.basename(ipa), main, info(q)); before = open(q, "rb").read()
    cli("patch", q, "1b0400", HELPER); after = open(q, "rb").read(); d = diff(before[:65536], after[:65536])
    assert before[65536:] == after[65536:] and info(q)["sdk"] == 0x1b0400 and info(q)["helper"] == 1; print("  bytes changed:", len(d))
    check_copy(ipa, [main])
print("engine: all good")
