# Ghostty shaders

The repository's [MIT License](../../../LICENSE) does not cover files here
that come from other projects or whose origin is unknown.

The notes below come from comparing these files with public shader
repositories. A match shows that the code is shared, not who wrote it first.

| File | What is known |
| --- | --- |
| `cursor_ripple.glsl` | Same code as `ripple_rectangle_cursor.glsl` in [sahaj-b/cursor-shaders] (MIT), with different constants. |
| `cursor_smear.glsl` | Large parts match `cursor_blaze_tapered.glsl` in [KroneCorylus/ghostty-shader-playground] (MIT). |
| `cursor_glow.glsl` | Origin unknown. |
| `cursor_slash.glsl` | Origin unknown. |
| `crt.glsl` | Origin unknown. |
| `dot_matrix.glsl` | Same code as `tft.glsl` in [hackrdotsh/ghostty-shaders] (no license found), with different values. |
| `dot_matrix_glow.glsl` | Large parts match `glow-rgbsplit-twitchy.glsl` in [hackrdotsh/ghostty-shaders] (no license found) and a [shader by luiscarlospando] (MIT, added a day later). Which one it came from is unknown. |
| `glow.glsl` | Close to `bloom.glsl` in [hackrdotsh/ghostty-shaders] (no license found), which credits [a gist by qwerasd205]. |

[sahaj-b/cursor-shaders]: https://github.com/sahaj-b/cursor-shaders
[KroneCorylus/ghostty-shader-playground]: https://github.com/KroneCorylus/ghostty-shader-playground
[hackrdotsh/ghostty-shaders]: https://github.com/hackrdotsh/ghostty-shaders
[shader by luiscarlospando]: https://github.com/luiscarlospando/crt-shader-with-chromatic-aberration-glow-scanlines-dot-matrix
[a gist by qwerasd205]: https://gist.github.com/qwerasd205/c3da6c610c8ffe17d6d2d3cc7068f17f

## License notice for `cursor_ripple.glsl`

From sahaj-b/cursor-shaders:

```text
MIT License

Copyright (c) 2026 Sahaj Bhatt

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## License notice for `cursor_smear.glsl`

From KroneCorylus/ghostty-shader-playground, for the parts that match it:

```text
MIT License

Copyright (c) 2025 Krone Corylus

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
