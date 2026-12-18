import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import update_data_docs as docs
from build_data import ROOT


class DataDocumentationTests(unittest.TestCase):
    def test_coverage_updates_preserve_published_history(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            vendor_name = "あったかい商人"
            readme, changelog = root / "README.md", root / "CHANGELOG.md"
            readme.write_text(vendor_name + "\n" + docs.START + "\nold coverage\n" + docs.END, encoding="utf-8")
            published = f"\n## [0.1.0]\n\nPublished vendor name: {vendor_name}.\n"
            changelog.write_text("# Changelog\n\n## [Unreleased]\n\n### Added\n\n- Existing feature.\n" + published,
                                 encoding="utf-8")
            dataset = {"items": {1: {}}, "vendors": {2: {}}, "metadata": {"dataAsOf": "2026-11-05T00:00:00Z"}}
            docs.update(root, dataset)
            readme_text = readme.read_text(encoding="utf-8")
            self.assertIn(vendor_name, readme_text)
            self.assertIn("1 confirmed item and 1 vendor", readme_text)
            self.assertTrue(changelog.read_text(encoding="utf-8").endswith(published))
            docs.update(root, dataset, check=True)
            dataset["items"] = {}
            with self.assertRaises(ValueError):
                docs.update(root, dataset, check=True)
            docs.update(root, dataset)
            self.assertEqual(changelog.read_text(encoding="utf-8").count(docs.ENTRY), 1)

    def test_checked_in_coverage_is_current(self):
        # Use a legacy locale on POSIX and the system code page on Windows.
        env = dict(os.environ, LC_ALL="C", PYTHONCOERCECLOCALE="0")
        subprocess.run([sys.executable, "-X", "utf8=0", str(ROOT / "scripts/update_data_docs.py"), "--check"],
                       env=env, cwd=ROOT, check=True)


if __name__ == "__main__":
    unittest.main()
