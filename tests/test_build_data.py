"""Contract and failure-mode tests for the public Forever feed importer."""

import copy
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import subprocess
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import build_data as builder


def records():
    result = []
    for n in range(3):
        reporter = "pub-" + str(n) * 32
        result.extend([
            {"kind": "vendor", "installId": reporter, "capturedAt": "2026-11-05T01:00:00Z",
             "vendorNpcId": 100001, "items": [{"itemId": 100002, "priceCopper": 100}]},
            {"kind": "npc_sighting", "installId": reporter, "capturedAt": "2026-11-05T01:00:00Z",
             "npcId": 100001, "name": "Test Vendor", "mapId": 1429, "x": 41.1, "y": 65.1,
             "positionKind": "interaction"},
        ])
    return result


def page(rows=None):
    rows = records() if rows is None else rows
    return {"ok": True, "uploads": 3, "records": rows, "dataAsOf": "2026-11-05T03:10:11.401Z",
            "offset": 0, "limit": 500, "total": len(rows), "next": None,
            "attribution": {"licence": "CC BY-SA 4.0", "credit": builder.CREDIT}}


def snapshot(rows=None):
    return {"schema": 1, "source": builder.SOURCE,
            "pages": [{"url": builder.SOURCE, "response": page(rows)}]}


def empty_contributions(directory):
    root = Path(directory) / "contributions"
    root.mkdir()
    (root / "index.json").write_text(json.dumps({"schema": 1, "asOf": None, "files": []}), encoding="utf-8")
    return root


def changed_refresh(directory):
    source = Path(directory) / "source.json"
    output = Path(directory) / "addon" / "Data.lua"
    output.parent.mkdir()
    saved = snapshot()
    canonical = builder.encode(saved)
    source.write_bytes(canonical.replace(b"\n", b"\r\n"))
    output.write_bytes(builder.render(builder.compile_snapshot(saved), hashlib.sha256(canonical).hexdigest()).encode("utf-8"))
    argv = ["build_data", "--snapshot", str(source), "--output", str(output),
            "--contributions", str(empty_contributions(directory))]
    captured_at = datetime.now(timezone.utc).isoformat()
    changed = snapshot(records())
    response = changed["pages"][0]["response"]
    response["dataAsOf"] = captured_at
    for row in response["records"]:
        row["capturedAt"] = captured_at
        if row["kind"] == "vendor":
            row["items"][0]["itemId"] = 100003
    return source, output, argv, changed


class BuildDataTests(unittest.TestCase):
    def test_independent_confirmation_and_price_ambiguity(self):
        data = builder.compile_snapshot(snapshot())
        self.assertEqual(len(data["items"]), 1)
        self.assertEqual(data["vendors"][100001]["faction"], "?")
        offer = data["items"][100002]["offers"][100001]
        self.assertEqual(offer["observedCopper"], 100)
        self.assertEqual(offer["priceContext"], "unknown")
        self.assertNotIn("p", data["items"][100002])
        self.assertNotIn("unitPrice", offer)

    def test_repeats_do_not_confirm(self):
        rows = records()[:2] * 10
        self.assertFalse(builder.compile_snapshot(snapshot(rows))["items"])

    def test_missing_pseudonyms_beta_and_other_clients(self):
        for field, value in [("installId", ""), ("capturedAt", "2026-10-20T01:00:00Z"),
                             ("build", "1.15.9.70003"), ("channel", "beta")]:
            rows = records()
            for record in rows:
                record[field] = value
            self.assertFalse(builder.compile_snapshot(snapshot(rows))["items"])

    def test_unverified_fields_never_use_classic(self):
        rows = [r for r in records() if r["kind"] == "vendor"]
        vendor = builder.compile_snapshot(snapshot(rows))["vendors"][100001]
        self.assertEqual(vendor, {"name": "Vendor 100001", "faction": "?"})

    def test_player_positions_do_not_become_vendor_pins(self):
        rows = records()
        for record in rows:
            record["positionKind"] = "player"
        vendor = builder.compile_snapshot(snapshot(rows))["vendors"][100001]
        self.assertNotIn("x", vendor)
        self.assertNotIn("mapID", vendor)

    def test_conflicting_prices_omit_price_but_keep_inventory(self):
        rows = records()
        rows[0]["items"][0]["priceCopper"] = 99
        offer = builder.compile_snapshot(snapshot(rows))["items"][100002]["offers"][100001]
        self.assertNotIn("observedCopper", offer)

    def test_partial_merchant_snapshot_keeps_positive_evidence(self):
        rows = records()
        newer = copy.deepcopy(rows[0])
        newer["capturedAt"] = "2026-11-05T02:00:00Z"
        newer["items"] = [{"itemId": 999, "priceCopper": 1}]
        rows.append(newer)
        self.assertEqual(set(builder.compile_snapshot(snapshot(rows))["items"]), {100002})

    def test_old_feed_records_do_not_establish_new_corroboration(self):
        saved = snapshot()
        saved["pages"][0]["response"]["dataAsOf"] = "2026-12-10T00:00:00Z"
        self.assertFalse(builder.compile_snapshot(saved)["items"])

    def test_record_keeps_the_original_recent_evidence_window(self):
        rows = records()
        rows[0]["capturedAt"] = "2026-11-04T23:30:00Z"
        rows[2]["capturedAt"] = "2026-11-05T01:30:00Z"
        rows[4]["capturedAt"] = "2026-11-05T02:30:00Z"
        offer = builder.compile_snapshot(snapshot(rows))["items"][100002]["offers"][100001]
        self.assertEqual(offer["expires"], int(builder.timestamp("2026-12-04T23:30:00Z").timestamp()))

    def test_empty_is_valid_unknown(self):
        self.assertFalse(builder.compile_snapshot(snapshot([]))["items"])

    def test_pagination_and_snapshot_consistency(self):
        first, second = page(records()[:3]), page(records()[3:])
        next_url = builder.SOURCE + "&offset=3"
        first.update(total=6, next=next_url)
        second.update(offset=3, total=6)
        saved = builder.download_snapshot(lambda url: first if url == builder.SOURCE else second)
        self.assertEqual(len(builder.compile_snapshot(saved)["items"]), 1)
        second["dataAsOf"] = "2026-11-05T03:15:00Z"
        with self.assertRaises(ValueError):
            builder.download_snapshot(lambda url: first if url == builder.SOURCE else second)

    def test_keyed_pagination_remains_reproducible_without_credentials(self):
        urls = []
        def get(url):
            urls.append(url)
            return page(records())
        with patch.dict(builder.os.environ, {"EVERLOOT_API_KEY": "test-secret"}):
            saved = builder.download_snapshot(get)
        self.assertEqual(urls, [builder.KEYED_SOURCE])
        self.assertNotIn("test-secret", json.dumps(saved))
        self.assertEqual(len(builder.compile_snapshot(saved)["items"]), 1)

    def test_authorization_is_in_header_and_redirects_are_rejected(self):
        with patch.object(builder.urllib.request, "build_opener") as create_opener:
            response = create_opener.return_value.open.return_value.__enter__.return_value
            response.url = builder.KEYED_SOURCE
            response.read.return_value = json.dumps(page()).encode()
            builder.fetch(builder.KEYED_SOURCE, api_key="test-secret")
            request = create_opener.return_value.open.call_args.args[0]
            self.assertEqual(request.get_header("Authorization"), "Bearer test-secret")
            self.assertNotIn("test-secret", request.full_url)
        with self.assertRaisesRegex(ValueError, "redirect"):
            builder.RejectRedirects().redirect_request(None, None, 302, "", {}, "https://example.com")

    def test_keyed_download_can_exceed_anonymous_page_budget(self):
        for key, succeeds in [("", False), ("test-secret", True)]:
            calls = []
            def get(url):
                offset = len(calls)
                calls.append(url)
                result = page([records()[0]])
                source = builder.KEYED_SOURCE if key else builder.SOURCE
                result.update(offset=offset, total=26,
                              next=source + "&offset=" + str(offset + 1) if offset < 25 else None)
                return result
            with patch.dict(builder.os.environ, {"EVERLOOT_API_KEY": key}):
                if succeeds:
                    self.assertEqual(len(builder.download_snapshot(get)["pages"]), 26)
                else:
                    with self.assertRaisesRegex(ValueError, "request budget"):
                        builder.download_snapshot(get)
                    self.assertEqual(len(calls), 25)

    def test_reject_unavailable_partial_and_unsafe_pages(self):
        for mutate in [lambda p: p.update(unreachable=True), lambda p: p.update(ok=False),
                       lambda p: p.update(total=100), lambda p: p.update(next="https://example.com/"),
                       lambda p: p.update(dataAsOf=None), lambda p: p.update(attribution={})]:
            response = page()
            mutate(response)
            with self.assertRaises(ValueError):
                builder.download_snapshot(lambda url: response)

    def test_deterministic_lua_and_string_escaping(self):
        data = builder.compile_snapshot(snapshot())
        data["vendors"][100001]["name"] = 'Éowyn あ "test"\\\n'
        text = builder.render(data, "test-checksum")
        self.assertEqual(text, builder.render(data, "test-checksum"))
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "Data.lua"
            path.write_text(text, encoding="utf-8")
            if shutil.which("luac"):
                subprocess.run(["luac", "-p", str(path)], check=True)

    def test_failed_refresh_preserves_both_outputs(self):
        with tempfile.TemporaryDirectory() as directory:
            source, output = Path(directory) / "source.json", Path(directory) / "Data.lua"
            source.write_bytes(builder.encode(snapshot()))
            output.write_text("last known good", encoding="utf-8")
            original = source.read_bytes()
            argv = ["build_data", "--refresh", "--snapshot", str(source), "--output", str(output), "--contributions", str(empty_contributions(directory))]
            with patch.object(sys, "argv", argv), patch.object(builder, "download_snapshot", side_effect=ValueError("unavailable")):
                with self.assertRaises(ValueError):
                    builder.main()
            self.assertEqual(output.read_text(encoding="utf-8"), "last known good")
            self.assertEqual(source.read_bytes(), original)

    def test_publication_failures_preserve_validated_pair(self):
        write_synced, replace = builder.write_synced, Path.replace
        for failure in ("stage Lua", "stage snapshot", "stage backup", "replace snapshot", "replace Lua",
                        "interrupt after snapshot replacement"):
            with self.subTest(failure=failure), tempfile.TemporaryDirectory() as directory:
                source, output, argv, changed = changed_refresh(directory)
                previous = [source.read_bytes(), output.read_bytes()]
                entries = sorted(p.relative_to(directory) for p in Path(directory).rglob("*"))

                def fail_write(file, content):
                    name = Path(file.name).name
                    stage = "stage Lua" if name.startswith(".Data.lua.") else {
                        "snapshot.next": "stage snapshot", "snapshot.previous": "stage backup",
                    }.get(name)
                    if failure == stage:
                        file.write(content[:20])
                        raise OSError(f"simulated {failure}")
                    return write_synced(file, content)

                def fail_replace(path, target):
                    if (failure == "replace Lua" and target == output.resolve() or
                        failure == "replace snapshot" and path.name == "snapshot.next"):
                        raise OSError(f"simulated {failure}")
                    if failure == "interrupt after snapshot replacement" and path.name == "snapshot.next":
                        replace(path, target)
                        raise KeyboardInterrupt(f"simulated {failure}")
                    return replace(path, target)

                expected_error = KeyboardInterrupt if failure.startswith("interrupt") else OSError
                with (patch.object(sys, "argv", argv + ["--refresh"]),
                      patch.object(builder, "download_snapshot", return_value=changed),
                      patch.object(builder, "write_synced", fail_write),
                      patch.object(Path, "replace", fail_replace)):
                    with self.assertRaisesRegex(expected_error, f"simulated {failure}"):
                        builder.main()
                self.assertEqual([source.read_bytes(), output.read_bytes()], previous)
                self.assertEqual(sorted(p.relative_to(directory) for p in Path(directory).rglob("*")), entries)
                with patch.object(sys, "argv", argv + ["--check"]):
                    builder.main()

    def test_failed_rollback_retains_recovery_copy(self):
        with tempfile.TemporaryDirectory() as directory:
            source, output, argv, changed = changed_refresh(directory)
            old_snapshot, old_output = source.read_bytes(), output.read_bytes()
            replace = Path.replace

            def unavailable(path, target):
                if target == output.resolve() or path.name == "snapshot.previous":
                    raise PermissionError("locked by another process")
                return replace(path, target)

            with (patch.object(sys, "argv", argv + ["--refresh"]),
                  patch.object(builder, "download_snapshot", return_value=changed),
                  patch.object(Path, "replace", unavailable)):
                with self.assertRaisesRegex(OSError, "previous snapshot preserved"):
                    builder.main()
                with self.assertRaisesRegex(ValueError, "awaiting recovery"):
                    builder.main()
            work = source.with_name(".source.json.refresh")
            backup = work / "snapshot.previous"
            self.assertEqual(backup.read_bytes(), old_snapshot)
            self.assertEqual(output.read_bytes(), old_output)
            backup.replace(source)
            work.rmdir()
            with patch.object(sys, "argv", argv + ["--check"]):
                builder.main()

    def test_rolling_feed_cannot_remove_confirmed_inventory(self):
        with tempfile.TemporaryDirectory() as directory:
            source, output = Path(directory) / "source.json", Path(directory) / "Data.lua"
            source.write_bytes(builder.encode(snapshot()))
            checksum = hashlib.sha256(source.read_bytes()).hexdigest()
            output.write_text(builder.render(builder.compile_snapshot(snapshot()), checksum), encoding="utf-8")
            original_output, original_source = output.read_bytes(), source.read_bytes()
            argv = ["build_data", "--refresh", "--snapshot", str(source), "--output", str(output), "--contributions", str(empty_contributions(directory))]
            fresh_empty = snapshot([])
            fresh_empty["pages"][0]["response"]["dataAsOf"] = datetime.now(timezone.utc).isoformat()
            with patch.object(sys, "argv", argv), patch.object(builder, "download_snapshot", return_value=fresh_empty):
                builder.main()
            self.assertEqual(output.read_bytes(), original_output)
            self.assertEqual(source.read_bytes(), original_source)

            # Force a changed refresh so the retained record must survive a new snapshot and offline build.
            fresh_rows = records()
            for row in fresh_rows:
                row["capturedAt"] = fresh_empty["pages"][0]["response"]["dataAsOf"]
                if row["kind"] == "vendor":
                    row["items"][0]["itemId"] = 100003
            latest = snapshot(fresh_rows)
            latest["pages"][0]["response"]["dataAsOf"] = fresh_rows[0]["capturedAt"]
            with patch.object(sys, "argv", argv), patch.object(builder, "download_snapshot", return_value=latest):
                builder.main()
            persisted = json.loads(source.read_bytes())
            data = builder.compile_sources(persisted, Path(argv[-1]))
            self.assertEqual(set(data["items"]), {100002, 100003})
            self.assertEqual(persisted["retainedInventory"][0]["sourceSHA256"], checksum)
            old_offer = data["items"][100002]["offers"][100001]
            self.assertEqual(old_offer["lastSeen"], "2026-11-05T01:00:00Z")
            self.assertEqual(output.read_text(encoding="utf-8"),
                             builder.render(data, hashlib.sha256(source.read_bytes()).hexdigest()))

    def test_unchanged_refresh_does_not_create_metadata_only_changes(self):
        with tempfile.TemporaryDirectory() as directory:
            source, output = Path(directory) / "source.json", Path(directory) / "Data.lua"
            saved = snapshot([])
            source.write_bytes(builder.encode(saved))
            output.write_text(builder.render(builder.compile_snapshot(saved), hashlib.sha256(builder.encode(saved)).hexdigest()),
                              encoding="utf-8")
            original_output, original_source = output.read_bytes(), source.read_bytes()
            fresh_empty = snapshot([])
            fresh_empty["pages"][0]["response"]["dataAsOf"] = datetime.now(timezone.utc).isoformat()
            argv = ["build_data", "--refresh", "--snapshot", str(source), "--output", str(output), "--contributions", str(empty_contributions(directory))]
            with patch.object(sys, "argv", argv), patch.object(builder, "download_snapshot", return_value=fresh_empty):
                builder.main()
            self.assertEqual(output.read_bytes(), original_output)
            self.assertEqual(source.read_bytes(), original_source)
            output.write_text("corrupted generated file", encoding="utf-8")
            with patch.object(sys, "argv", argv), patch.object(builder, "download_snapshot", return_value=fresh_empty):
                with self.assertRaisesRegex(ValueError, "Existing output differs"):
                    builder.main()
            self.assertEqual(source.read_bytes(), original_source)

    def test_checked_in_data_reproduces_offline(self):
        subprocess.run([sys.executable, str(ROOT / "scripts/build_data.py"), "--check"], check=True)


if __name__ == "__main__":
    unittest.main()
