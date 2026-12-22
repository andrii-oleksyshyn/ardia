import base64, importlib.machinery, importlib.util, os, pathlib, re, subprocess, time
loader = importlib.machinery.SourceFileLoader("film", "scripts/agent/film-android")
film = importlib.util.module_from_spec(importlib.util.spec_from_loader("film", loader)); loader.exec_module(film)
assert film.on_a_github_hosted_runner()
film.OUT.mkdir(parents=True, exist_ok=True)
sdk = pathlib.Path(os.environ["ANDROID_HOME"])
os.environ["PATH"] = f"{sdk / 'platform-tools'}:{pathlib.Path.home() / '.cargo/bin'}:{os.environ['PATH']}"
os.environ.update(JAVA_HOME=os.environ["JAVA_HOME_17_X64"], ARDIA_MOBILE_PROFILE="mobile-ci")
film.run(["sudo", "chmod", "666", "/dev/kvm"]); film.run(["sudo", "rm", "-rf", "/usr/share/dotnet", "/opt/ghc", "/usr/local/share/boost"])
prepare, device = film.PREPARE_SOURCE.read_text(), film.Device()
image = film.install_sdk(sdk, "35")
import subprocess as sp
prepare = prepare.replace("import android.util.Log\n", "import android.app.UiAutomation\nimport android.os.Bundle\nimport android.util.Log\nimport android.view.accessibility.AccessibilityNodeInfo\n") + """
class ReadLetters {
    @Test
    fun readLetters() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val ui = instrumentation.getUiAutomation(UiAutomation.FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES)
        Thread.sleep(2000)
        val letter = Bundle().apply { putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_MOVEMENT_GRANULARITY_INT, AccessibilityNodeInfo.MOVEMENT_GRANULARITY_CHARACTER) }
        for (step in InstrumentationRegistry.getArguments().getString("steps").orEmpty().split(',')) {
            val field = ui.rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
            val action = if (step == "back") AccessibilityNodeInfo.ACTION_PREVIOUS_AT_MOVEMENT_GRANULARITY else AccessibilityNodeInfo.ACTION_NEXT_AT_MOVEMENT_GRANULARITY
            val done = field?.performAction(action, letter)
            Thread.sleep(2500)
            field?.refresh()
            Log.w("FilmAndroid", "letter $step done=$done text=${field?.text} cursor=${field?.textSelectionStart}")
        }
    }
}
"""
sp.run(["git", "fetch", "--depth", "1", "origin", "d3b29dbb5c09b8fabb4b5339449735c5799aed6b"], cwd=film.ROOT, check=True)
ui = film.ROOT / "apps/android/app/src/main/kotlin/com/ardia/android/ui"
gradle = film.ROOT / "apps/android/app/build.gradle.kts"
gradle_kept = gradle.read_text()
builds = {"with the labels moved": film.build("labels", prepare)}
gradle.write_text(gradle_kept)
sp.run(["git", "checkout", "d3b29dbb5c09b8fabb4b5339449735c5799aed6b", "--", str(ui)], cwd=film.ROOT, check=True)
(ui / "FieldLabel.kt").unlink()
builds["13688"] = film.build("after", prepare)
film.run(["./gradlew", "--stop"], film.OUT / "stop.log", cwd=film.ROOT / "apps/android")
film.boot(sdk, image, device)
film.until(lambda: "launcher" in device.shell("dumpsys window | grep mCurrentFocus", may_fail=True).lower(), 90)
READER = "com.google.android.marvin.talkback"
SERVICE = f"{READER}/com.google.android.marvin.talkback.TalkBackService"
def reader(on):
    device.shell(f"settings put secure enabled_accessibility_services {SERVICE if on else 'null'}")
    device.shell(f"settings put secure accessibility_enabled {int(on)}")
    time.sleep(8 if on else 3)
def field():
    nodes = list(device.screen().iter("node"))
    text = next((n.get("text") for n in nodes if "EditText" in n.get("class", "")), None)
    label = next((n.get("content-desc") for n in nodes if n.get("content-desc", "").startswith("Address")), None)
    return text, label
def do(shots, *steps):
    for verb, value in steps:
        problem = device.step(verb, value, shots)
        if problem: print("STEP", verb, value, "->", problem[:300])
def visit(shots):
    for _ in range(6):
        do(shots, ("open", "https://example.com"))
        if film.until(lambda: film.found(device.screen(), "Example Domain"), 25): break
    else: raise RuntimeError("example.com never loaded")
    do(shots, ("wait", "3"), ("tap", "Tabs, "), ("wait", "1"), ("tap", "New Tab"), ("wait", "2"))
def fresh(shots):
    for _ in range(3):
        if film.found(device.screen(), "Search Tabs"): break
        device.shell("input keyevent BACK"); time.sleep(1.2)
    do(shots, ("tap", "New Tab"), ("wait", "2"))
def completed(): return "example.com" in " ".join(filter(None, field()))
print("root:", device.adb("root", may_fail=True).strip()); time.sleep(4); device.adb("wait-for-device")
device.shell(f"pm grant {READER} android.permission.POST_NOTIFICATIONS", may_fail=True)
reader(True); device.shell("input keyevent KEYCODE_HOME"); time.sleep(2); reader(False)
where = f"/data/user_de/0/{READER}/shared_prefs"; name = f"{where}/{READER}_preferences.xml"
text = device.shell(f"cat {name}", may_fail=True); extra = '<string name="pref_log_level">2</string>'
text = text.replace("</map>", extra + "</map>")
owner = device.shell(f"stat -c %u:%g /data/user_de/0/{READER}").strip()
device.shell(f"am force-stop {READER}")
device.shell(f"echo {base64.b64encode(text.encode()).decode()} | base64 -d > {name}; chown -R {owner} {where}; restorecon -R {where}")
device.shell("logcat -G 16M", may_fail=True)
def said(title):
    log = device.shell("logcat -d -v time", 60, may_fail=True)
    print(f"  {title}:", re.findall(r'Speaking fragment text="(.*?)", utteranceId', log))
    device.shell("logcat -c", may_fail=True)
def letters(steps):
    device.shell("logcat -c", may_fail=True)
    told = device.shell(f"am instrument --no-restart -w -e steps {steps} -e class com.ardia.android.film.ReadLetters {film.RUNNER}", 120)
    log = device.shell("logcat -d -s FilmAndroid:W", 60, may_fail=True)
    for line in re.findall(r"letter .*", log): print("   ", line)
    if "OK (1 test)" not in told: print("    INSTRUMENT", told.strip()[-300:])
for title in ("13688", "with the labels moved"):
    print("TALKBACK", title); reader(False)
    film.prepare_app(device, "after", builds[title], [])
    shots = film.OUT / ("search-tabs-" + re.sub(r"[^a-z0-9]+", "-", title))
    do(shots, ("open", "https://example.com"), ("wait", "6"), ("tap", "Tabs, "), ("wait", "2"), ("tap", "Search Tabs"), ("wait", "2"))
    device.shell("logcat -c", may_fail=True); reader(True); said("TalkBack on")
    device.shell("input text exit"); time.sleep(6); said("typed exit")
    letters("back,back,next"); said("back, back, next")
    device.shell("input text z"); time.sleep(5); said("typed z")
    print("  shown:", [(n.get("text"), n.get("content-desc")) for n in device.screen().iter("node") if "EditText" in n.get("class", "") or n.get("content-desc", "") == "Search Tabs"])
    do(shots, ("shot", "end"))
device.adb("emu", "kill", may_fail=True)
