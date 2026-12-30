# PDF 100 app design

Screen designs for the PDF 100 iPhone app. The same boards live in Figma:
https://www.figma.com/design/QuAV4XAV5qCVNU8NzyTav6

Open any `b*.html` file in a browser to view a section.

| File | Section |
|---|---|
| `b1.html` | Launch and onboarding |
| `b2.html` | Home and picking a file |
| `b3.html` | Finding a tool |
| `b4.html` | All 100 tools (draft catalog) |
| `b5.html` | Using a tool (the nine screen layouts) |
| `b6.html` | Running and results |
| `b7.html` | Files, settings and system screens |
| `b8.html` | Colors, type, parts and motion |

## Rebuilding

The boards are generated from `src/`. The fonts come from the `@fontsource/inter` package.

```sh
npm install @fontsource/inter
INTER_DIR=node_modules/@fontsource/inter/files node design/src/build.js
```

Add `shots` and a `SHOT_DIR` to also render PNG previews (needs Playwright).
