"""Integration regression, not a model trial. Requires the built native bundle."""
import argparse
import json
import os
from pathlib import Path
import tempfile
import unittest

import benchmark


@unittest.skipUnless(os.environ.get('PCB_CLI') and os.environ.get('PCB_TEST_RENDER') == '1',
                     'set PCB_CLI and PCB_TEST_RENDER=1 with KiCad/Godot/display available')
class GradingTests(unittest.TestCase):
    def test_independent_rating_oracle(self):
        with tempfile.TemporaryDirectory(prefix='f6-grade-') as directory:
            root = Path(directory)
            args = argparse.Namespace(pcb=os.environ['PCB_CLI'], case='smoke')
            self.assertEqual(benchmark.reference(args, root), 0)
            report = benchmark.read(root/'grade/report.json')
            self.assertTrue(report['automatedPass'])
            self.assertEqual(report['humanReview']['electrical'], 'pending')
            # The candidate's own catalogue is not the grading authority. Switch
            # to the deliberately underrated offer while connectivity/DRC stay
            # unchanged. A fresh trusted catalogue must reject that selection.
            source = Path(args.board).with_suffix('.sourcing.json')
            bindings = benchmark.read(source)
            for value in bindings.values():
                if value['sku'] == 'R1000':
                    value.update(sku='R1000-LOW', mpn='F6-R1000-LOW')
            benchmark.write(source, bindings)
            failed = root/'underrated'
            failed.mkdir()
            self.assertEqual(benchmark.grade(args, failed), 1)
            report = benchmark.read(failed/'report.json')
            self.assertFalse(report['automatedPass'])
            self.assertFalse(report['checks']['intentAndRatings'])
            self.assertTrue(report['checks']['internalDrc'])
            self.assertTrue(report['checks']['kicadDrc'])
            self.assertNotEqual(report['approval'], 'approved')


if __name__ == '__main__':
    unittest.main()
