"""Host-side checks for the userspace tile protocol; no FPGA is required."""

import ctypes
from pathlib import Path
import struct
import sys
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import npu_tile  # noqa: E402


class TileProtocolTests(unittest.TestCase):
    def setUp(self):
        self.left = [[1, -2], [0, 3], [-1, 4], [7, 0]]
        self.right = [[2, -1, 0, 4], [-3, 5, 1, -2]]
        self.payload = bytes([1, 0, 255, 7, 2, 255, 0, 4,
                              254, 3, 4, 0, 253, 5, 1, 254])
        self.expected = (8, -11, -2, 8, -9, 15, 3, -6,
                         -14, 21, 4, -12, 14, -7, 0, 28)

    def test_signed_lane_layout_and_reference(self):
        self.assertEqual(npu_tile.encode(self.left, self.right), self.payload)
        self.assertEqual(npu_tile.reference(self.left, self.right), self.expected)

    def test_invalid_dimensions_and_k(self):
        with self.assertRaises(ValueError):
            npu_tile.encode([[], [], [], []], [])
        with self.assertRaises(ValueError):
            npu_tile.encode([[1], [2], [3]], [[1, 2, 3, 4]])
        with self.assertRaises(ValueError):
            npu_tile.encode([[1], [2], [3], [4]], [[1, 2, 3]])
        with self.assertRaises(ValueError):
            npu_tile.encode([[]] * 4, [[0] * 4] * (npu_tile.MAX_K + 1))

    def test_reply_status_is_checked(self):
        self.assertEqual(npu_tile.read_reply(struct.pack("<I16i", 0, *self.expected)), self.expected)
        with self.assertRaisesRegex(RuntimeError, "Tile status 2"):
            npu_tile.read_reply(struct.pack("<I16i", 2, *([0] * 16)))

    def test_ioctl_job_abi_with_mock_device(self):
        def ioctl(device, command, job):
            self.assertEqual(command, 0x40184E20)
            source, destination, k, reserved = struct.unpack("=QQII", job)
            self.assertEqual((k, reserved), (2, 0))
            self.assertEqual(ctypes.string_at(source, len(self.payload)), self.payload)
            reply = struct.pack("<I16i", 0, *self.expected)
            ctypes.memmove(destination, reply, len(reply))
            return 0

        with mock.patch.object(npu_tile.fcntl, "ioctl", side_effect=ioctl):
            result, elapsed = npu_tile.device_tile(object(), self.payload)
        self.assertEqual(result, self.expected)
        self.assertGreaterEqual(elapsed, 0)


if __name__ == "__main__":
    unittest.main()
