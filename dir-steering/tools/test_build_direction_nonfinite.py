#!/usr/bin/env python3
"""Hermetic regression tests for build_direction.py's non-finite guard.

No ds4 binary, GGUF model, CUDA toolchain, network or live state is used.
The module under test is loaded by path so the same test file can be run
against a pristine base copy (BUILD_DIRECTION_PATH) and the patched tree.
"""

from __future__ import annotations

import importlib.util
import math
import os
import sys
import tempfile
import unittest
from pathlib import Path

TARGET = Path(os.environ.get("BUILD_DIRECTION_PATH", str(Path(__file__).with_name("build_direction.py")))).resolve()
SPEC = importlib.util.spec_from_file_location("build_direction_under_test", TARGET)
bd = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(bd)


class FiniteControls(unittest.TestCase):
    def test_finite_vector_is_unit_length(self):
        out = bd.normalize([3.0, 4.0])
        self.assertEqual(len(out), 2)
        self.assertAlmostEqual(math.sqrt(sum(x * x for x in out)), 1.0, places=12)
        self.assertAlmostEqual(out[0], 0.6, places=12)
        self.assertAlmostEqual(out[1], 0.8, places=12)

    def test_negative_components_are_preserved(self):
        out = bd.normalize([-3.0, 4.0])
        self.assertAlmostEqual(out[0], -0.6, places=12)
        self.assertAlmostEqual(out[1], 0.8, places=12)

    def test_zero_vector_is_returned_unchanged(self):
        self.assertEqual(bd.normalize([0.0, 0.0]), [0.0, 0.0])

    def test_empty_vector_is_returned_unchanged(self):
        self.assertEqual(bd.normalize([]), [])

    def test_squared_norm_rejected_when_it_overflows(self):
        # finite inputs, but x*x overflows to inf: must not become a zero vector
        with self.assertRaises((ValueError, ArithmeticError)):
            bd.normalize([1e200, 1e200])


class NonFiniteFailClosed(unittest.TestCase):
    def test_nan_element_rejected(self):
        with self.assertRaises((ValueError, ArithmeticError)):
            bd.normalize([1.0, float("nan")])

    def test_positive_infinity_element_rejected(self):
        with self.assertRaises((ValueError, ArithmeticError)):
            bd.normalize([1.0, float("inf")])

    def test_negative_infinity_element_rejected(self):
        with self.assertRaises((ValueError, ArithmeticError)):
            bd.normalize([1.0, float("-inf")])

    def test_no_non_finite_output_is_produced_for_any_fixture(self):
        fixtures = [
            [float("nan")],
            [1.0, float("nan"), 2.0],
            [float("inf"), 1.0],
            [1.0, float("-inf")],
            [1e308, 1e308],
        ]
        for vec in fixtures:
            with self.subTest(vec=vec):
                try:
                    out = bd.normalize(vec)
                except (ValueError, ArithmeticError):
                    continue
                self.assertTrue(all(math.isfinite(x) for x in out), out)


class MainNeverWritesCorruptDirection(unittest.TestCase):
    def test_nan_capture_does_not_publish_direction_files(self):
        with tempfile.TemporaryDirectory(prefix="r44-nonfinite-") as td:
            root = Path(td)
            good = root / "good.txt"
            bad = root / "bad.txt"
            good.write_text("synthetic good\n", encoding="utf-8")
            bad.write_text("synthetic bad\n", encoding="utf-8")
            out = root / "direction.json"

            def fake_capture(ds4, model, prompt, system, think, ctx, component, work):
                rows = []
                for _ in range(bd.N_LAYER):
                    row = [0.0] * bd.N_EMBD
                    row[0] = float("nan")
                    rows.append(row)
                return rows

            original_capture = bd.run_capture
            original_argv = sys.argv
            bd.run_capture = fake_capture
            sys.argv = [
                "build_direction.py",
                "--good-file", str(good),
                "--bad-file", str(bad),
                "--out", str(out),
            ]
            try:
                with self.assertRaises((ValueError, ArithmeticError)):
                    bd.main()
            finally:
                bd.run_capture = original_capture
                sys.argv = original_argv
            self.assertFalse(out.exists(), "metadata written despite non-finite dump")
            self.assertFalse(out.with_suffix(".f32").exists(), "corrupt f32 published")


if __name__ == "__main__":
    unittest.main(verbosity=2)
