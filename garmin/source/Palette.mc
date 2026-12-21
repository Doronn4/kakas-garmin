// The card colours, in two versions: the build keeps one (monkey.jungle's excludeAnnotations).
// The older Forerunners show 64 colours (each channel 00, 55, AA or FF), where the dark greys
// of the full set would all be black.
(:fullcolor)
module Palette {
    const CARD = 0x1C1C1C;
    const CARD_NOW = 0x10301C;
    const CARD_FOCUS = 0x173452;
    const CHIP = 0x333333;
}

(:fewcolor)
module Palette {
    const CARD = 0x555555;
    const CARD_NOW = 0x005500;
    const CARD_FOCUS = 0x0055AA;
    const CHIP = 0x000000;
}
