"""Opt-in iPhone UI checks. Use only a new simulator and a disposable Xcode project."""

from contextlib import contextmanager
from datetime import datetime, timedelta
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
import uuid
import wave
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
APP = "local.dayecho.verification"
TESTS = "DayEchoUI"


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def sim(*args, timeout=90):
    return subprocess.check_output(["xcrun", "simctl", *args], timeout=timeout, text=True).strip()


@contextmanager
def temporary_phone():
    # Borrow a supported model/runtime combination, never a device or its contents.
    existing = json.loads(sim("list", "devices", "available", "--json"))["devices"]
    candidates = []
    for runtime, devices in existing.items():
        match = re.search(r"\.iOS-(\d+(?:-\d+)*)$", runtime)
        if not match:
            continue
        version = tuple(map(int, match[1].split("-")))
        for device in devices:
            model = device.get("deviceTypeIdentifier", "")
            if version >= (26,) and ".iPhone-" in model:
                candidates.append((version, runtime, model))
    require(candidates, "Create an iOS 26 or newer iPhone simulator in Xcode first.")
    _, runtime, model = max(candidates)
    name = "DayEcho-Check-" + uuid.uuid4().hex[:12]
    device = str(uuid.UUID(sim("create", name, model, runtime))).upper()
    require(not any(d["udid"].upper() == device for devices in existing.values() for d in devices),
            "Expected a newly created simulator.")
    try:
        sim("bootstatus", device, "-b", timeout=240)
        yield device
    finally:
        # Only delete the device this invocation created, even if tests fail.
        current = json.loads(sim("list", "devices", "--json"))["devices"].get(runtime, [])
        require(any(d["udid"].upper() == device and d["name"] == name for d in current),
                "The temporary simulator changed. Skipping cleanup.")
        subprocess.run(["xcrun", "simctl", "shutdown", device], capture_output=True, timeout=60)
        sim("delete", device)
        print("Removed temporary simulator.", flush=True)


def project(folder):
    """Replace the Watch target in the scratch project with an iOS-only XCTest bundle."""
    for part in ("Shared", "Phone", "Vendor"):
        shutil.copytree(ROOT / part, folder / part, ignore=shutil.ignore_patterns(".*"))
    (folder / "Config").mkdir()
    for name in ("Phone-Info.plist", "DayEcho.xcconfig"):
        shutil.copyfile(ROOT / "Config" / name, folder / "Config" / name)
    (folder / "UITests").mkdir()
    shutil.copyfile(Path(__file__).with_name("JournalFlow.swift"), folder / "UITests/JournalFlow.swift")

    def ref(n):
        return "DA%022d" % n

    def item(n):
        return objects[ref(n)]

    original = ROOT / "DayEcho.xcodeproj"
    scratch = folder / original.name
    scheme = Path("xcshareddata/xcschemes/DayEcho.xcscheme")
    (scratch / scheme.parent).mkdir(parents=True)
    data = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-",
                                               original / "project.pbxproj"]))
    objects = data["objects"]
    require(item(41)["name"] == "DayEcho" and item(42)["name"] == "DayEchoWatch",
            "Update the UI fixture for the new Xcode project.")
    for n in (1, 3, 25):
        del objects[ref(n)]
    item(12)["children"].remove(ref(25))
    item(41)["buildPhases"].remove(ref(3))
    item(41)["dependencies"] = []
    item(42).update(name=TESTS, productName=TESTS, productType="com.apple.product-type.bundle.ui-testing",
                    dependencies=[ref(4)], fileSystemSynchronizedGroups=[ref(32)])
    item(2).update(remoteGlobalIDString=ref(41), remoteInfo="DayEcho")
    item(4)["target"] = ref(41)
    item(10)["attributes"]["TargetAttributes"][ref(42)]["TestTargetID"] = ref(41)
    item(22).update(explicitFileType="wrapper.cfbundle", path=TESTS + ".xctest")
    item(32)["path"] = "UITests"
    for n in (62, 63):
        item(n)["buildSettings"].update(SUPPORTED_PLATFORMS="iphonesimulator")
    for n in (64, 65):
        item(n)["buildSettings"] = dict(
            SDKROOT="iphoneos", SUPPORTED_PLATFORMS="iphonesimulator", TARGETED_DEVICE_FAMILY="1",
            IPHONEOS_DEPLOYMENT_TARGET="26.0", TEST_TARGET_NAME="DayEcho", SKIP_INSTALL="YES",
            PRODUCT_BUNDLE_IDENTIFIER="$(DAYECHO_ID).flow", ASSETCATALOG_COMPILER_APPICON_NAME="",
            LD_RUNPATH_SEARCH_PATHS="$(inherited) @loader_path/Frameworks")
    (scratch / "project.pbxproj").write_bytes(plistlib.dumps(data, sort_keys=False))
    tree = ET.parse(original / scheme)
    entry = ET.SubElement(tree.find("./BuildAction/BuildActionEntries"), "BuildActionEntry",
                         buildForTesting="YES", buildForRunning="NO", buildForProfiling="NO",
                         buildForArchiving="NO", buildForAnalyzing="NO")
    test = ET.SubElement(tree.find("./TestAction/Testables"), "TestableReference",
                         skipped="NO", parallelizable="NO")
    for node in (entry, test):
        ET.SubElement(node, "BuildableReference", BuildableIdentifier="primary", BlueprintIdentifier=ref(42),
                      BuildableName=TESTS + ".xctest", BlueprintName=TESTS,
                      ReferencedContainer="container:DayEcho.xcodeproj")
    tree.write(scratch / scheme, encoding="UTF-8", xml_declaration=True)
    return scratch


def journal(device):
    home = Path(sim("get_app_container", device, APP, "data")).resolve()
    require(device in home.parts and "CoreSimulator" in home.parts, "Unexpected simulator container.")
    return home / "Library/Application Support/DayEcho"


def check(folder, fixture, device):
    # Only replace the device adapter in the scratch copy. Exercise the actual selection,
    # prompt builder and preview sheet even on simulators without Apple Intelligence.
    adapter = folder / "Phone/OnDeviceSummary.swift"
    require(adapter.resolve().is_relative_to(folder.resolve()) and
            not adapter.samefile(ROOT / "Phone/OnDeviceSummary.swift"), "Refusing to edit the app source.")
    adapter.write_text("""import Foundation
#if !DEBUG || !targetEnvironment(simulator)
#error("The preview fixture can run only on a debug simulator.")
#endif
enum OnDeviceSummary {
    static func generate(_ input: DigestRequest,
                         progress: @MainActor @Sendable (Int, Int) -> Void) async throws -> String {
        try await LocalSummary.generate(input, progress: progress) { prompt in
            guard input.clips.count == 1, prompt.contains("Lunar observation 5713"),
                  !prompt.contains("Solar eclipse 4712") else { throw Notice("Unexpected selection") }
            return "本机预览测试通过"
        }
    }
}
""", encoding="utf-8")
    options = ["xcodebuild", "-quiet", "-jobs", "2", "-project", fixture, "-scheme", "DayEcho",
               "-configuration", "Debug", "-destination", "platform=iOS Simulator,id=" + device,
               "-derivedDataPath", folder / "Build", "-collect-test-diagnostics", "never",
               "-parallel-testing-enabled", "NO", "-maximum-concurrent-test-simulator-destinations", "1",
               "DAYECHO_ID=" + APP]

    def run(name):
        bundle = folder / (name + ".xcresult")
        run_test = subprocess.run(options + ["test-without-building", "-resultBundlePath", bundle,
                                             "-only-testing:" + TESTS + "/JournalFlow/" + name],
                                  cwd=folder, timeout=240)
        if run_test.returncode and bundle.is_dir():
            summary = json.loads(subprocess.check_output(
                ["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle], timeout=30))
            failures = [item.get("failureText") for item in summary.get("testFailures", [])]
            if failures:
                raise RuntimeError(f"{name} failed: {failures[0]}")
        run_test.check_returncode()
        # An empty test selection may exit successfully. Verify the individual XCTest result.
        nodes = json.loads(subprocess.check_output(
            ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", bundle],
            timeout=30))["testNodes"]
        cases = []
        while nodes:
            node = nodes.pop()
            if node.get("nodeType") == "Test Case":
                cases.append((node["name"], node["result"]))
            nodes.extend(node.get("children", []))
        require(cases == [(name + "()", "Passed")], "Expected a passing test named " + name)

    subprocess.run(options + ["build-for-testing"], cwd=folder, check=True, timeout=600)
    run("testPrivateDraft")
    root = journal(device)
    record = json.loads((root / "timeline.json").read_bytes())
    require(len(record["clips"]) == 1 and not record["entries"] and not record.get("queuedSummaries"),
            "Expected one local note and no journal or queued summary.")
    row = record["clips"][0]
    require(row["excludedFromSummary"] is True and row["text"] == "Solar eclipse 4712"
            and not (root / "note-draft.json").exists(), "Draft content or sharing choice changed.")
    print("PASS setup, relaunch, private draft and local save", flush=True)

    # Yesterday's note points to tomorrow, even with no journal or clips today.
    noon = datetime.now().replace(hour=12, minute=0, second=0, microsecond=0)
    yesterday = noon - timedelta(days=1)
    tomorrow = noon + timedelta(days=1)
    quote = "后天下午三点在图书馆讨论项目"
    note = dict(row, id=str(uuid.uuid4()).upper(), start=yesterday.timestamp() - 978307200,
                text=f"小组说，{quote}。记得带草图。", excludedFromSummary=False)
    plan = dict(title="项目讨论", start=f"{tomorrow:%Y-%m-%d} 15:00", minutes=30,
                evidence=dict(sourceID=note["id"], quote=quote))
    digest = dict(journal="小组约好了讨论时间。", notes=[], tasks=[], plan=[plan])
    entry = dict(digest=digest, ids=[note["id"]], generated=note["start"], completed=[], scheduled=[])
    agenda = json.dumps(dict(record, clips=[note], entries={f"{yesterday:%Y-%m-%d}": entry})).encode()
    (root / "timeline.json").write_bytes(agenda)
    run("testUpcomingAgendaSource")
    root = journal(device)
    require((root / "timeline.json").read_bytes() == agenda, "Reviewing the plan changed the archive.")
    print("PASS upcoming plan, original quote and unchanged archive", flush=True)

    # Populate two long days in the temporary app. Both dates use the original note's local-only flag.
    notes = [dict(row, id=str(uuid.uuid4()).upper(), start=row["start"] - offset,
                  text=f"Observation {i + 1} · Sun and Moon")
             for offset in (0, 2 * 86400) for i in range(24)]
    (root / "timeline.json").write_bytes(json.dumps(dict(record, clips=notes)).encode())
    run("testDayChangeAndLargeText")
    root = journal(device)
    saved = json.loads((root / "timeline.json").read_bytes())
    require(len(saved["clips"]) == len(notes) and all(c["excludedFromSummary"] for c in saved["clips"]),
            "Browsing changed the selected text.")
    print("PASS new day starts at the top and large text can open the selection", flush=True)

    # Same question in two lessons and a private draft. Only the current recording has cues.
    intro = "上节课复习了组合数学。"
    current = dict(row, id=str(uuid.uuid4()).upper(), start=noon.timestamp() - 978307200,
                   origin="Apple Watch", hasAudio=True, duration=90, resumeSeconds=64,
                   text=intro + "离散数学作业改到本周五晚八点前交，记得附上证明过程。", excludedFromSummary=False,
                   cues=[dict(milliseconds=0, utf8Offset=0), dict(milliseconds=31000, utf8Offset=len(intro.encode()))])
    earlier = dict(row, id=str(uuid.uuid4()).upper(), start=(noon - timedelta(days=14)).timestamp() - 978307200,
                   text="离散数学作业原定周四晚上提交。", excludedFromSummary=False)
    hidden = dict(row, text="私人草稿，离散数学作业明天提交。", excludedFromSummary=True)
    with wave.open(str(folder / "recall.wav"), "wb") as out:
        out.setparams((1, 2, 16000, 0, "NONE", ""))
        out.writeframes(bytes(32000 * 90))
    subprocess.run(["/usr/bin/afconvert", "-f", "m4af", "-d", "aac", "-b", "32000",
                    folder / "recall.wav", root / (current["id"] + ".m4a")], check=True)
    originals = json.dumps(dict(record, clips=[earlier, current, hidden])).encode()
    (root / "timeline.json").write_bytes(originals)
    run("testRecallSources")
    root = journal(device)
    require((root / "timeline.json").read_bytes() == originals, "Local recall changed selection or resume state.")
    print("PASS local recall, date scope, exclusion and verified passage position", flush=True)

    # A second lesson on the same day and a linked, excluded part must not answer for this lesson.
    private = dict(current, id=str(uuid.uuid4()).upper(), start=current["start"] + 90,
                   previousClipID=current["id"], excludedFromSummary=True, text=hidden["text"])
    for key in ("cues", "resumeSeconds"):
        private.pop(key)
    shutil.copyfile(root / (current["id"] + ".m4a"), root / (private["id"] + ".m4a"))
    other = dict(earlier, start=current["start"] + 7200)
    (root / "timeline.json").write_bytes(json.dumps(dict(record, clips=[current, private, other])).encode())
    run("testAskThisRecording")
    root = journal(device)
    saved = json.loads((root / "timeline.json").read_bytes())
    position = saved["clips"][0].get("resumeSeconds")
    require(position is not None and 41 <= position < 64 and
            saved["clips"] == [dict(current, resumeSeconds=position), private, other],
            "Nested playback restored an old position or changed an unrelated recording.")
    print("PASS recording-only question, exclusion and latest playback position", flush=True)

    selected = dict(row, id=str(uuid.uuid4()).upper(), text="Lunar observation 5713", excludedFromSummary=False)
    original = json.dumps(dict(record, clips=[row, selected])).encode()
    (root / "timeline.json").write_bytes(original)
    run("testLocalPreview")
    root = journal(device)
    require((root / "timeline.json").read_bytes() == original, "Preview changed the archive.")
    print("PASS local preview, excluded text, source review and unchanged journal", flush=True)

    search = {"clips": [], "entries": {}, "deleted": []}
    for month in (2, 12):
        # The new simulator shares the host time zone. Use local noon in Apple reference time.
        when = datetime(2026, month, 26, 12).timestamp() - 978307200
        day = f"2026-{month:02d}-26"
        ident = str(uuid.uuid4()).upper()
        search["clips"].append(dict(id=ident, start=when, duration=0, origin="手记", hasAudio=False, text="天文课"))
        task = dict(title="复习", sourceIDs=[ident])
        digest = dict(journal="天文课", notes=[], tasks=[task], plan=[])
        search["entries"][day] = dict(digest=digest, ids=[ident], generated=when, completed=[], scheduled=[])
    payload = json.dumps(search).encode()
    (root / "timeline.json").write_bytes(payload)
    run("testChineseDateSearch")
    root = journal(device)
    require((root / "timeline.json").read_bytes() == payload, "Search changed the archive.")
    print("PASS February and December search in records, journals and tasks", flush=True)

    # Two matches, one excluded. Keep the selected non-match in the daily journal.
    hidden = dict(row, text="Lunar private 4712")
    outside = dict(selected, id=str(uuid.uuid4()).upper(), text="Another subject")
    projected = json.dumps(dict(record, clips=[hidden, selected, outside])).encode()
    (root / "timeline.json").write_bytes(projected)
    run("testFilteredPreview")
    root = journal(device)
    require((root / "timeline.json").read_bytes() == projected, "Filtered preview changed the selection.")
    print("PASS filtered preview keeps the full daily selection and respects exclusions", flush=True)

    # A contradictory index must never allow startup cleanup to remove the original.
    ident = str(uuid.UUID(row["id"])).upper()
    row.update(hasAudio=True, duration=1, origin="Apple Watch")
    record["deleted"] = [ident]
    damaged = json.dumps(record).encode()
    (root / "timeline.json").write_bytes(damaged)
    filename = ident + ".m4a"
    marker = b"synthetic marker for deletion test"
    (root / filename).write_bytes(marker)
    run("testConflictingIndex")
    root = journal(device)
    require((root / "timeline.json").read_bytes() == damaged and (root / filename).read_bytes() == marker,
            "Recovery changed a file.")
    print("PASS index conflict, protected file and safe retry", flush=True)


if __name__ == "__main__":
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="DayEcho-UI-") as temp:
        folder = Path(temp)
        fixture = project(folder)
        with temporary_phone() as phone:
            check(folder, fixture, phone)
