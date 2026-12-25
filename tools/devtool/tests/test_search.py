"""Tests for the lazy, grep-backed project search (tools/devtool/search.py)."""

import os
import tempfile
import unittest

from devtool import search


class SearchTest(unittest.TestCase):
    def test_parse_query_lazy_tokens_and_phrases(self):
        self.assertEqual(search.parse_query('  Shipyard  "patrol wage"  [foo].*  '),
                         ["shipyard", "patrol wage", "[foo].*"])
        self.assertEqual(search.parse_query(""), [])

    def test_search_finds_scripts_docs_and_scenes_with_context(self):
        with tempfile.TemporaryDirectory() as tmp:
            os.makedirs(os.path.join(tmp, "src"))
            os.makedirs(os.path.join(tmp, "docs"))
            os.makedirs(os.path.join(tmp, "scenes"))
            with open(os.path.join(tmp, "src", "demo.gd"), "w") as f:
                f.write("extends Node\n\nfunc pay_patrol_wage(amount):\n\tvar bonus = amount * 2\n\treturn bonus\n")
            with open(os.path.join(tmp, "docs", "guide.md"), "w") as f:
                f.write("# Guide\n\n## Wages\n\nStations pay a patrol wage\nfor armed ships each hour.\n\nOther paragraph.\n")
            with open(os.path.join(tmp, "scenes", "s.tscn"), "w") as f:
                f.write('[gd_scene format=2]\n\n[node name="ElaceFreePort" type="Position3D"]\nshipyard = true\nbuys = {"*": 0.8}\n')

            gd_hits = search.search("patrol wage", scope="scripts", root=tmp)
            self.assertEqual(len(gd_hits), 1)
            self.assertEqual(gd_hits[0]["section"], "func pay_patrol_wage")
            self.assertIn("bonus", "\n".join(t for _, t in gd_hits[0]["snippet"]))

            md_hits = search.search('"patrol wage" armed', scope="docs", root=tmp)
            self.assertEqual(len(md_hits), 1)
            self.assertEqual(md_hits[0]["section"], "Wages")
            snippet_text = "\n".join(t for _, t in md_hits[0]["snippet"])
            self.assertIn("for armed ships each hour.", snippet_text)
            self.assertNotIn("Other paragraph.", snippet_text)

            scn_hits = search.search("shipyard", scope="scenes", root=tmp)
            self.assertEqual(len(scn_hits), 1)
            self.assertEqual(scn_hits[0]["section"], "node ElaceFreePort")

            formatted = search.format_snippet(scn_hits[0])
            self.assertIn("[bold yellow on grey23]shipyard[/]", formatted)
            self.assertIn("\\[node name=", formatted)

            # compiled and drafts directories are excluded
            os.makedirs(os.path.join(tmp, "database", "compiled"))
            with open(os.path.join(tmp, "database", "compiled", "gen.tres"), "w") as f:
                f.write("secret_compiled_token\n")
            self.assertEqual(search.search("secret_compiled_token", scope="all", root=tmp), [])


if __name__ == "__main__":
    unittest.main()
