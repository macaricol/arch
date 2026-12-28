"""What the drawing tools share: the character cells of the logo and Tux.

A cell is 2 x 4 pixels, its pattern the bits of the filled ones (bit 0
top-left, bit 1 top-right, then row by row). Empty, full and half ones are
characters every console font has (BLOCKS); any other pattern is the
private-use character PUA + its bits, which artwork/make-console-fonts.py
draws into the console fonts. usb/on-boot/fb-logo.py reads them too, by itself, as
it runs from the USB without these files.
"""
PUA = 0xE100
BLOCKS = {0x00: " ", 0xFF: "█", 0x0F: "▀", 0xF0: "▄"}

# The console fonts have room for 71 patterns beside make-console-fonts.py's
# other glyphs (default8x16, the tightest: 82 spare slots, 11 of them taken):
# Tux's own, beyond the logo's (artwork/make-tux.py), and the rest the logo's
# (artwork/make-logo.py).
FONT_PATTERNS = 71
TUX_PATTERNS = 15
LOGO_PATTERNS = FONT_PATTERNS - TUX_PATTERNS


def write(directory, name, lines, colours):
    """A drawing's two files: name.txt and name.colors."""
    (directory / f"{name}.txt").write_text("\n".join(lines) + "\n")
    (directory / f"{name}.colors").write_text("\n".join(colours) + "\n")
