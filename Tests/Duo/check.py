#!/usr/bin/env python3
"""Patches small old-style apps with Duoize's own code and opens them on the iPhone Duo simulator, folded and unfolded.
Needs a Mac with Xcode 27.1 or later. Writes report/ (screenshots and results.txt). Started by the "Duo check" workflow."""
import os, plistlib, re, shutil, subprocess, sys, time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..")); os.chdir(ROOT)
W, OUT = "/tmp/duo", os.path.join(ROOT, "report"); shutil.rmtree(W, ignore_errors=True); os.makedirs(W); os.makedirs(OUT, exist_ok=True)
S = "Tests/Duo/samples"; results = []; failed = []

def sh(*a, ok=True, timeout=300):
    r = subprocess.run([str(x) for x in a], capture_output=True, text=True, timeout=timeout)
    if ok and r.returncode: raise RuntimeError(f"FAILED {' '.join(map(str, a))}\n{r.stdout[-3000:]}\n{r.stderr[-6000:]}")
    return r.stdout + (r.stderr if not ok else "")

def say(line): print(line, flush=True); results.append(line)
def expect(what, good): say(f"{'PASS' if good else 'FAIL'} {what}"); failed.append(what) if not good else None

SDK = sh("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path").strip(); SIMVER = sh("xcrun", "--sdk", "iphonesimulator", "--show-sdk-version").strip()
say(f"simulator SDK {SIMVER}")
TARGET = ["-target", "arm64-apple-ios17.0-simulator", "-isysroot", SDK]
sh("bash", "Scripts/build-helper.sh", "iphonesimulator", f"{W}/DuoHelper.bin")
for c in ("macho", "ipazip"): sh("xcrun", "clang", "-O2", "-c", f"Duoize/Engine/{c}.c", "-o", f"{W}/{c}.o")
sh("xcrun", "swiftc", "-parse-as-library", "-O", "-import-objc-header", "Duoize/Engine/Engine-Bridging-Header.h", "Duoize/Engine/Patcher.swift", "Tests/Duo/cli.swift", f"{W}/macho.o", f"{W}/ipazip.o", "-lz", "-o", f"{W}/duoize")
sh("clang", "-fobjc-arc", "-framework", "Foundation", "-o", f"{W}/hinge", "Tests/Duo/duo-hinge.m")

def sample(name, kind, plist):
    app = f"{W}/{name}/Payload/{name}.app"; os.makedirs(app)
    if kind == "SWIFTUI": sh("xcrun", "swiftc", "-parse-as-library", "-sdk", SDK, "-target", "arm64-apple-ios17.0-simulator", f"{S}/OldSwiftUI.swift", "-o", f"{app}/{name}")
    else: sh("xcrun", "clang", *TARGET, "-fobjc-arc", f"-D{kind}", "-framework", "UIKit", "-framework", "Foundation", "-framework", "CoreGraphics", f"{S}/Old.m", "-o", f"{app}/{name}")
    if kind == "STORY": sh("xcrun", "ibtool", "--compile", f"{app}/Main.storyboardc", "--target-device", "iphone", "--minimum-deployment-target", "17.0", f"{S}/Main.storyboard")
    sh("xcrun", "vtool", "-set-build-version", "iossim", "15.0", "18.0", "-replace", "-output", f"{app}/x", f"{app}/{name}"); os.replace(f"{app}/x", f"{app}/{name}"); os.chmod(f"{app}/{name}", 0o755)
    info = {"CFBundleExecutable": name, "CFBundleIdentifier": f"test.{name.lower()}", "CFBundleName": name, "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1",
            "MinimumOSVersion": "15.0", "DTPlatformVersion": "18.0", "DTSDKName": "iphonesimulator18.0", "UIDeviceFamily": [1], "UILaunchScreen": {}, "CFBundleSupportedPlatforms": ["iPhoneSimulator"],
            "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"], "CFBundleURLTypes": [{"CFBundleURLSchemes": [name.lower()]}], **plist}
    plistlib.dump(info, open(f"{app}/Info.plist", "wb"), fmt=plistlib.FMT_BINARY)
    subprocess.run(["zip", "-qry", f"../{name}.ipa", "Payload"], cwd=f"{W}/{name}", check=True)
    return f"{W}/{name}.ipa"

UDID = None
def sim(*a, ok=True): return sh("xcrun", "simctl", *a, ok=ok)

def install(ipa, tag):
    d = f"{W}/run-{tag}"; shutil.rmtree(d, ignore_errors=True); sh("unzip", "-q", ipa, "-d", d)
    app = f"{d}/Payload/" + os.listdir(f"{d}/Payload")[0]
    for lib in (os.listdir(f"{app}/Frameworks") if os.path.isdir(f"{app}/Frameworks") else []): sh("codesign", "-fs", "-", f"{app}/Frameworks/{lib}")
    sh("codesign", "-fs", "-", app)
    bid = plistlib.load(open(f"{app}/Info.plist", "rb"))["CFBundleIdentifier"]
    sim("uninstall", UDID, bid, ok=False); sim("install", UDID, app)
    return bid

def lines(bid):
    p = os.path.join(sim("get_app_container", UDID, bid, "data").strip(), "Documents/report.txt")
    return open(p).read().splitlines() if os.path.exists(p) else []

def last_size(bid):
    for l in reversed(lines(bid)):
        m = re.match(r"layout view=(\d+)x(\d+)(?: screen=(\d+)x(\d+))?", l)
        if m: return tuple(int(x) for x in m.groups() if x)
    return ()

def alive(bid): return bid in sim("spawn", UDID, "launchctl", "list", ok=False)
def shot(name, display): sim("io", UDID, "screenshot", f"--display={display}", f"{OUT}/{name}.png", ok=False)
def fold(angle): print(sh(f"{W}/hinge", "-d", UDID, angle, ok=False).strip()); time.sleep(5)

def run(ipa, tag, pictures=True):
    bid = install(ipa, tag); fold("closed"); sim("launch", UDID, bid, ok=False); time.sleep(4)
    if not alive(bid): return bid, False, (), ()
    small = last_size(bid)
    if pictures: shot(f"{tag}-folded", 1)
    fold("flat"); big = last_size(bid)
    if pictures: shot(f"{tag}-open", 3)
    say(f"     {tag}: folded {small}, open {big}")
    return bid, alive(bid), small, big

def duoize(ipa, tag, style="whole", fix="nofix", helper=f"{W}/DuoHelper.bin"):
    out = f"{W}/{tag}.ipa"; say("     " + sh(f"{W}/duoize", ipa, out, helper, style, fix).strip().replace("\n", " |")); return out

scene = {"UIApplicationSupportsMultipleScenes": False, "UISceneConfigurations": {"UIWindowSceneSessionRoleApplication": [{"UISceneConfigurationName": "D", "UISceneDelegateClassName": "OldSceneDelegate"}]}}

def section(fn):                       # one broken part must not hide the results of the others
    try: fn()
    except Exception as e: expect(f"{fn.__name__} finished ({type(e).__name__}: {str(e)[-1500:]})", False)

code = sample("OldCode", "CODE", {})

def start():
    global UDID
    UDID = re.findall(r"iPhone Duo[^(]*\(([0-9A-F-]{36})\)", sim("list", "devices", "available"))[-1]
    sim("boot", UDID, ok=False); sh("xcrun", "simctl", "bootstatus", UDID, "-b", timeout=900); time.sleep(10); say("simulator is up")

def before():
    # What an untouched app gets, so the "after" means something.
    _, up, _, _ = run(code, "code-before"); expect("untouched app opens", up)

def label_only():
    # Control: only the new label, no helper. iOS is expected to refuse it; if not, the helper isn't needed any more.
    label = f"{W}/label"; shutil.copytree(f"{W}/OldCode", label); exe = f"{label}/Payload/OldCode.app/OldCode"
    sh("xcrun", "vtool", "-set-build-version", "iossim", "15.0", "27.1", "-replace", "-output", exe + "x", exe); os.replace(exe + "x", exe); os.chmod(exe, 0o755)
    subprocess.run(["zip", "-qry", "../label.ipa", "Payload"], cwd=label, check=True)
    _, up, _, _ = run(f"{W}/label.ipa", "code-label-only", False); say(f"     label only, no helper: {'opens' if up else 'crashes'}")

def older(ipa, tag):
    bid, up, small, big = run(duoize(ipa, tag + "-after"), tag + "-after")
    expect(f"{tag}: opens", up)
    if not up: return
    expect(f"{tag}: whole outer screen", small[:2] == (466, 678)); expect(f"{tag}: whole inner screen", big[:2] == (951, 669)); expect(f"{tag}: size answers match", big[2:] == big[:2])
    ev = [l for l in lines(bid) if l.startswith("event")]; expect(f"{tag}: launch order", ev[1:2] == ["event active"]); expect(f"{tag}: storyboard window ready at launch", tag != "story" or ev[0].endswith("window=1"))
    sim("launch", UDID, "com.apple.Preferences"); time.sleep(4); sim("launch", UDID, bid); time.sleep(4)
    ev = [l[6:] for l in lines(bid) if l.startswith("event")]; say("     events: " + ", ".join(ev))
    expect(f"{tag}: background and return", ev[1:6] == ["active", "resign", "background", "foreground", "active"])

def older_code(): older(code, "code")
def older_storyboard(): older(sample("OldStory", "STORY", {"UIMainStoryboardFile": "Main"}), "story")

def modern():
    scene = {"UIApplicationSupportsMultipleScenes": False, "UISceneConfigurations": {"UIWindowSceneSessionRoleApplication": [{"UISceneConfigurationName": "D", "UISceneDelegateClassName": "OldSceneDelegate"}]}}
    ipa = sample("OldScene", "SCENE", {"UIApplicationSceneManifest": scene, "UIRequiresFullScreen": True})
    _, up, _, big = run(duoize(ipa, "scene-after"), "scene-after"); expect("scene app: opens full screen", up and big[:2] == (951, 669)); say(f"     without the size fix the app believes {big[2:]}")
    _, up, _, big = run(duoize(ipa, "scene-fix", fix="fix"), "scene-fix"); expect("scene app with size fix", up and big == (951, 669, 951, 669))
    _, up, _, big = run(duoize(f"{W}/scene-fix.ipa", "scene-clear", style="clear", fix="fix"), "scene-clear"); expect("adjusted to clear of camera", up and big[:2] == (871, 669))

def swiftui():
    _, up, _, big = run(duoize(sample("OldSwiftUI", "SWIFTUI", {}), "swiftui-after"), "swiftui-after"); expect("SwiftUI app: opens full screen", up and big[:2] == (951, 669))

def duoize_itself():
    sim("install", UDID, sys.argv[1]); me = "com.jakebway.duoize"
    shutil.copy(code, "/tmp/duoize-test.ipa")
    for step in ("empty", "ready", "done"):
        fold("closed"); sim("terminate", UDID, me, ok=False); sim("launch", UDID, me, "-step", step); time.sleep(6)
        expect(f"Duoize runs ({step})", alive(me)); shot(f"app-{step}-folded", 1); fold("flat"); shot(f"app-{step}-open", 3)

try:
    for part in [start, duoize_itself, before, label_only, older_code, older_storyboard, modern, swiftui]: section(part)
finally:
    crashes = os.path.expanduser("~/Library/Logs/DiagnosticReports")
    for f in sorted(os.listdir(crashes) if os.path.isdir(crashes) else [])[:6]:
        if f.startswith(("Old", "Duoize")): shutil.copy(f"{crashes}/{f}", f"{OUT}/{f}.txt")
    say(f"{len(failed)} failed"); open(f"{OUT}/results.txt", "w").write("\n".join(results) + "\n")
sys.exit(1 if failed else 0)
