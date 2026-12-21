# Embedded rendering fonts

These unmodified font outlines come from the Godot checkout's
`thirdparty/fonts/Inter_Regular.woff2` and `DroidSansJapanese.woff2`.
The containers were converted to SFNT/TTF for Go's font reader using FontTools
(`TTFont(..., recalcTimestamp=False); font.flavor=None; font.save(...)`).
FontTools/Brotli are development tools, not runtime dependencies.
Keep the original font names and glyphs. Notices are in `pcb/licenses/font-Inter.txt`
and `font-DroidSans.txt`; these fonts are not relicensed under the application's MIT.
Unsupported characters are reported in render metadata rather than silently lost.
