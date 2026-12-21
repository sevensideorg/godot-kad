"""Independent KiCad checks of authored SMD openings and slotted holes."""
import sys
from pathlib import Path
import pcbnew
path = Path(sys.argv[1])
fp = pcbnew.FootprintLoad(str(path.parent), path.stem)
assert fp.GetLayer() == pcbnew.F_Cu  # Library geometry stays canonical.
pads = {p.GetNumber(): p for p in fp.Pads()}
p = pads['1']
assert p.GetShape() == pcbnew.PAD_SHAPE_ROUNDRECT
assert (p.GetSize().x, p.GetSize().y) == (1200000, 1800000)
assert abs(p.GetOrientationDegrees() - 90) < 1e-9
assert abs(p.GetRoundRectRadiusRatio() - .25) < 1e-9
assert p.GetLocalSolderMaskMargin() == 40000
assert p.GetLocalSolderPasteMargin() == -20000
assert abs(p.GetLocalSolderPasteMarginRatio() + .1) < 1e-9
assert p.GetLayerSet().Contains(pcbnew.F_Paste)
assert not p.GetLayerSet().Contains(pcbnew.B_Paste)
p = pads['3']
assert (p.GetDrillSize().x, p.GetDrillSize().y) == (800000, 1600000)
assert p.GetDrillShape() == pcbnew.PAD_DRILL_SHAPE_OBLONG
p = pads['']
assert p.GetAttribute() == pcbnew.PAD_ATTRIB_NPTH
assert (p.GetDrillSize().x, p.GetDrillSize().y) == (1400000, 800000)
print('KiCad SMD mask/paste, rotation, roundrect and slot oracle: PASS')
