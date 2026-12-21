"""Independent KiCad 9 read-back of the owned two-pin land-pattern fixture."""
import sys
import pcbnew
library, board = sys.argv[1:]
fp = pcbnew.FootprintLoad(str(__import__('pathlib').Path(library).parent), 'keyed-2')
assert fp is not None
pads = list(fp.Pads())
assert len(pads) == 2
for pad in pads:
    assert (pad.GetSize().x, pad.GetSize().y) == (1800000, 2400000)
    assert (pad.GetDrillSize().x, pad.GetDrillSize().y) == (920000, 920000)
    assert pad.GetLocalSolderMaskMargin() == 50000
    assert pad.GetLayerSet().Contains(pcbnew.F_Mask)
    assert pad.GetLayerSet().Contains(pcbnew.B_Mask)
    assert not pad.GetLayerSet().Contains(pcbnew.F_Paste)
    expected = -1270000 if pad.GetNumber() == '1' else 1270000
    assert (pad.GetPosition().x, pad.GetPosition().y) == (expected, 0)
assert any(g.GetShape() == pcbnew.SHAPE_T_CIRCLE for g in fp.GraphicalItems())
read = pcbnew.LoadBoard(board)
part = next(f for f in read.GetFootprints() if f.GetReference() == 'J99')
assert part.GetLayer() == pcbnew.B_Cu
assert part.GetFieldByName('PCBStudio.Part').GetText() == 'keyed-2/1'
print('KiCad footprint dimensions, holes, polarity marker, mask and back mounting: PASS')
