#!/usr/bin/env python3
"""Check bundled Vintide string tables for key and format coverage."""

from collections import Counter
from pathlib import Path
import json
import re
import sys

ROOT = Path(__file__).parent / "Resources"
LOCALES = ("es", "fr", "it", "zh-Hans", "zh-Hant", "ja", "de", "pt-BR", "ko")
ENTRY = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";\s*$', re.M)
FORMAT = re.compile(r"%(?:[0-9]+\$)?(?:@|d|ld|lld|f|s)")
UI_CALL = re.compile(r'\b(?:localized|LocalizedStringKey|Text|TextField|Button|Label|Link|Toggle|Picker|DisclosureGroup|Menu|Section|alert|confirmationDialog|help|accessibilityLabel|navigationTitle|ProgressView)\s*\(\s*"((?:[^"\\]|\\.)*)"')


def read_table(locale):
    path = ROOT / f"{locale}.lproj" / "Localizable.strings"
    if not path.exists():
        return {}, Counter(), path
    values, duplicates = {}, Counter()
    for key, value in ENTRY.findall(path.read_text(encoding="utf-8")):
        key = json.loads('"' + key + '"')
        value = json.loads('"' + value + '"')
        if key in values:
            duplicates[key] += 1
        values[key] = value
    return values, duplicates, path


english, english_dupes, _ = read_table("en")
errors = sum(english_dupes.values())
print(f"English source keys: {len(english)} ({sum(english_dupes.values())} duplicate entries)")
for key, count in english_dupes.items():
    print(f"  English duplicate ({count} extra): {key!r}")

source_strings = set()
for source in Path(__file__).parent.glob("*.swift"):
    contents = source.read_text(encoding="utf-8")
    for raw in UI_CALL.findall(contents):
        raw = re.sub(r"\\\(.*?\)", "%@", raw)
        try:
            key = json.loads('"' + raw + '"')
            if key not in ("%@", "%@) FPS"):
                source_strings.add(key)
        except json.JSONDecodeError:
            continue
untranslated_source = sorted(source_strings - english.keys())
print(f"SwiftUI/localization literals: {len(source_strings)} ({len(untranslated_source)} missing from English)")
for key in untranslated_source:
    print(f"  source key missing from English: {key!r}")
    errors += 1
if len(sys.argv) > 1 and sys.argv[1] in ("--unique-missing", "--common-missing"):
    common_only = sys.argv[1] == "--common-missing"
    missing_by_locale = {}
    for locale in LOCALES:
        table, _, _ = read_table(locale)
        for key in english.keys() - table.keys():
            missing_by_locale.setdefault(key, []).append(locale)
    for key, locales_for_key in sorted(missing_by_locale.items()):
        if common_only and len(locales_for_key) < 8:
            continue
        print(f"{key!r} [{', '.join(locales_for_key)}]")
    sys.exit(0)

locales = [sys.argv[1]] if len(sys.argv) > 1 else LOCALES
for locale in locales:
    table, duplicates, path = read_table(locale)
    missing = sorted(english.keys() - table.keys())
    extra = sorted(table.keys() - english.keys())
    format_errors = [key for key in english.keys() & table.keys()
                     if Counter(FORMAT.findall(key)) != Counter(FORMAT.findall(table[key]))]
    errors += len(missing) + len(extra) + sum(duplicates.values())
    coverage = (len(english) - len(missing)) / max(1, len(english)) * 100
    print(f"{locale}: {len(english) - len(missing)}/{len(english)} keys ({coverage:.1f}%), "
          f"{len(missing)} missing, {len(extra)} extra, {sum(duplicates.values())} duplicates, "
          f"{len(format_errors)} format mismatches")
    for key in extra:
        print(f"  extra: {key!r} = {table[key]!r}")
    for key in missing:
        print(f"  missing: {key!r} = {english[key]!r}")
    if format_errors:
        for key in format_errors:
            print(f"  placeholder mismatch: {key!r} -> {table[key]!r}")
            errors += 1
    if not path.exists():
        print(f"  missing table: {path}")
        errors += 1
sys.exit(1 if errors else 0)
