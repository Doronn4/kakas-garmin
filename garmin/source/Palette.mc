// The card colours, in two versions: the build keeps one (monkey.jungle's excludeAnnotations).
// The older Forerunners show 64 colours (each channel 00, 55, AA or FF), where the dark greys
// of the full set would all be black. SMOOTH: draw shapes with smooth edges, which takes more
// shades than those have. DIM: what is over; TRACK: the empty part of a progress bar.
(:fullcolor)
module Palette {
    const SMOOTH = true;
    const CARD = 0x1C1C1C;
    const CARD_NOW = 0x10301C;
    const CARD_FOCUS = 0x173452;
    const DIM = 0x8A8A8A;
    const TRACK = 0x2C5A3C;
}

(:fewcolor)
module Palette {
    const SMOOTH = false;
    const CARD = 0x555555;
    const CARD_NOW = 0x005500;
    const CARD_FOCUS = 0x0055AA;
    const DIM = 0xAAAAAA;
    const TRACK = 0x000000;
}
