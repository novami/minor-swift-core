"""python3 Tools/test_prepare_release.py"""
import pathlib
import subprocess
import sys
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).with_name("prepare-release.py")


class PrepareRelease(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.root = pathlib.Path(self.folder.name)
        self.addCleanup(self.folder.cleanup)
        self.git("init", "-q")
        self.write("Config/Version.xcconfig", "MARKETING_VERSION = 0.7.3\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n")

    def git(self, *arguments):
        identity = ["-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"]
        subprocess.run(["git", "-C", str(self.root), *identity, *arguments], check=True, capture_output=True)

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")

    def run_script(self, unreleased, last="## 0.7.3", tag="0.7.3", heading="## Unreleased"):
        self.write("CHANGELOG.md", f"# Changelog\n\n{heading}\n\n{unreleased}\n\n{last}\n\n- Old.\n")
        self.git("add", ".")
        self.git("commit", "-q", "--allow-empty", "-m", "x")
        if tag:
            self.git("tag", "-f", tag)
        return subprocess.run([sys.executable, "-I", str(SCRIPT), str(self.root), "2026-12-25", "--write"], capture_output=True, text=True)

    def test_kinds_of_changes(self):
        for entries, version in [
            ("- Fixed: A.\n- Security: B.", "0.7.4"), ("- Fixed: A.\n- New.", "0.8.0"), ("- Breaking: Gone.", "0.8.0"),
            ("### Fixed\n\n- A.", "0.7.4"), ("### Fixed\n\n- A.\n\n### Added\n\n- B.", "0.8.0"), ("", ""),
        ]:
            with self.subTest(entries):
                done = self.run_script(entries)
                self.assertEqual((done.returncode, done.stdout.strip()), (0, version), done.stderr)

    def test_major_after_one(self):
        self.assertEqual(self.run_script("- Breaking: Gone.", "## 1.4.1", "1.4.1").stdout, "2.0.0\n")

    def test_keeps_the_form_of_the_headings(self):
        self.run_script("- Fixed: A.", "## [0.7.3] - 2026-12-23", heading="## [Unreleased]")
        text = (self.root / "CHANGELOG.md").read_text(encoding="utf-8")
        self.assertIn("## [Unreleased]\n\n## [0.7.4] - 2026-12-25\n\n- Fixed: A.\n\n## [0.7.3]", text)
        self.assertIn("MARKETING_VERSION = 0.7.4\n", (self.root / "Config/Version.xcconfig").read_text(encoding="utf-8"))

    def test_a_merged_release_without_a_tag_is_reported(self):
        done = self.run_script("", "## 0.8.0")
        self.assertEqual((done.returncode, done.stdout), (1, ""))
        self.assertIn("0.8.0 is in the changelog", done.stderr)

    def test_takes_the_newest_patch_of_the_core(self):
        with tempfile.TemporaryDirectory() as folder:
            def core(*arguments):
                identity = ["-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"]
                return subprocess.run(["git", "-C", folder, *identity, *arguments], check=True, capture_output=True, text=True).stdout.strip()

            core("init", "-q")
            commits = {}
            for version in ("0.3.0", "0.3.9", "0.3.10", "0.4.0"):
                core("commit", "-q", "--allow-empty", "-m", version)
                core("tag", *(["-a", "-m", "x"] if version == "0.3.10" else []), version)
                commits[version] = core("rev-parse", "HEAD")
            name = "App.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
            text = """{
  "pins" : [
    {
      "identity" : "minor-swift-core",
      "location" : "%s",
      "state" : {
        "revision" : "%s",
        "version" : "%s"
      }
    }
  ]
}
"""
            for now, then in [("0.3.0", "0.3.10"), ("0.3.10", "0.3.10"), ("0.4.0", "0.4.0")]:
                with self.subTest(now):
                    self.write(name, text % (folder, commits[now], now))
                    done = self.run_script("- New.")
                    self.assertEqual((done.returncode, done.stdout), (0, "0.8.0\n"), done.stderr)
                    self.assertEqual((self.root / name).read_text(encoding="utf-8"), text % (folder, commits[then], then))
            # Alone it is no reason for a release.
            self.write(name, text % (folder, commits["0.3.0"], "0.3.0"))
            self.run_script("")
            self.assertIn('"0.3.0"', (self.root / name).read_text(encoding="utf-8"))

    def test_no_tag_yet(self):
        done = self.run_script("- New.", tag=None)
        self.assertEqual((done.returncode, done.stdout), (0, ""))

    def test_old_notes_of_the_update_window(self):
        catalog = '{ "strings": { "updates.notes": { "localizations": { "en": "%s" } } } }'
        for path, text in [("Resources/Localization/en-US.json", '{ "updates": { "notes": "%s" } }'), ("App/Localizable.xcstrings", catalog)]:
            with self.subTest(path):
                self.write(path, text % "One")
                done = self.run_script("- New.")
                self.assertEqual((done.returncode, done.stderr), (1, "updates.notes are still those of 0.7.3\n"))
                self.write(path, text % "Two")
                self.write("CHANGELOG.md", "## Unreleased\n\n- New.\n\n## 0.7.3\n")
                done = subprocess.run([sys.executable, "-I", str(SCRIPT), str(self.root), "2026-12-25"], capture_output=True, text=True)
                self.assertEqual(done.stdout, "0.8.0\n", done.stderr)
                (self.root / path).unlink()


if __name__ == "__main__":
    unittest.main()
