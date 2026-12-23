import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A note as one self-contained web page, for sharing by link: its words,
/// pictures (inside the page), checkboxes and sub-notes, readable in light and
/// dark, with nothing that points back into Emerson.
enum WebPage {
    /// The most picture data a page takes in (before it is written into the page,
    /// which adds a third), so a page stays a reasonable size.
    static let pictureBudget = 3_500_000

    struct Picture {
        var mime: String
        var data: Data
    }

    // MARK: A note

    /// The page for a note. `picture` reads a picture's bytes (shrunk to a
    /// sensible size by the caller); `subPage` finds a sub-note by its path.
    static func html(_ page: Export.Source, includeSubNotes: Bool, picture: @escaping (Media.Picture) -> Picture?,
                     subPage: ((String) -> Export.Source?)? = nil, serif: Bool = false, theme: Theme = .auto, linksInNewTab: Bool = false) -> String {
        var spent = 0
        let take: (Media.Picture) -> Picture? = { found in
            guard spent < pictureBudget, let p = picture(found) else { return nil }
            spent += p.data.count
            return p
        }
        // A note with sub-notes becomes a page for each, joined by rows and a
        // trail back up, all in the one file.
        if includeSubNotes, let subPage {
            let nodes = Export.tree(page, subPage: subPage)
            if nodes.count > 1 {
                let rows = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, (title: $0.title, preview: $0.preview)) })
                let parents = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.parent) })
                let sections = nodes.map { node -> String in
                    var above: [String] = [], next = node.parent
                    while let id = next {
                        above.insert("<a href=\"#n\(id)\">\(escape(rows[id]?.title ?? ""))</a>", at: 0)
                        next = parents[id] ?? nil
                    }
                    let trail = above.isEmpty ? "" : "<nav class=\"trail\">" + (above + ["<span>\(escape(node.title))</span>"])
                        .joined(separator: "<i>\u{203A}</i>") + "</nav>\n"
                    return "<section class=\"page\" id=\"n\(node.id)\" data-title=\"\(escape(node.title))\" data-depth=\"\(above.count)\">\n" + trail
                        + blocks(node.markdown, title: node.title, picture: take, rows: rows) + "\n</section>"
                }
                return document(title: page.title, content: newTab(sections.joined(separator: "\n"), linksInNewTab) + pageScript + noscript,
                                serif: serif, theme: theme)
            }
        }
        let markdown = Export.markdown(page, pictures: true, subPage: includeSubNotes ? subPage : nil)
        let content = blocks(markdown, title: page.title, picture: take)
        return document(title: page.title, content: newTab(content, linksInNewTab), serif: serif, theme: theme)
    }

    /// Web links open in a new tab if asked (the page's own rows and trail
    /// never carry this mark, so they stay in the page).
    private static func newTab(_ content: String, _ on: Bool) -> String {
        on ? content.replacingOccurrences(of: "rel=\"noopener nofollow\">", with: "target=\"_blank\" rel=\"noopener nofollow\">") : content
    }

    /// Shows the page the address names (`#n3`), the first if none.
    static let pageScript = """
    <script>(function(){var was=null;function show(){var h=location.hash.slice(1)||"n0",s=document.getElementById(h);
    if(!s||!s.classList.contains("page"))s=document.getElementById("n0");
    var d=+s.dataset.depth,way=was===null?"":d<was?"higher":"deeper";was=d;
    document.querySelectorAll(".page").forEach(function(p){p.classList.remove("deeper","higher");p.classList.toggle("on",p===s)});
    if(way)s.classList.add(way);
    document.title=s.dataset.title;window.scrollTo(0,0)}
    window.addEventListener("hashchange",show);show()})();</script>
    """
    /// Clicking a browser's own address copies it, and says so.
    static let copyScript = """
    <script>document.addEventListener("click",function(e){var a=e.target.closest("a.copy");if(!a)return;e.preventDefault();
    var u=a.getAttribute("href"),n=document.getElementById("copied")||document.body.appendChild(document.createElement("div"));n.id="copied";
    function say(t){n.textContent=t;n.className="on";clearTimeout(n.t);n.t=setTimeout(function(){n.className=""},3500)}
    function old(){var f=document.body.appendChild(document.createElement("textarea"));f.value=u;f.select();var ok=document.execCommand("copy");f.remove();
    say(ok?"Address copied. Paste it into the address bar.":u)}
    if(navigator.clipboard)navigator.clipboard.writeText(u).then(function(){say("Address copied. Paste it into the address bar.")},old);else old()});</script>
    """
    /// Without scripts every page shows, one after another.
    static let noscript = "<noscript><style>.page{display:block!important;margin-bottom:3rem}</style></noscript>"

    /// What a viewer sees first: their own device's choice, or light or dark as
    /// the sharer set it. The viewer's button overrides it, and is remembered.
    enum Theme: String, CaseIterable { case auto, light, dark }

    static let serifStack = "ui-serif,\"New York\",Georgia,\"Times New Roman\",serif"

    /// The light/dark button and the script behind it.
    static func toggle(_ theme: Theme) -> String {
        """
        <script>(function(){var d=document.documentElement,k="emerson-theme",s=null;try{s=localStorage.getItem(k)}catch(e){}
        var t=s||"\(theme.rawValue)";if(t!=="auto")d.dataset.theme=t;
        window.addEventListener("DOMContentLoaded",function(){var b=document.getElementById("mode");
        function dark(){return d.dataset.theme?d.dataset.theme==="dark":matchMedia("(prefers-color-scheme:dark)").matches}
        function show(){b.textContent=dark()?"\\u2600":"\\u263E";b.title=dark()?"Light":"Dark"}
        b.onclick=function(){var n=dark()?"light":"dark";d.dataset.theme=n;try{localStorage.setItem(k,n)}catch(e){}show()};show()})})();</script>
        """
    }

    static func document(title: String, content: String, serif: Bool = false, theme: Theme = .auto) -> String {
        """
        <!doctype html>
        <html lang="en"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="robots" content="noindex,nofollow">
        <title>\(escape(title))</title>
        <style>\(style)\(serif ? ":root{--font:\(serifStack)}" : "")</style>\(toggle(theme))</head>
        <body><button id="mode" aria-label="Light or dark"></button><main>
        \(content)\(content.contains("<a class=\"copy\"") ? "\n" + copyScript : "")
        </main></body></html>
        """
    }

    static let style = """
    :root{color-scheme:light dark;--font:-apple-system,BlinkMacSystemFont,"SF Pro Text","Helvetica Neue",Arial,sans-serif;--bg:#fff;--fg:#1c1c1e;--quiet:#75757a;--line:#d8d8dc;--link:#2563c9;--tint:rgba(61,114,245,.1);--code:rgba(0,0,0,.06)}
    :root[data-theme=light]{color-scheme:light}
    @media (prefers-color-scheme:dark){:root:not([data-theme=light]){--bg:#101014;--fg:#e4e4e6;--quiet:#8a8a92;--line:#34343a;--link:#6fa3ff;--tint:rgba(91,155,255,.14);--code:rgba(255,255,255,.08)}}
    :root[data-theme=dark]{color-scheme:dark;--bg:#101014;--fg:#e4e4e6;--quiet:#8a8a92;--line:#34343a;--link:#6fa3ff;--tint:rgba(91,155,255,.14);--code:rgba(255,255,255,.08)}
    #mode{position:fixed;top:.7rem;right:.8rem;width:2.2rem;height:2.2rem;border-radius:50%;border:1px solid var(--line);background:var(--bg);color:var(--quiet);font:1.1rem/1 sans-serif;cursor:pointer;padding:0}
    html{background:var(--bg)}
    body{margin:0;font:18px/1.55 var(--font);color:var(--fg);-webkit-text-size-adjust:100%}
    main{max-width:42rem;margin:0 auto;padding:calc(2.5rem + 50px) 1.4rem 5rem;overflow-x:clip}
    h1{font-size:1.9rem;line-height:1.2;margin:0 0 1.4rem;letter-spacing:-.01em}
    h2{font-size:1.45rem;margin:2.2rem 0 .6rem}h3{font-size:1.2rem;margin:1.8rem 0 .5rem}h4{font-size:1.05rem;margin:1.5rem 0 .4rem}
    p{margin:.8rem 0}a{color:var(--link)}
    ul,ol{padding-left:1.5rem;margin:.6rem 0}li{margin:.25rem 0}
    ul.tasks{list-style:none;padding-left:.2rem}ul.tasks ul.tasks{padding-left:1.6rem}
    li.task{display:flex;gap:.6rem;align-items:baseline}li.task input{margin:0;transform:translateY(.1rem)}
    li.done>span{color:var(--quiet);text-decoration:line-through}
    blockquote{margin:1rem 0;padding:.1rem 0 .1rem 1rem;border-left:3px solid var(--link)}
    .callout{margin:1rem 0;padding:.6rem 1rem;border-radius:12px;background:var(--tint)}.callout>:first-child{margin-top:.2rem}.callout>:last-child{margin-bottom:.2rem}
    hr{border:0;border-top:1px solid var(--line);margin:2rem 0}
    code{font:.88em ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--code);padding:.1em .3em;border-radius:4px}
    pre{background:var(--code);padding:.8rem 1rem;border-radius:10px;overflow:auto}pre code{background:none;padding:0}
    img{max-width:100%;height:auto;border-radius:8px;display:block;margin:1rem 0}
    .video{position:relative;aspect-ratio:16/9;margin:1.2rem 0}.video iframe{position:absolute;inset:0;width:100%;height:100%;border:0;border-radius:10px}
    .missing{color:var(--quiet);font-style:italic}
    .page{display:none}.page.on{display:block}
    #copied{position:fixed;left:50%;bottom:1.5rem;transform:translateX(-50%);max-width:90vw;box-sizing:border-box;padding:.6rem 1rem;border-radius:10px;background:var(--fg);color:var(--bg);font-size:.9rem;opacity:0;pointer-events:none;transition:opacity .2s;overflow-wrap:anywhere}#copied.on{opacity:1}
    .trail{margin:0 0 1.1rem;color:var(--quiet);font-size:.9rem}.trail a{color:inherit;text-decoration:none}.trail a:hover{color:var(--link)}
    .trail i{font-style:normal;margin:0 .5rem}.trail span{color:var(--fg)}
    .page.deeper{animation:deeper .28s ease-out}.page.higher{animation:higher .28s ease-out}
    @keyframes deeper{from{opacity:0;transform:translateX(3rem)}}@keyframes higher{from{opacity:0;transform:translateX(-3rem)}}
    @media (prefers-reduced-motion:reduce){.page{animation:none!important}}
    .row{display:flex;gap:1rem;align-items:center;padding:.5rem .6rem;margin:.1rem -.6rem;border-radius:10px;text-decoration:none;color:var(--fg)}.row:hover{background:var(--tint)}
    .thumb{flex:none;width:28px;height:36px;border-radius:4px;background:var(--code);background-image:linear-gradient(var(--quiet),var(--quiet)),linear-gradient(var(--line),var(--line)),linear-gradient(var(--line),var(--line));background-size:14px 2px,20px 2px,16px 2px;background-position:4px 8px,4px 15px,4px 20px;background-repeat:no-repeat}
    .rtext{min-width:0}.rtitle{display:block;font-weight:600;line-height:1.3}.rprev{display:block;color:var(--quiet);font-size:.85rem;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    footer{margin-top:3rem;color:var(--quiet);font-size:.8rem}
    """

    // MARK: Blocks

    typealias Rows = [Int: (title: String, preview: String)]

    static func blocks(_ markdown: String, title: String, picture: (Media.Picture) -> Picture?, rows: Rows = [:]) -> String {
        var out: [String] = []
        var parsed = CraftMarkdown.parse(markdown)
        // The page's own title is the first heading Export writes.
        if case .heading(1, _)? = parsed.first { parsed.removeFirst() }
        out.append("<h1>\(inline(title))</h1>")
        let numbers = CraftMarkdown.numbering(for: parsed)
        var list: [(tag: String, level: Int)] = []
        func closeAll() {
            while let last = list.popLast() { out.append("</li></\(tagName(last.tag))>") }
        }
        for (i, block) in parsed.enumerated() {
            var item: (tag: String, level: Int, html: String, cls: String)?
            switch block {
            case .bullet(let l, let t), .toggle(let l, let t): item = ("ul", l, inline(t), "")
            case .numbered(let l, let t): item = ("ol", l, inline(t), "")
            case .task(let l, let done, let t):
                item = ("ul class=\"tasks\"", l, "<input type=\"checkbox\" disabled\(done ? " checked" : "")><span>\(inline(t))</span>",
                        done ? "task done" : "task")
            default: break
            }
            _ = numbers[i]
            guard let item else {
                closeAll()
                out.append(blockHTML(block, picture: picture, rows: rows))
                continue
            }
            while let last = list.last, last.level > item.level {
                out.append("</li></\(tagName(last.tag))>")
                list.removeLast()
            }
            if list.last == nil || list.last!.level < item.level {
                out.append("<\(item.tag)>")
                list.append((item.tag, item.level))
            } else if list.last!.tag != item.tag {
                out.append("</li></\(tagName(list.last!.tag))><\(item.tag)>")
                list[list.count - 1].tag = item.tag
            } else {
                out.append("</li>")
            }
            out.append("<li\(item.cls.isEmpty ? "" : " class=\"\(item.cls)\"")>\(item.html)")
        }
        closeAll()
        return out.joined(separator: "\n")
    }

    private static func tagName(_ tag: String) -> String { String(tag.split(separator: " ").first ?? "ul") }

    private static func blockHTML(_ block: CraftMarkdown.Block, picture: (Media.Picture) -> Picture?, rows: Rows = [:]) -> String {
        switch block {
        case .heading(let level, let t):
            let h = min(max(level, 2), 4)
            return "<h\(h)>\(inline(t))</h\(h)>"
        case .paragraph(let t): return paragraph(t, picture: picture, rows: rows)
        case .quote(let t): return "<blockquote>\(t.components(separatedBy: "\n").map { "<p>\(inline($0))</p>" }.joined())</blockquote>"
        case .callout(_, let t):
            let inner = CraftMarkdown.inside(callout: t)
            return "<div class=\"callout\">" + blocks(inner, picture: picture, rows: rows) + "</div>"
        case .divider: return "<hr>"
        case .code(let c): return "<pre><code>\(escape(c))</code></pre>"
        default: return ""
        }
    }

    /// Callout contents: the same blocks, without a title.
    private static func blocks(_ inner: [CraftMarkdown.Block], picture: (Media.Picture) -> Picture?, rows: Rows = [:]) -> String {
        inner.map { blockHTML($0, picture: picture, rows: rows) }.joined(separator: "\n")
    }

    private static func paragraph(_ text: String, picture: (Media.Picture) -> Picture?, rows: Rows = [:]) -> String {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A sub-note's row: a link to its page in this same file.
        if line.hasPrefix("@@sub:"), line.hasSuffix("@@"), let id = Int(line.dropFirst(6).dropLast(2)), let row = rows[id] {
            return "<a class=\"row\" href=\"#n\(id)\"><span class=\"thumb\" aria-hidden=\"true\"></span><span class=\"rtext\"><span class=\"rtitle\">\(escape(row.title))</span>"
                + (row.preview.isEmpty ? "" : "<span class=\"rprev\">\(escape(row.preview))</span>") + "</span></a>"
        }
        if line.hasPrefix("!["), let close = line.range(of: "](file://"), line.hasSuffix(")") {
            let name = String(line[line.index(line.startIndex, offsetBy: 2)..<close.lowerBound])
                .replacingOccurrences(of: "\\]", with: "]")
            let address = String(line[close.lowerBound...].dropFirst(2).dropLast())
            if let url = URL(string: address), url.isFileURL,
               let found = picture(Media.Picture(name: name, url: url, linked: true)) {
                return "<img alt=\"\(escape(name))\" src=\"data:\(found.mime);base64,\(found.data.base64EncodedString())\">"
            }
            return "<p class=\"missing\">[Picture: \(escape(name))]</p>"
        }
        if !line.contains(" "), let url = URL(string: line), let video = Media.video(at: url) {
            let start = video.start > 0 ? "?start=\(video.start)" : ""
            return "<div class=\"video\"><iframe src=\"https://www.youtube-nocookie.com/embed/\(video.id)\(start)\" allowfullscreen loading=\"lazy\"></iframe></div>"
        }
        return "<p>" + text.components(separatedBy: "\n").map(inline).joined(separator: "<br>") + "</p>"
    }

    // MARK: Words

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Bold, italic, strike, code and web links; the rest is plain.
    static func inline(_ raw: String) -> String {
        // Code first, so what is inside it stays as written.
        var pieces: [String] = []
        var rest = Substring(raw)
        while let open = rest.firstIndex(of: "`"), let close = rest[rest.index(after: open)...].firstIndex(of: "`") {
            pieces.append(words(String(rest[..<open])))
            pieces.append("<code>\(escape(String(rest[rest.index(after: open)..<close])))</code>")
            rest = rest[rest.index(after: close)...]
        }
        pieces.append(words(String(rest)))
        return pieces.joined()
    }

    private static func words(_ raw: String) -> String {
        var s = escape(raw.replacingOccurrences(of: #"[ \t]*<!--.*?-->"#, with: "", options: .regularExpression))
        func swap(_ pattern: String, _ template: String) {
            s = s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        // A browser won't follow a page into its own screens or extensions, so
        // those copy their address instead (see `copyScript`).
        swap(#"\[((?:\\.|[^\]\\\n])*)\]\(((?i:chrome|chrome-extension|edge|brave|about):[^)\s]*)\)"#, "<a class=\"copy\" href=\"$2\">$1</a>")
        swap(#"\[((?:\\.|[^\]\\\n])*)\]\(("# + Export.outside + #"[^)\s]*)\)"#, "<a href=\"$2\" rel=\"noopener nofollow\">$1</a>")
        swap(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#, "<strong>$2</strong>")
        swap(#"~~(?=\S)(.+?)(?<=\S)~~"#, "<s>$1</s>")
        swap(#"(?<![\*\w\\])\*(?=[^\s\*])(.+?)(?<=[^\s\*\\])\*(?![\*\w])"#, "<em>$1</em>")
        swap(#"(?<![\w\\])_(?=[^\s_])(.+?)(?<=[^\s_\\])_(?!\w)"#, "<em>$1</em>")
        swap(#"\\([\[\]*_`~])"#, "$1")
        return s
    }

    // MARK: Pictures

    /// A picture shrunk to fit a web page: no more than 1600 points across,
    /// as a JPEG (or kept as it is if it is small, or a PNG or GIF).
    static func picture(_ found: Media.Picture) -> WebPage.Picture? {
        guard found.url.isFileURL, let source = CGImageSourceCreateWithURL(found.url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1600]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return nil }
        return WebPage.Picture(mime: "image/jpeg", data: out as Data)
    }
}
