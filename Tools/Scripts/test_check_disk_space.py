"""Exercise the storage preflight without allocating disk space."""

from io import StringIO
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import check_disk_space as disk


class DiskSpaceTests(unittest.TestCase):
    def setUp(self):
        for stream in ("sys.stdout", "sys.stderr"):
            output = patch(stream, new=StringIO())
            output.start()
            self.addCleanup(output.stop)

    def test_estimated_growth_must_leave_the_reserve_available(self):
        for growth, blocks, expected in [(0, 0, True), (0, -1, False), (4, 0, True), (4, -1, False)]:
            with self.subTest(growth=growth, blocks=blocks):
                with patch("os.statvfs", return_value=available(40 + growth, blocks)):
                    self.assertEqual(disk.check_space([Path.cwd()], growth), expected)

    def test_new_cache_uses_parent_volume_once(self):
        paths = [Path.cwd(), Path.cwd() / "missing-test-cache" / "DerivedData"]
        with patch("os.statvfs", return_value=available(45)) as stat:
            self.assertTrue(disk.check_space(paths, 5))
            stat.assert_called_once_with(Path.cwd().resolve())

    def test_low_space_on_second_volume_blocks_expansion(self):
        with patch.object(Path, "exists", return_value=True), \
                patch.object(Path, "resolve", autospec=True, side_effect=lambda path: path), \
                patch.object(Path, "stat", side_effect=[SimpleNamespace(st_dev=i) for i in (1, 2)]), \
                patch("os.statvfs", side_effect=[available(80), available(41)]):
            self.assertFalse(disk.check_space([Path("/project"), Path("/cache")], 2))

    def test_invalid_or_unknown_capacity_fails_closed(self):
        with patch("sys.argv", ["check", "--growth-gib", "-1"]), self.assertRaises(SystemExit) as error:
            disk.main()
        self.assertEqual(error.exception.code, 2)
        with patch("sys.argv", ["check", "--growth-gib", "1"]), patch("os.statvfs", side_effect=OSError()):
            self.assertEqual(disk.main(), 1)


def available(gib, blocks=0):
    return SimpleNamespace(f_bavail=gib * (1024**3 // 4096) + blocks, f_frsize=4096)
