import runpy
import unittest
from pathlib import Path

next_tag = runpy.run_path(str(Path(__file__).resolve().parents[1] / "Tools/release-version.py"))["next_tag"]
INFO = dict(CFBundleShortVersionString="0.10.0", CFBundleVersion="12", CFBundleIdentifier="sample.app")
FEED = b"""<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel><sparkle:bundleIdentifier>sample.app</sparkle:bundleIdentifier><item>
<sparkle:shortVersionString>0.9.0</sparkle:shortVersionString>
<sparkle:version>11</sparkle:version></item></channel></rss>"""


class ReleaseTest(unittest.TestCase):
    def test_new_release(self):
        self.assertEqual(next_tag(INFO, None), "v0.10.0")
        self.assertEqual(next_tag(INFO, FEED), "v0.10.0")

    def test_existing_version_is_ci_only(self):
        same = dict(INFO, CFBundleShortVersionString="0.9.0", CFBundleVersion="11")
        self.assertEqual(next_tag(same, FEED), "")

    def test_reject_mismatched_release(self):
        for change in (dict(CFBundleIdentifier="other"), dict(CFBundleVersion="11"),
                       dict(CFBundleShortVersionString="0.9.0"), dict(CFBundleShortVersionString="0.8.9"),
                       dict(CFBundleShortVersionString="0.10.0-rc"), dict(CFBundleVersion="10")):
            with self.subTest(change=change), self.assertRaises(ValueError):
                next_tag(dict(INFO, **change), FEED)


if __name__ == "__main__":
    unittest.main()
