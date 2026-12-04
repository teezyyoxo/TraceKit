"""BVR imports use synthetic geometry so no repair files are redistributed."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from board_export import open_board
from src.parsers.boardview import parse

LOCAL = """BVRAW_FORMAT_3

PART_NAME U1
 PART_SIDE T
 PART_ORIGIN 100.25 200.75
 PART_OUTLINE_RELATIVE -4 -8 8 -8 8 8 -4 8
 PIN_ID U1-A1
  PIN_NAME Input
  PIN_NUMBER A1
  PIN_ORIGIN 2.5 -3
  PIN_SIDE T
  PIN_NET SYS_RAIL
 PIN_END
 PIN_ID U1-A2
  PIN_NUMBER A2
  PIN_ORIGIN 6 1
  PIN_SIDE B
  PIN_NET NC
 PIN_END
PART_END

PART_NAME DNP1
 PART_SIDE T
 PART_ORIGIN 0 0

PART_NAME C2
 PART_SIDE B
 PART_ORIGIN 0 0
 PIN_ID C2-1
  PIN_NUMBER 1
  PIN_ORIGIN 140 230
  PIN_SIDE B
  PIN_NET SYS_RAIL
 PIN_END
PART_END
OUTLINE_POINTS 0 0 300 0 300 300 0 300
"""

LEGACY = """BVRAW_FORMAT_1
<<Layout>>
XCoord\tYCoord
0\t0
1\t0
1\t1
0\t1
<<Nail>>
Test\tX\tY\tType\tGrid\tSide\tID\tNet
12\t0.3\t0.2\t1\tB5\t(B)\t7\tSYS_RAIL
<<Pin>>
Ref\tSide\tID\tPin\tX\tY\tLayer\tNet
"C1"\t"(B)"\t15\t"1"\t0.1\t0.2\t2\t"SYS_RAIL"
"C1"\t"(B)"\t16\t"2"\t0.125\t0.21\t2\t"GND"
"U1"\t"(T)"\t17\t"A1"\t0.75\t0.9\t1\t"SYS_RAIL"
"""


class BVRParserTests(unittest.TestCase):
    def setUp(self):
        root = TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.root = Path(root.name)

    def write(self, text, name="test.bvr"):
        path = self.root / name
        path.write_text(text, encoding="utf-8")
        return path

    def test_bvr3_local_positions_exact_pin_numbers_and_sides(self):
        path = self.write(LOCAL)
        model = parse(path)
        self.assertEqual(set(model.components), {"U1", "C2"})
        self.assertEqual(model.signals["SYS_RAIL"], [("U1", "A1"), ("C2", "1")])
        self.assertNotIn("NC", model.signals)
        self.assertEqual(model.shapes["_bvr_U1"].bbox_override, (-4, -8, 8, 8))

        data = json.loads(open_board(str(path)))
        self.assertTrue(data["ok"])
        self.assertEqual(data["meta"]["format"], "bvr")
        self.assertEqual(data["outline"][0][0], data["outline"][0][-1])
        u1, c2 = data["components"]
        self.assertEqual((u1["layer"], c2["layer"]), (0, 1))
        self.assertEqual((u1["pins"][0]["name"], u1["pins"][0]["x"], u1["pins"][0]["y"]),
                         ("A1", 102.75, 197.75))
        self.assertEqual((u1["pins"][1]["net"], u1["pins"][1]["layer"]), (-1, 1))
        self.assertEqual((c2["x"], c2["y"]), (140, 230))

    def test_bvr3_absolute_variant_and_content_sniff(self):
        absolute = LOCAL.replace("2.5 -3", "102.75 197.75").replace("6 1", "106.25 201.75")
        path = self.write("\ufeff" + absolute, "unknown.dat")
        model = parse(path)
        pin = model.shapes[model.components["U1"].shape].pins[0]
        self.assertEqual(pin, ("A1", 2.5, -3.0))
        self.assertEqual(parse(path).components["C2"].layer, "BOTTOM")

    def test_bvr1_tabular_rows_nails_and_unit_conversion(self):
        data = json.loads(open_board(str(self.write(LEGACY))))
        self.assertTrue(data["ok"], data)
        points = {part["ref"]: part for part in data["components"]}
        c1, nail = points["C1"], points["$12"]
        self.assertEqual((c1["layer"], nail["layer"]), (1, 1))
        self.assertEqual((c1["pins"][1]["x"], c1["pins"][1]["y"]), (125, 210))
        self.assertEqual((nail["pins"][0]["x"], nail["pins"][0]["y"]), (300, 200))
        self.assertEqual(nail["pins"][0]["net"], c1["pins"][0]["net"])
        self.assertEqual(data["outline"][0][2], [1000, 1000])

    def test_invalid_geometry_and_ambiguous_pin_are_rejected(self):
        variants = [
            LOCAL.replace("PIN_ORIGIN 2.5 -3", "PIN_ORIGIN NaN 0"),
            LOCAL.replace("PIN_NUMBER A2", "PIN_NUMBER A1"),
            LOCAL.replace("PIN_END\n PIN_ID U1-A2", "\n PIN_ID U1-A2"),
            LOCAL.replace("BVRAW_FORMAT_3", "BVRAW_FORMAT_99"),
        ]
        for text in variants:
            with self.subTest(text=text[:100]):
                result = json.loads(open_board(str(self.write(text))))
                self.assertFalse(result["ok"])
                self.assertIn("BVR", result["reason"])
