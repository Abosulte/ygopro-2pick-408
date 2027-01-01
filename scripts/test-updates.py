"""Offline lock format, gitlink and stale proposal tests."""
import base64
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import upstream as u


class Updates(unittest.TestCase):
    def test_local_resources_avoid_checkout(self):
        with patch.object(u, "checkout") as get, patch.object(u, "verify") as verify:
            u.fetch(Path("stage"), local_resources=True)
            verify.assert_called_once_with(Path("stage/src"))
            self.assertEqual([call.args[1] for call in get.call_args_list],
                             ["SRVPRO_COMMIT", "YGOPRO_SHA", "CORE_SHA", "SCRIPTS_SHA"])

    def test_candidate(self):
        with tempfile.TemporaryDirectory() as tmp:
            lock = Path(tmp) / "upstream.lock"
            data = u.LOCK.read_bytes()
            env = dict(BASE="main", CANDIDATE_LOCK=base64.b64encode(data).decode())
            with patch.object(u, "LOCK", lock), patch.dict(os.environ, env):
                with patch.object(u, "git", side_effect=["a", "b"]), self.assertRaises(SystemExit):
                    u.accept()
                self.assertFalse(lock.exists())
                with patch.object(u, "git", return_value="a"):
                    u.accept()
                self.assertEqual(lock.read_bytes(), data)
                os.environ["CANDIDATE_LOCK"] = base64.b64encode(data+b"EXTRA=0\n").decode()
                with self.assertRaises(ValueError):
                    u.accept()
                self.assertEqual(lock.read_bytes(), data)

    def test_unchanged_server_skips_independent_gitlink_heads(self):
        pins = u.read_lock(u.LOCK)
        heads = {ref: pins[key] for key, ref in u.REPOS.items() if key not in u.LINKS}

        def git(_, command, flag, url, branch, **kwargs):
            self.assertEqual(command, "ls-remote")
            return heads.pop((url, branch.removeprefix("refs/heads/")))

        with tempfile.TemporaryDirectory() as tmp, patch.object(u, "git", git), \
             patch.object(u, "LOCK", Path(tmp) / "upstream.lock"):
            u.LOCK.write_bytes((u.ROOT / "upstream.lock").read_bytes())
            u.update()
            self.assertEqual(u.read_lock(u.LOCK), pins)
        self.assertFalse(heads)

    def test_reject_moved_link(self):
        locks = u.read_lock(u.LOCK)
        with patch.object(u, "gitlinks", return_value={"CORE_SHA": "a"*40}), \
             patch.object(u, "advances", return_value=False), self.assertRaises(ValueError):
            u.checked_links(".", locks, ".")

    def test_wrong_remote(self):
        with patch.object(u, "git", side_effect=["other", "ocgcore", "160000 commit " + "a"*40 + " ocgcore"]):
            with self.assertRaises(ValueError):
                u.gitlinks(".")


class SourceLists(unittest.TestCase):
    def test_missing_and_changed_manifests(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "gframe").mkdir()
            premake = root / "gframe/premake5.lua"
            premake.write_text("-- new syntax")
            with self.assertRaisesRegex(ValueError, r"Cannot parse.*premake5.lua .*0"):
                u.verify_sources(root)
            premake.write_text('"other.cpp"')
            with self.assertRaisesRegex(ValueError, "sources differ.*other.cpp"):
                u.verify_sources(root)


if __name__ == "__main__":
    unittest.main()
