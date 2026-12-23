// The card colours, in two versions: the build keeps one (monkey.jungle's excludeAnnotations).
// The older Forerunners show 64 colours (each channel 00, 55, AA or FF), where the dark greys
// of the full set would all be black. SMOOTH: draw shapes with smooth edges, which takes more
// shades than those have. DIM: what is over; TRACK: the empty part of a progress bar.
import Toybox.Lang;

(:fullcolor)
module Palette {
    const SMOOTH = true;
    const CARD = 0x1C1C1C;
    const CARD_NOW = 0x10301C;
    const CARD_FOCUS = 0x173452;
    const DIM = 0x8A8A8A;
    const TRACK = 0x2C5A3C;
    const RING = 0x17351F;          // the empty part of a ring, green and blue
    const RING2 = 0x15293F;
    const BLOCK = 0x0F3A20;         // the "now and next" style's blocks: to come, and passed
    const BLOCK_PAST = 0x17582F;
    const BLOCK2 = 0x102E4C;
    const BLOCK2_PAST = 0x1A4A7A;
    const DIAL = 0x222222;          // the day dial with nothing on
    const DIAL_OVER = 0x555555;
    const LINE = 0x2A2A2A;          // the timeline's hour lines

    // A card in a dark shade of `color`: `part` of it, in percent.
    function tint(color as Number, part as Number) as Number {
        return ((color >> 16 & 0xFF) * part / 100 << 16) | ((color >> 8 & 0xFF) * part / 100 << 8) | (color & 0xFF) * part / 100;
    }
}

(:fewcolor)
module Palette {
    const SMOOTH = false;
    const CARD = 0x555555;
    const CARD_NOW = 0x005500;
    const CARD_FOCUS = 0x0055AA;
    const DIM = 0xAAAAAA;
    const TRACK = 0x000000;
    const RING = 0x005500;
    const RING2 = 0x000055;
    const BLOCK = 0x005500;
    const BLOCK_PAST = 0x00AA00;
    const BLOCK2 = 0x000055;
    const BLOCK2_PAST = 0x0055AA;
    const DIAL = 0x000000;
    const DIAL_OVER = 0x555555;
    const LINE = 0x555555;

    function tint(color as Number, part as Number) as Number {
        return part > 40 ? CARD_NOW : (part > 20 ? CARD : 0x000000);
    }
}
