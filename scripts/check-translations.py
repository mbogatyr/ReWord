#!/usr/bin/env python3
"""Checks the app and ReWordKit string catalogs for complete English translations.

For each catalog:
  - sourceLanguage must be "ru" (keys are the Russian texts);
  - every key has an `en` stringUnit with state "translated" and a non-empty value;
  - every key has an explicit `ru` stringUnit: xcstringstool does not compile implicit source-language
    values, and without a ru.lproj a Russian system would fall back to the English table;
  - the format specifiers (%@, %lld, %1$@, ...) of the `en` value (and of the `ru` value, if any)
    match the key's;
  - if a build exists (`xcodebuild ... -derivedDataPath build build`), every string the compiler
    extracted from code (.stringsdata) is present in the catalog. `xcodebuild` does not write
    extracted strings back into the catalog (only the Xcode IDE does), so run with `--sync` to add
    them, then translate.

Exits non-zero with a list of problems.

Usage: python3 scripts/check-translations.py [--sync] [--build-dir build] [--configuration Debug] [--require-build]
"""

import argparse
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (catalog path, stringsdata glob relative to the build dir)
CATALOGS = [
    ("ReWord/Localizable.xcstrings",
     "Build/Intermediates.noindex/ReWord.build/{config}/ReWord.build/Objects-normal/*/*.stringsdata"),
    ("Packages/ReWordKit/Sources/ReWordKit/Localizable.xcstrings",
     "Build/Intermediates.noindex/ReWordKit.build/{config}/ReWordKit-t.build/Objects-normal/*/*.stringsdata"),
]

SPEC = re.compile(r"%(?:(\d+)\$)?[-+ 0#']*(?:\d+|\*)?(?:\.(?:\d+|\*))?(hh|h|ll|l|q|z|t|j|L)?([@dDuUxXoOfFeEgGcCsSpaA%])")


def specifiers(text):
    """Format specifiers as (type, ...) ordered by argument position; `%%` is ignored."""
    found = []
    index = 0
    for m in SPEC.finditer(text):
        position, length, conversion = m.group(1), m.group(2) or "", m.group(3)
        if conversion == "%":
            continue
        index += 1
        found.append((int(position) if position else index, length + conversion))
    return [kind for _, kind in sorted(found)]


def stringsdata_files(build_dir, pattern, configuration):
    """Extraction results whose source file still exists (stale ones linger after a file is deleted)."""
    files = []
    for path in sorted(glob.glob(os.path.join(build_dir, pattern.replace("{config}", configuration)))):
        try:
            with open(path, encoding="utf-8") as f:
                source = json.load(f).get("source", "")
        except (OSError, ValueError):
            continue
        if source and os.path.exists(source):
            files.append(path)
    return files


def synced_catalog(catalog_path, data_files):
    """The catalog after merging the extracted strings, via Apple's xcstringstool; None if unavailable."""
    tmp = tempfile.mkdtemp()
    try:
        # The table name comes from the file name, so the copy must keep it.
        copy = os.path.join(tmp, os.path.basename(catalog_path))
        shutil.copyfile(catalog_path, copy)
        cmd = ["xcrun", "xcstringstool", "sync", copy, "--stringsdata", *data_files]
        result = subprocess.run(cmd, capture_output=True, text=True)
        if result.returncode != 0:
            print(f"  note: xcstringstool sync failed: {result.stderr.strip()}")
            return None
        with open(copy, encoding="utf-8") as f:
            return f.read()
    except FileNotFoundError:
        print("  note: xcrun not found, extraction check skipped")
        return None
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def check_catalog(rel_path, data_pattern, build_dir, sync, configuration, skipped):
    path = os.path.join(ROOT, rel_path)
    problems = []
    print(f"{rel_path}")
    with open(path, encoding="utf-8") as f:
        catalog = json.load(f)

    if catalog.get("sourceLanguage") != "ru":
        problems.append(f'sourceLanguage is {catalog.get("sourceLanguage")!r}, expected "ru"')

    strings = catalog.get("strings", {})
    data_files = stringsdata_files(build_dir, data_pattern, configuration) if build_dir else []
    if not data_files:
        print(f"  note: no {configuration} build found, extraction check skipped")
        skipped.append(rel_path)
    else:
        merged_text = synced_catalog(path, data_files)
        if merged_text is not None:
            merged = json.loads(merged_text)
            missing = sorted(set(merged.get("strings", {})) - set(strings))
            if missing and sync:
                for key in missing:  # explicit Russian value = the key itself
                    merged["strings"][key].setdefault("localizations", {})["ru"] = {
                        "stringUnit": {"state": "translated", "value": key}}
                with open(path, "w", encoding="utf-8") as f:
                    f.write(json.dumps(merged, ensure_ascii=False, indent=2, separators=(",", " : "),
                                       sort_keys=True) + "\n")
                print(f"  synced {len(missing)} extracted key(s) into the catalog")
                catalog, strings = merged, merged["strings"]
            else:
                problems += [f"{key!r}: used in code but missing from the catalog (run with --sync)"
                             for key in missing]
            stale = sorted(k for k, v in merged.get("strings", {}).items()
                           if v.get("extractionState") == "stale" and k in strings)
            for key in stale:
                print(f"  warning: {key!r} is not used in code (stale)")

    for key in sorted(strings):
        entry = strings[key]
        if entry.get("shouldTranslate") is False:
            continue
        if key == "":
            problems.append("'': empty key (a view with an empty title literal)")
            continue
        locs = entry.get("localizations", {})
        ru = locs.get("ru", {}).get("stringUnit")
        if ru is None or ru.get("state") != "translated" or not ru.get("value", "").strip():
            problems.append(f"{key!r}: no translated Russian stringUnit (ru.lproj would miss it)")
        unit = locs.get("en", {}).get("stringUnit")
        if unit is None:
            problems.append(f"{key!r}: no English translation")
            continue
        if unit.get("state") != "translated":
            problems.append(f"{key!r}: English state is {unit.get('state')!r}, expected 'translated'")
        value = unit.get("value", "")
        if not value.strip():
            problems.append(f"{key!r}: empty English value")
            continue
        expected = specifiers(key)
        for lang in ("en", "ru"):
            lang_unit = locs.get(lang, {}).get("stringUnit")
            if lang_unit is None:
                continue
            got = specifiers(lang_unit.get("value", ""))
            if got != expected:
                problems.append(f"{key!r}: {lang} placeholders {got} do not match the key's {expected}")

    print(f"  {len(strings)} key(s), {len(problems)} problem(s)")
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--sync", action="store_true",
                        help="add strings extracted at build time to the catalogs before checking")
    parser.add_argument("--build-dir", default=os.path.join(ROOT, "build"),
                        help="xcodebuild -derivedDataPath (default: build)")
    parser.add_argument("--configuration", default="Debug",
                        help="build configuration whose extraction results are used (default: Debug)")
    parser.add_argument("--require-build", action="store_true",
                        help="fail instead of skipping the extraction check when there is no build")
    args = parser.parse_args()

    build_dir = args.build_dir if os.path.isdir(args.build_dir) else None
    all_problems = []
    skipped = []
    for rel_path, pattern in CATALOGS:
        all_problems += [f"{rel_path}: {p}" for p in
                         check_catalog(rel_path, pattern, build_dir, args.sync, args.configuration, skipped)]
    if skipped and args.require_build:
        all_problems += [f"{p}: no {args.configuration} build to check extraction against (--require-build)"
                         for p in skipped]

    if all_problems:
        print(f"\nFAIL: {len(all_problems)} problem(s):")
        for p in all_problems:
            print(f"  - {p}")
        return 1
    suffix = " (extraction check skipped — build first)" if skipped else ""
    print(f"\nOK{suffix}: every key has an English translation")
    return 0


if __name__ == "__main__":
    sys.exit(main())
