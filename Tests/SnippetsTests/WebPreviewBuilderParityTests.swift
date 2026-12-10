import JavaScriptCore
import XCTest
@testable import Snippets

/// The share page previews snippets with `site/preview-builder.js`, a
/// JavaScript port of `WebPreviewHTMLBuilder`. This runs the port in
/// JavaScriptCore against the Swift builder over a corpus of snippets and
/// requires byte-identical documents, so a change to either side that isn't
/// made to the other fails here.
final class WebPreviewBuilderParityTests: XCTestCase {
    private static let builderURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("site/preview-builder.js")

    private let runtime = WebPreviewHTMLBuilder.PreviewRuntime(
        react: "/*REACT*/", reactDOM: "/*REACT-DOM*/", babel: "/*BABEL*/", tailwind: "/*TAILWIND*/",
        bootstrapCSS: "@charset \"UTF-8\";/*BOOTSTRAP-CSS*/</style>", bootstrapJS: "/*BOOTSTRAP-JS*/"
    )
    private let appearances = [
        WebPreviewHTMLBuilder.Appearance(isDark: true, backgroundHex: "#0E1014", textHex: "#E6E8EC"),
        WebPreviewHTMLBuilder.Appearance(isDark: false, backgroundHex: "#FFFFFF", textHex: "#24292F"),
    ]

    private var context: JSContext!
    private var jsDocument: JSValue!

    override func setUpWithError() throws {
        // The sandboxed App Store host can't read the repository; the main
        // configuration runs the same builder.
        try XCTSkipUnless(FileManager.default.isReadableFile(atPath: Self.builderURL.path),
                          "site/preview-builder.js isn't readable from this host")
        context = JSContext()
        var thrown: String?
        context.exceptionHandler = { _, exception in thrown = exception?.toString() }
        context.evaluateScript(try String(contentsOf: Self.builderURL, encoding: .utf8))
        XCTAssertNil(thrown)
        jsDocument = context.objectForKeyedSubscript("SnippetPreview").forProperty("document")
        XCTAssertFalse(jsDocument.isUndefined)
    }

    private struct Case {
        let name: String
        let flavor: WebPreviewFlavor
        let sources: [LinkedSource]
        var allowsCDN = false
    }

    private static func flavorName(_ flavor: WebPreviewFlavor) -> String {
        switch flavor {
        case .html: "html"
        case .css: "css"
        case .javascript: "javascript"
        case .typescript: "typescript"
        case .react: "react"
        case .glsl: "glsl"
        }
    }

    private func source(_ language: SupportedLanguage, _ code: String, _ title: String = "") -> LinkedSource {
        LinkedSource(language: language, code: code, title: title)
    }

    private var corpus: [Case] {
        [
            // HTML
            Case(name: "html fragment", flavor: .html, sources: [source(.html, "<button class=\"glass\">Hi</button>\n<style>.glass{padding:12px}</style>")]),
            Case(name: "html full document", flavor: .html, sources: [source(.html, "<!DOCTYPE html>\n<HTML lang=\"en\"><Head><title>x</title></Head><body><p>hi</p></body></HTML>")]),
            Case(name: "html full document, extras", flavor: .html, sources: [
                source(.css, "p { color: red; } </style><script>alert(1)</script>"),
                source(.html, "<nav>top</nav>"),
                source(.javascript, "console.log('helper')"),
                source(.html, "<html><head></head><body class=\"x\"><p>hi</p></body></html>"),
            ]),
            Case(name: "html with TS helper", flavor: .html, sources: [source(.typescript, "const n: number = 2; console.log(n)"), source(.html, "<div id=app></div>")]),
            Case(name: "html bootstrap", flavor: .html, sources: [source(.html, "<button class=\"btn btn-primary\" data-bs-toggle=\"modal\">Open</button>")]),
            Case(name: "html bootstrap full doc", flavor: .html, sources: [source(.html, "<html><head><link href=\"https://cdn.jsdelivr.net/npm/bootstrap@5/dist/css/bootstrap.min.css\"></head><body><div class=\"d-flex\">x</div></body></html>")]),
            Case(name: "html no head no body", flavor: .html, sources: [source(.css, "b{}"), source(.html, "<!-- <html> --><p>x</p>")]),
            Case(name: "html with JSX-looking helper", flavor: .html, sources: [source(.html, "import X from './x'\n<Thing a={1} />"), source(.html, "<p>entry</p>")]),
            // CSS
            Case(name: "css plain", flavor: .css, sources: [source(.css, ".demo button { background: hotpink; }")]),
            Case(name: "css with markup", flavor: .css, sources: [source(.css, "<div class=\"x\">hi</div>\n<style>.x{color:red}</style>")]),
            Case(name: "css markup in string", flavor: .css, sources: [source(.css, ".a::before { content: \"<b>\"; } /* <div> */")]),
            Case(name: "css synthesized nesting", flavor: .css, sources: [source(.css, ".card { padding: 1rem }\n.card .title, .card > .badge { font-size: 2rem }\n.card .btn-primary:hover { color: red }\n.title { color: blue }\nul.menu li a.nav-link:not(.x) { color: red }")]),
            Case(name: "css synthesized siblings and void", flavor: .css, sources: [source(.css, ".toggle input[type=checkbox]:checked + .slider::before { left: 1px }\n.toggle input ~ .knob {}\nimg.avatar .x {}")]),
            Case(name: "css synthesized BEM and keyframes", flavor: .css, sources: [source(.css, "@keyframes spin { from { transform: rotate(0) } 50% { opacity: .5 } to { transform: rotate(1turn) } }\r\n.cursor-grid { position: relative; }\r\n.cursor-grid__canvas { display: block; }\n@media (max-width: 600px) { .loader, h2.section-title { animation: spin 1s } }")]),
            Case(name: "css element-only keeps demo", flavor: .css, sources: [source(.css, "h1, p { margin: 0 } :root { --x: 1 }")]),
            Case(name: "css with connected markup", flavor: .css, sources: [source(.html, "<div class=card>c</div>"), source(.css, ".base{}"), source(.css, ".card{border:1px solid}")]),
            // JavaScript / TypeScript
            Case(name: "js", flavor: .javascript, sources: [source(.javascript, "const xs = [1,2,3].map(x => x * 2);\nconsole.log(xs, '</script>', \"tab\\there\");")]),
            Case(name: "js modules", flavor: .javascript, sources: [
                source(.javascript, "export function add(a, b) { return a + b }\nexport default class Thing {}", "math.js"),
                source(.javascript, "import { add } from './math.js';\nimport Thing from \"./math.js\"\nexport { add };\nconsole.log(add(1, 2))"),
            ]),
            Case(name: "ts", flavor: .typescript, sources: [source(.typescript, "interface P { x: number }\nconst p: P = { x: 1 };\nconsole.log(p)")]),
            Case(name: "js with TS helper and CSS and markup", flavor: .javascript, sources: [
                source(.css, "body{margin:0}"), source(.html, "<canvas id=c></canvas>"),
                source(.typescript, "export const k: number = 3"), source(.javascript, "console.log(k)"),
            ]),
            Case(name: "js unicode and controls", flavor: .javascript, sources: [source(.javascript, "console.log('héllo 🌍 \u{1}\u{7f} \u{2028} – “quotes”')")]),
            // React
            Case(name: "react counter", flavor: .react, sources: [source(.react, "import { useState } from 'react';\nexport default function Counter() {\n  const [n, setN] = useState(0);\n  return <button onClick={() => setN(n + 1)}>{n}</button>;\n}")]),
            Case(name: "react anonymous default", flavor: .react, sources: [source(.react, "export default () => <p>hi</p>")]),
            Case(name: "react App", flavor: .react, sources: [source(.react, "function Helper() { return null }\nfunction App() { return <Helper/> }")]),
            Case(name: "react last capitalized", flavor: .react, sources: [source(.react, "const Foo = () => <i/>;\nconst Bar = () => <b/>;")]),
            Case(name: "react aliases and own hooks", flavor: .react, sources: [source(.react, "import R, { useState as useS, useEffect } from \"react\";\nimport * as RD from 'react-dom';\nimport { createRoot } from 'react-dom/client';\nconst useEffect = 1;\nfunction useState() {}\nexport default function A() { return null }")]),
            Case(name: "react npm blocked", flavor: .react, sources: [source(.react, "import { motion } from 'framer-motion';\nimport * as THREE from \"three\";\nimport gsap, { Power2 as P } from 'gsap';\nexport default function A() { return <motion.div/> }")]),
            Case(name: "react npm allowed", flavor: .react, sources: [source(.react, "import { motion } from 'framer-motion';\nimport * as THREE from \"three\";\nimport gsap, { Power2 as P } from 'gsap';\nimport 'side-effect';\nexport default function A() { return <motion.div/> }")], allowsCDN: true),
            Case(name: "react usage helper", flavor: .react, sources: [
                source(.html, "import CursorGrid from './CursorGrid';\n\n<div style={{height: 600}}>\n  <CursorGrid cellSize={70} label=\"a > b\" />\n</div>\n// second preset\n<CursorGrid cellSize={10} />;"),
                source(.react, "export default function CursorGrid({ cellSize = 40 }) { return <div>{cellSize}</div> }"),
            ]),
            Case(name: "react self-closing usage", flavor: .react, sources: [
                source(.react, "<Orb hue={0} />;;"),
                source(.react, "export default class Orb extends React.Component { render() { return null } }"),
            ]),
            Case(name: "react script helper", flavor: .react, sources: [
                source(.typescript, "export const colors: string[] = ['red'];\nexport default function util() {}"),
                source(.css, ".x{}"), source(.html, "<header>h</header>"),
                source(.react, "export default async function Page() { return <p>{colors[0]}</p> }"),
            ]),
            Case(name: "react bootstrap", flavor: .react, sources: [source(.react, "export default () => <div className=\"card-body\">x</div>")]),
            // GLSL
            Case(name: "glsl shadertoy", flavor: .glsl, sources: [source(.glsl, "uniform float speed; // = 1.5\nuniform int steps; // = 4\nuniform bool on; // = true\nuniform vec3 tint; // = #ff8800\nuniform vec4 glow;\nuniform float iTime;\nuniform float bad; // = abc\nvoid mainImage(out vec4 c, in vec2 p) { c = vec4(p / iResolution.xy, 0.5, 1.0); }")]),
            Case(name: "glsl full shader", flavor: .glsl, sources: [source(.glsl, "#version 300 es\nprecision highp float;\nout vec4 o;\nvoid main() { o = vec4(1); }\n// void mainImage(")]),
            Case(name: "glsl with vertex", flavor: .glsl, sources: [
                source(.glsl, "in vec2 position;\nvoid main() { gl_Position = vec4(position, 0.0, 1.0); }", "quad.vert"),
                source(.glsl, "float hash(float x) { return fract(sin(x)); }", "noise.glsl"),
                source(.glsl, "void mainImage(out vec4 c, in vec2 p) { c = vec4(hash(p.x)); }"),
            ]),
            Case(name: "glsl only vertex", flavor: .glsl, sources: [source(.glsl, "void main() { gl_Position = vec4(0); }")]),
            Case(name: "glsl uniform defaults", flavor: .glsl, sources: [source(.glsl, "uniform float a; // = 2\nuniform float b; // = .25\nuniform float c; // = 1e-7\nuniform float d; // = 3.\nuniform int e; // = 1.5\nvoid main(){}")]),
            // Multi-file WebGL2
            Case(name: "webgl js imports", flavor: .javascript, sources: [
                source(.glsl, "in vec2 p; void main() { gl_Position = vec4(p, 0, 1); }", "quad.vert"),
                source(.glsl, "precision highp float; out vec4 o; void main() { o = vec4(1); }", "Blur Pass.frag"),
                source(.javascript, "import vs from './quad.vert?raw';\nimport fs from \"./Blur Pass.frag\";\nconst gl = document.createElement('canvas').getContext('webgl2');\nfetch('quad.vert').then(r => r.text()).then(console.log);"),
            ]),
            Case(name: "webgl ts", flavor: .typescript, sources: [
                source(.glsl, "void main() { gl_Position = vec4(0); }", "a.vs"),
                source(.typescript, "import shader from './a.vs';\nconst s: string = shader;"),
            ]),
            Case(name: "webgl html", flavor: .html, sources: [
                source(.glsl, "void main() { gl_Position = vec4(0); }", "vertex"),
                source(.html, "<html><HEAD lang=x><title>t</title></HEAD><body><script>const v = document.getElementById('vertex-shader').textContent;</script></body></html>"),
            ]),
            Case(name: "webgl html fragment", flavor: .html, sources: [
                source(.glsl, "out vec4 o; void main() { o = vec4(1); }", "fs"),
                source(.html, "<canvas></canvas>"),
            ]),
            Case(name: "webgl react", flavor: .react, sources: [
                source(.glsl, "void main() { gl_Position = vec4(0); }", "q.vert"),
                source(.react, "import v from './q.vert';\nexport default function Canvas() { return <canvas data-v={v.length} /> }"),
            ]),
            Case(name: "react shader import, no connection", flavor: .react, sources: [
                source(.react, "import v from './missing.frag';\nexport default function C() { return null }"),
            ]),
            // Edge
            Case(name: "empty", flavor: .html, sources: []),
            Case(name: "unknown helper language", flavor: .javascript, sources: [source(.python, "print(1)"), source(.javascript, "1")]),
        ]
    }

    func test_javaScriptPort_buildsTheSameDocumentsAsTheSwiftBuilder() throws {
        for testCase in corpus {
            for appearance in appearances {
                let policy = WebPreviewHTMLBuilder.Policy(allowsCDNModules: testCase.allowsCDN)
                let expected = WebPreviewHTMLBuilder.document(
                    linked: testCase.sources, entryFlavor: testCase.flavor,
                    appearance: appearance, runtime: runtime, policy: policy
                )
                let linked = testCase.sources.map {
                    ["language": $0.language.rawValue, "code": $0.code, "title": $0.title]
                }
                let actual = jsDocument.call(withArguments: [
                    linked, Self.flavorName(testCase.flavor),
                    ["isDark": appearance.isDark, "backgroundHex": appearance.backgroundHex, "textHex": appearance.textHex],
                    ["react": runtime.react, "reactDOM": runtime.reactDOM, "babel": runtime.babel,
                     "tailwind": runtime.tailwind, "bootstrapCSS": runtime.bootstrapCSS, "bootstrapJS": runtime.bootstrapJS],
                    ["allowsCDNModules": testCase.allowsCDN],
                ])?.toString()
                XCTAssertNil(context.exception, "\(testCase.name): \(context.exception?.toString() ?? "")")
                context.exception = nil
                if actual != expected {
                    XCTFail("\(testCase.name) (\(appearance.isDark ? "dark" : "light")) differs at: \(firstDifference(expected, actual ?? ""))")
                }
            }
        }
    }

    func test_flavorsAndConnections_matchTheApp() throws {
        let preview = context.objectForKeyedSubscript("SnippetPreview")!
        for language in SupportedLanguage.allCases {
            let js = preview.forProperty("flavorFor").call(withArguments: [language.rawValue])
            let expected: String?
            if case .web(let flavor) = language.previewKind { expected = Self.flavorName(flavor) } else { expected = nil }
            XCTAssertEqual(js?.isNull == true ? nil : js?.toString(), expected, language.rawValue)
            for entry in SupportedLanguage.allCases where entry != .swift && entry != .metal {
                XCTAssertEqual(
                    preview.forProperty("canContribute").call(withArguments: [language.rawValue, entry.rawValue])?.toBool(),
                    SnippetLinker.canContribute(language, toEntry: entry),
                    "\(language.rawValue) → \(entry.rawValue)"
                )
            }
        }
        // Stored languages vary in case and whitespace.
        XCTAssertEqual(preview.forProperty("flavorFor").call(withArguments: [" glsl "])?.toString(), "glsl")
    }

    private func firstDifference(_ a: String, _ b: String) -> String {
        let a = Array(a), b = Array(b)
        var i = 0
        while i < min(a.count, b.count), a[i] == b[i] { i += 1 }
        func around(_ s: [Character]) -> String {
            String(s[max(0, i - 60)..<min(s.count, i + 60)]).debugDescription
        }
        return "offset \(i)\n  swift: \(around(a))\n  js:    \(around(b))"
    }
}
