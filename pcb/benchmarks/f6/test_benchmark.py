"""Integration regression, not a model trial. Requires the built native bundle."""
import argparse
import json
import os
import shutil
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
            self.assertIn('preflight failed',report['failure'])
            self.assertFalse((failed/'fabrication').exists())
            self.assertNotEqual(report['approval'], 'approved')

    @unittest.skipUnless(os.environ.get('PCB_F6_REPRESENTATIVE'), 'set PCB_F6_REPRESENTATIVE to a passing saved board')
    def test_representative_rejections_and_staging(self):
        with tempfile.TemporaryDirectory(prefix='f6-representative-') as directory:
            root = Path(directory)
            original = Path(os.environ['PCB_F6_REPRESENTATIVE'])
            board = root/original.name
            for suffix in ['.kicad_pcb','.kicad_pro','.sourcing.json']:
                shutil.copy2(original.with_suffix(suffix),board.with_suffix(suffix))
            args = argparse.Namespace(pcb=os.environ['PCB_CLI'],case='representative',board=str(board))
            source = board.with_suffix('.sourcing.json')
            bindings = benchmark.read(source)
            state = benchmark.CLI(args.pcb,root).call('inspect',board=board)['data']
            ids = {p['ref']:p['id'] for p in state['footprints']}
            swapped = dict(bindings)
            swapped[ids['U2']],swapped[ids['U4']] = swapped[ids['U4']],swapped[ids['U2']]
            benchmark.write(source,swapped)
            failed = root/'swapped'
            failed.mkdir()
            self.assertEqual(benchmark.grade(args,failed),1)
            report = benchmark.read(failed/'report.json')
            self.assertTrue(report['checks']['intentAndRatings'])
            self.assertFalse(report['checks']['partIdentities'])
            self.assertFalse((failed/'fabrication').exists())
            benchmark.write(source,bindings)
            project_path = board.with_suffix('.kicad_pro')
            project = benchmark.read(project_path)
            original_project = project_path.read_bytes()
            project['board']['design_settings']['rule_severities'] = {'clearance':'ignore'}
            benchmark.write(project_path,project)
            failed = root/'ignored-rule'
            failed.mkdir()
            self.assertEqual(benchmark.grade(args,failed),1)
            self.assertFalse(benchmark.read(failed/'report.json')['checks']['projectRules'])
            self.assertFalse((failed/'fabrication').exists())
            project_path.write_bytes(original_project)
            # A changed mechanical hole must fail independently of net intent.
            logs = root/'mechanical'
            logs.mkdir()
            cli = benchmark.CLI(args.pcb,logs)
            hole = next(h for h in state['mechanical'].values() if h['kind']=='hole')
            cli.edit(board,[dict(op='updateHole',id=hole['id'],diameter='3mm')])
            cli.call('save','--revision',cli.call('inspect',board=board)['revision'],board=board)
            failed = root/'hole'
            failed.mkdir()
            self.assertEqual(benchmark.grade(args,failed),1)
            self.assertFalse(benchmark.read(failed/'report.json')['checks']['mountingHoles'])
            self.assertFalse((failed/'fabrication').exists())
            staged = root/'staged'
            staged.mkdir()
            self.assertEqual(benchmark.prepare(args,staged),0)
            prepared = benchmark.read(staged/'prepared.json')
            self.assertFalse(prepared['requiresLogin'])
            self.assertFalse(prepared['launchesModelClient'])
            work = Path(prepared['workspace'])
            for secret in ['intent.json','routes.json','layout.json','build.py']:
                self.assertFalse(list(work.rglob(secret)),secret)
            self.assertTrue((work/'runtime/skills/pcb-cli/SKILL.md').is_file())


if __name__ == '__main__':
    unittest.main()
