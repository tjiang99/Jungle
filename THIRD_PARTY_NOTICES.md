# Third-Party Notices

Jungle (Research Library) bundles the following open-source components inside `ResearchLibrary/Render.bundle/` for strictly offline Markdown and mathematical abstract rendering. No remote CDN or third-party runtime framework is required.

---

## 1. KaTeX (v0.16.22)

- **Project:** <https://katex.org> / <https://github.com/KaTeX/KaTeX>
- **Bundled files:** `katex.min.js`, `katex.min.css`, `LICENSE-KaTeX.txt`
- **License:** MIT License

```text
The MIT License (MIT)

Copyright (c) 2013-2020 Khan Academy and other contributors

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

### KaTeX Web Fonts (`Render.bundle/fonts/*.woff2`)

- **Bundled files:** `KaTeX_AMS-Regular.woff2`, `KaTeX_Caligraphic-{Bold,Regular}.woff2`, `KaTeX_Fraktur-{Bold,Regular}.woff2`, `KaTeX_Main-{Bold,BoldItalic,Italic,Regular}.woff2`, `KaTeX_Math-{BoldItalic,Italic}.woff2`, `KaTeX_SansSerif-{Bold,Italic,Regular}.woff2`, `KaTeX_Script-Regular.woff2`, `KaTeX_Size{1,2,3,4}-Regular.woff2`, `KaTeX_Typewriter-Regular.woff2`
- **License & Attribution:** Distributed as part of KaTeX under the **MIT License** (derived from Donald Knuth's Computer Modern / AMS / Bakoma / MathJax TeX fonts, which are distributed under permissive / **SIL Open Font License 1.1** compatible terms; see upstream `KaTeX/KaTeX` `LICENSE` and `submodules/katex-fonts`). No font names have been modified or reserved font names reused for unrelated fonts.

---

## 2. markdown-it (v14.1.1)

- **Project:** <https://github.com/markdown-it/markdown-it>
- **Bundled files:** `markdown-it.min.js`, `LICENSE-markdown-it.txt`
- **License:** MIT License

```text
Copyright (c) 2014 Vitaly Puzrin, Alex Kocharin.

Permission is hereby granted, free of charge, to any person
obtaining a copy of this software and associated documentation
files (the "Software"), to deal in the Software without
restriction, including without limitation the rights to use,
copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the
Software is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES
OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT
HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR
OTHER DEALINGS IN THE SOFTWARE.
```

---

## 3. Apple System Frameworks & Libraries

Jungle links only against standard macOS system libraries provided by Apple (`SwiftUI`, `AppKit`, `Foundation`, `PDFKit`, `Vision`, `CryptoKit`, `NaturalLanguage`, `WebKit`, `UniformTypeIdentifiers`, and system `libsqlite3`).
