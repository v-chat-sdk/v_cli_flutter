#!/usr/bin/env python3
"""Run VF's pinned package checks without writing into the source checkout."""

import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path


ROOT = Path(__file__).resolve().parent.parent
CARRIER = "vf_devtools"
EXPECTED_PACKAGES = 17
BUILDER = Path("tool/vf_devtools_app")
WORKSPACE_TEST = Path("tool/workspace_check_test.dart")
LOCKFILES = (Path("pubspec.lock"), BUILDER / "pubspec.lock")
INPUT_FILES = (
    Path("analysis_options.yaml"),
    Path("pubspec.yaml"),
    Path("community/vf_http/pubspec.yaml"),
    Path("tool/workspace_check.dart"),
    WORKSPACE_TEST,
    *LOCKFILES,
)
GENERATED = {".dart_tool", ".DS_Store", ".flutter-plugins-dependencies", "build", "coverage"}


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def write_json(path, data):
    path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def input_manifest(root):
    paths = set(INPUT_FILES)
    paths.update(path.relative_to(root) for path in (root / "examples").glob("*/pubspec.yaml"))
    for folder in (root / "packages", root / BUILDER):
        for directory, dirs, files in os.walk(folder):
            dirs[:] = [name for name in dirs if not name.startswith(".") and name not in GENERATED]
            for name in files:
                path = Path(directory, name)
                # Source, fixtures and bundled assets only. Never stage local config or keys.
                if not name.startswith(".") and name not in GENERATED and path.suffix in {
                    ".dart", ".html", ".json", ".lock", ".md", ".ttf", ".txt", ".yaml",
                }:
                    if path.is_symlink():
                        raise ValueError(f"Unexpected symlink in baseline inputs: {path}")
                    paths.add(path.relative_to(root))
    return {str(path): sha256(root / path) for path in sorted(paths)}


def test_counts(path):
    counts = dict.fromkeys(("passed", "failed", "skipped"), 0)
    success = None
    complete = False
    if path.is_file():
        with path.open(encoding="utf-8") as stream:
            for line in stream:
                try:
                    event = json.loads(line)
                except json.JSONDecodeError:
                    break
                if event["type"] == "done":
                    success = event["success"]
                    complete = success is not None
                if event["type"] == "testDone" and not event["hidden"]:
                    outcome = "skipped" if event["skipped"] else (
                        "passed" if event["result"] == "success" else "failed"
                    )
                    counts[outcome] += 1
    return {**counts, "complete": complete, "success": success}


def report_check_failure(label, check, out):
    status = check["status"]
    if status not in {"FAIL", "BLOCKED"}:
        return
    detail = check.get("reason") or check.get("log")
    print(f"{label}: {status}" + (f" ({detail})" if detail else ""), file=sys.stderr)
    events = check.get("events")
    if events:
        names = {}
        shown = 0
        with (out / events).open(encoding="utf-8") as stream:
            for line in stream:
                try:
                    event = json.loads(line)
                except json.JSONDecodeError:
                    break
                if event["type"] == "testStart":
                    test = event["test"]
                    names[test["id"]] = test["name"]
                elif event["type"] == "error":
                    name = names.get(event.get("testID"), "Test load")
                    print(f"  {name}", file=sys.stderr)
                    for detail_line in event.get("error", "").splitlines()[:4]:
                        print(f"    {detail_line[:300]}", file=sys.stderr)
                    shown += 1
                    if shown == 3:
                        break
    elif check.get("log"):
        lines = (out / check["log"]).read_text(encoding="utf-8", errors="replace").splitlines()
        for line in lines[-12:]:
            print(f"  {line[:300]}", file=sys.stderr)


def line_coverage(path, package):
    files = set()
    hit = total = 0
    in_library = False
    if path.is_file():
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.startswith("SF:"):
                source = (package / line[3:]).resolve()
                in_library = source.is_relative_to(package / "lib")
                if in_library:
                    files.add(source)
            if line.startswith("DA:") and in_library:
                total += 1
                hit += int(line.split(",")[1]) > 0
    return {
        "status": "PASS" if total else "BLOCKED",
        "files": len(files),
        "lines_hit": hit,
        "lines_found": total,
        "percent": round(100 * hit / total, 2) if total else None,
    }


def command(label, argv, cwd, out, env):
    print(label, flush=True)
    log = out / f"{label}.log"
    start = time.monotonic()
    with log.open("wb") as stream:
        try:
            exit_code = subprocess.run(
                argv, cwd=cwd, env=env, stdout=stream, stderr=subprocess.STDOUT, check=False,
            ).returncode
        except OSError as error:
            stream.write(f"{error}\n".encode())
            exit_code = None
    status = "BLOCKED" if exit_code is None else "PASS" if exit_code == 0 else "FAIL"
    return {
        "argv": [str(arg) for arg in argv], "cwd": str(cwd), "log": log.name,
        "exit_code": exit_code, "seconds": round(time.monotonic() - start, 2), "status": status,
    }


def run_baseline(out, sdk, selected):
    start = time.monotonic()
    stage = out / "workspace"
    temp = out / "tmp"
    temp.mkdir()
    env = {
        "HOME": str(Path.home()),
        "PATH": f"{sdk / 'bin'}:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        "TMPDIR": str(temp),
        "XDG_CONFIG_HOME": str(out / "config"),
        "XDG_STATE_HOME": str(out / "state"),
        "XDG_CACHE_HOME": str(out / "cache"),
        "CI": "true",
        "FLUTTER_STORAGE_BASE_URL": "http://127.0.0.1:1",
        "PUB_CACHE": os.environ.get("PUB_CACHE", str(Path.home() / ".pub-cache")),
    }
    manifest = input_manifest(ROOT)
    manifest_path = out / "source-manifest.json"
    write_json(manifest_path, manifest)
    for relative in manifest:
        target = stage / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / relative, target)
    if input_manifest(stage) != manifest:
        raise ValueError("Staged sources differ from the source manifest")

    cache = sdk / "bin/cache"
    dart_vm = cache / "dart-sdk/bin/dart"
    flutter_snapshot = cache / "flutter_tools.snapshot"
    dart = [dart_vm, "--suppress-analytics"]
    flutter = [
        dart_vm, f"--packages={sdk / 'packages/flutter_tools/.dart_tool/package_config.json'}",
        flutter_snapshot, "--no-version-check", "--suppress-analytics",
    ]
    flutter_env = {**env, "FLUTTER_ROOT": str(sdk)}

    def run(label, argv, cwd=stage):
        return command(label, argv, cwd, out, flutter_env if argv[:len(flutter)] == flutter else env)

    results = {
        "schema_version": 1,
        "host": platform.platform(),
        "requested_suites": sorted(selected) if selected else "all",
        "source": {
            "path": str(ROOT), "manifest": manifest_path.name, "file_count": len(manifest),
            "manifest_sha256": sha256(manifest_path), "harness_sha256": sha256(Path(__file__)),
            "lockfile_sha256": {str(lock): manifest[str(lock)] for lock in LOCKFILES},
        },
        "sdk": {"root": str(sdk)},
        "commands": {},
        "suites": {},
    }
    commands = results["commands"]
    suites = results["suites"]
    packages = sorted(path.parent for path in stage.glob("packages/*/pubspec.yaml"))
    if len(packages) != EXPECTED_PACKAGES or stage / "packages" / CARRIER not in packages:
        raise ValueError(f"Expected {EXPECTED_PACKAGES} package suites, including the DevTools carrier")

    def run_tests(name, argv, cwd, flutter_package):
        events = out / f"{name}.test.jsonl"
        lcov = out / f"{name}.lcov.info"
        options = ["--reporter=expanded", f"--file-reporter=json:{events}"]
        if name == "vf_cli":
            # The CLI suites spawn real Dart and Flutter processes with their own deadlines.
            options.append("--concurrency=1")
        if flutter_package:
            options.append("--coverage")
        options += [f"--coverage-path={lcov}", f"--coverage-package=^{name}$"]
        result = run(f"{name}.test", [*argv, *options], cwd)
        result["counts"] = test_counts(events)
        result["events"] = events.name if events.is_file() else None
        counts = result["counts"]
        if result["status"] == "PASS" and (counts["success"] is not True or not counts["passed"]):
            result["status"] = "FAIL"
        result["coverage"] = {
            **line_coverage(lcov, cwd), "lcov": lcov.name if lcov.is_file() else None,
        }
        return result

    try:
        version = json.loads((cache / "flutter.version.json").read_text(encoding="utf-8"))
        commands["dart_version"] = run("dart.version", [*dart, "--version"])
        dart_version = (out / "dart.version.log").read_text(encoding="utf-8").strip()
        results["sdk"].update({
            "flutter_version_manifest": version, "dart_version": dart_version,
            "dart_binary_sha256": sha256(dart_vm), "flutter_snapshot_sha256": sha256(flutter_snapshot),
        })
        if (version["frameworkVersion"], version["dartSdkVersion"]) != ("3.50.0", "3.14.0") or not (
            dart_version.startswith("Dart SDK version: 3.14.0 ")
            and (cache / "engine.stamp").read_text().strip() == version["engineRevision"]
        ):
            raise ValueError("Expected pinned Flutter 3.50.0 and Dart 3.14.0 with a matching engine cache")

        commands["workspace_pub"] = run("workspace.pub", [*flutter, "pub", "get", "--offline", "--enforce-lockfile"])
        commands["builder_pub"] = run(
            "builder.pub", [*flutter, "pub", "get", "--offline", "--enforce-lockfile"], stage / BUILDER,
        )
        if not selected or "workspace_guard" in selected:
            if commands["workspace_pub"]["status"] == "PASS":
                commands["workspace_guard"] = run(
                    "workspace.guard", [*dart, "run", "--offline", "tool/workspace_check.dart", "--json"],
                )
                regression = commands["workspace_guard_tests"] = run(
                    "workspace.guard_tests", [*dart, "run", "--offline", str(WORKSPACE_TEST)],
                )
                lines = (out / regression["log"]).read_text(encoding="utf-8").splitlines()
                passed = sum(line.startswith("PASS: ") for line in lines)
                failed = sum(line.startswith("FAIL: ") for line in lines)
                if regression["status"] == "PASS" and f"All {passed} workspace_check tests passed." not in lines:
                    regression["status"] = "FAIL"
                regression["counts"] = {"passed": passed, "failed": failed, "skipped": 0}
            else:
                commands["workspace_guard"] = {"status": "BLOCKED", "reason": "Workspace Pub resolution failed"}

        for package in [path for path in [*packages, stage / BUILDER] if not selected or path.name in selected]:
            name = package.name
            builder = package == stage / BUILDER
            smoke = name == CARRIER
            flutter_package = bool(re.search(r"(?m)^  flutter_test:\s*$", (package / "pubspec.yaml").read_text()))
            runner = "smoke" if smoke else "flutter" if flutter_package else "dart"
            suite = suites[name] = {"runner": runner, "group": "builder" if builder else "package"}
            suite["format"] = run(f"{name}.format", [*dart, "format", "--output=none", "--set-exit-if-changed", "."], package)
            if commands["builder_pub" if builder else "workspace_pub"]["status"] != "PASS":
                suite["analyze"] = suite["test"] = {"status": "BLOCKED", "reason": "Offline locked Pub resolution failed"}
                continue
            analyze = [*flutter, "analyze", "--no-pub"] if flutter_package else [*dart, "analyze"]
            analyze += ["--fatal-infos", "--fatal-warnings"]
            suite["analyze"] = run(f"{name}.analyze", analyze, package)
            if smoke:
                result = run(f"{name}.test", [*dart, "run", "--offline", "test/config_smoke_test.dart"], package)
                result["counts"] = {
                    "passed": int(result["status"] == "PASS"), "failed": int(result["status"] == "FAIL"), "skipped": 0,
                }
                result["coverage"] = {"status": "UNSUPPORTED", "reason": "Standalone smoke script, no test-runner coverage"}
                suite["test"] = result
            else:
                test = [*flutter, "test", "--no-pub"] if flutter_package else [*dart, "run", "--offline", "test:test"]
                suite["test"] = run_tests(name, test, package, flutter_package)
    except (OSError, ValueError, KeyError) as error:
        results["blocked_reason"] = str(error)

    results["source"]["unchanged"] = input_manifest(ROOT) == manifest
    results["source"]["staged_inputs_unchanged"] = input_manifest(stage) == manifest
    statuses = [entry["status"] for entry in commands.values()]
    for suite in suites.values():
        statuses.extend(suite[key]["status"] for key in ("format", "analyze", "test") if key in suite)
        coverage = suite.get("test", {}).get("coverage")
        if coverage and coverage["status"] != "UNSUPPORTED":
            statuses.append(coverage["status"])
    expected_count = len(selected - {"workspace_guard"}) if selected else EXPECTED_PACKAGES + 1
    if "blocked_reason" in results or len(suites) != expected_count:
        statuses.append("BLOCKED")
    if not results["source"]["unchanged"] or not results["source"]["staged_inputs_unchanged"]:
        statuses.append("FAIL")
    results["status"] = "FAIL" if "FAIL" in statuses else "BLOCKED" if "BLOCKED" in statuses else "PASS"
    results["seconds"] = round(time.monotonic() - start, 2)
    write_json(out / "results.json", results)
    if "blocked_reason" in results:
        print(results["blocked_reason"], file=sys.stderr, flush=True)
    if results["status"] != "PASS":
        for name, check in commands.items():
            report_check_failure(name, check, out)
        for name, suite in suites.items():
            for kind in ("format", "analyze", "test"):
                if kind in suite:
                    report_check_failure(f"{name}.{kind}", suite[kind], out)
            coverage = suite.get("test", {}).get("coverage")
            if coverage:
                report_check_failure(f"{name}.coverage", coverage, out)
        for name in ("unchanged", "staged_inputs_unchanged"):
            if not results["source"][name]:
                print(f"source.{name}: FAIL", file=sys.stderr)
    print(f"{results['status']}: {out / 'results.json'}", flush=True)
    return 0 if results["status"] == "PASS" else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True, help="New directory outside the checkout")
    parser.add_argument(
        "--sdk", type=Path,
        default=Path(os.environ.get("FLUTTER_ROOT", str(Path.home() / "flutter"))),
        help="Pinned Flutter SDK root",
    )
    suite_names = sorted(path.parent.name for path in ROOT.glob("packages/*/pubspec.yaml"))
    parser.add_argument(
        "--only", metavar="SUITE", nargs="+", choices=[*suite_names, BUILDER.name, "workspace_guard"],
        help="Run selected suites or workspace_guard for a focused replay",
    )
    args = parser.parse_args()
    out = args.out.expanduser().resolve()
    if out.is_relative_to(ROOT) or out.exists() or args.out.is_symlink():
        parser.error("--out must name a new directory outside the checkout")
    out.mkdir(mode=0o700, parents=False)
    return run_baseline(out, args.sdk.expanduser().resolve(), set(args.only or ()))


if __name__ == "__main__":
    raise SystemExit(main())
