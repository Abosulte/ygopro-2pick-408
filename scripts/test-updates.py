"""Offline lock format, gitlink and stale proposal tests."""
import base64
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import upstream as u


class Updates(unittest.TestCase):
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

    def test_reject_moved_link(self):
        locks = u.read_lock(u.LOCK)
        with patch.object(u, "gitlinks", return_value={"CORE_SHA": "a"*40}), \
             patch.object(u, "advances", return_value=False), self.assertRaises(ValueError):
            u.checked_links(".", locks, ".")

    def test_wrong_remote(self):
        with patch.object(u, "git", side_effect=["other", "ocgcore", "160000 commit " + "a"*40 + " ocgcore"]):
            with self.assertRaises(ValueError):
                u.gitlinks(".")


if __name__ == "__main__":
    unittest.main()
