import tempfile
import unittest
from pathlib import Path

from asset_plan import inspect_game


class AssetPlanTests(unittest.TestCase):
    def test_room_edits_and_companion(self):
        with tempfile.TemporaryDirectory() as tmp:
            room = Path(tmp) / "spring_probe.txt"
            header = "room 0 0 4 2 A bat by the crow tree\n"
            def cast(directives):
                room.write_text(header + directives + "\n---\nP...\n####\n", encoding="utf8")
                catalog = inspect_game(room)
                return catalog["rooms"][room.stem], catalog["items"]

            first, items = cast("spawn 0 crow 1 0")
            self.assertEqual(first["kinds"], ["crow"])
            self.assertEqual(first["sets"], items["the Crows"]["sets"])
            second, _ = cast("spawn 2 roller 1 0\nambush zzrobins 2 0")
            self.assertEqual(second["kinds"], ["roller", "zzrobins"])
            self.assertIn("enemies/ribbon_robins/v1/set", second["sets"])
            self.assertTrue(set(second["sets"]).isdisjoint(first["sets"]))


if __name__ == "__main__":
    unittest.main()
