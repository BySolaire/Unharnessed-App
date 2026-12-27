#!/usr/bin/env python3
"""Icones de l'application Rust -> police `assets/Icones.otf`, planche `assets/Marques.png`
et table `src/icones.blood`.

Blood dessine tres bien les lettres : chaque icone d'une seule couleur devient un caractere.
Les logos en couleurs vont dans une planche, reduite a la taille voulue au premier affichage.

Usage : python scripts/icones.py DOSSIER_PERSO      (fonttools, skia-pathops, resvg-py, pillow)
"""
import io, re, sys, xml.etree.ElementTree as ET
from pathlib import Path

import pathops, resvg_py
from fontTools.fontBuilder import FontBuilder
from fontTools.misc.transform import Transform
from fontTools.pens.t2CharStringPen import T2CharStringPen
from fontTools.pens.transformPen import TransformPen
from fontTools.svgLib.path import parse_path
from PIL import Image

EM = 2400
CELL = 96
SRC = Path(sys.argv[1])
OUT = Path(__file__).resolve().parent.parent
SVG = "{http://www.w3.org/2000/svg}"


def moves(text):
    out = Transform()
    for name, args in re.findall(r"(\w+)\(([^)]*)\)", text or ""):
        n = [float(x) for x in re.split(r"[ ,]+", args.strip())]
        if name == "translate":
            out = out.translate(n[0], n[1] if len(n) > 1 else 0)
        elif name == "scale":
            out = out.scale(n[0], n[1] if len(n) > 1 else n[0])
        elif name == "matrix":
            out = out.transform(n)
        else:
            raise ValueError(name)
    return out


def outline(tag, a):
    path = pathops.Path()
    pen = path.getPen()
    num = lambda k, d=0.0: float(a.get(k, d))
    if tag == "path":
        parse_path(a["d"], pen)
    elif tag == "circle":
        r, x, y = num("r"), num("cx"), num("cy")
        parse_path(f"M{x-r} {y}A{r} {r} 0 1 0 {x+r} {y}A{r} {r} 0 1 0 {x-r} {y}Z", pen)
    elif tag == "rect":
        x, y, w, h = num("x"), num("y"), num("width"), num("height")
        r = min(num("rx", a.get("ry", 0)), w / 2, h / 2)
        if r:
            d = (f"M{x+r} {y}H{x+w-r}A{r} {r} 0 0 1 {x+w} {y+r}V{y+h-r}A{r} {r} 0 0 1 {x+w-r} {y+h}"
                 f"H{x+r}A{r} {r} 0 0 1 {x} {y+h-r}V{y+r}A{r} {r} 0 0 1 {x+r} {y}Z")
        else:
            d = f"M{x} {y}H{x+w}V{y+h}H{x}Z"
        parse_path(d, pen)
    else:
        raise ValueError(tag)
    return path


CAP = {"round": pathops.LineCap.ROUND_CAP, "butt": pathops.LineCap.BUTT_CAP, "square": pathops.LineCap.SQUARE_CAP}
JOIN = {"round": pathops.LineJoin.ROUND_JOIN, "miter": pathops.LineJoin.MITER_JOIN, "bevel": pathops.LineJoin.BEVEL_JOIN}


def flat(contour):
    """Un contour en ligne brisee, assez fin pour dire ce qui est dedans."""
    pts = []
    for verb, p in contour:
        if verb in (pathops.PathVerb.MOVE, pathops.PathVerb.LINE):
            pts.append(p[0])
        elif verb == pathops.PathVerb.QUAD:
            a, (b, c) = pts[-1], p
            for i in range(1, 9):
                t = i / 8
                pts.append(tuple((1 - t) ** 2 * a[j] + 2 * t * (1 - t) * b[j] + t * t * c[j] for j in (0, 1)))
        elif verb == pathops.PathVerb.CUBIC:
            a, (b, c, d) = pts[-1], p
            for i in range(1, 9):
                t = i / 8
                pts.append(tuple((1 - t) ** 3 * a[j] + 3 * t * (1 - t) ** 2 * b[j] + 3 * t * t * (1 - t) * c[j] + t ** 3 * d[j] for j in (0, 1)))
        elif verb != pathops.PathVerb.CLOSE:
            raise ValueError(verb)
    return pts


def inside(pt, poly):
    x, y = pt
    found = False
    for (x1, y1), (x2, y2) in zip(poly, poly[1:] + poly[:1]):
        if (y1 > y) != (y2 > y) and x < (x2 - x1) * (y - y1) / (y2 - y1) + x1:
            found = not found
    return found


def within(poly):
    """Un point juste a l'interieur, contre l'arete la plus longue."""
    edges = sorted(zip(poly, poly[1:] + poly[:1]), key=lambda e: -((e[0][0] - e[1][0]) ** 2 + (e[0][1] - e[1][1]) ** 2))
    for (x1, y1), (x2, y2) in edges[:12]:
        n = ((x2 - x1) ** 2 + (y2 - y1) ** 2) ** 0.5
        if not n:
            continue
        for side in (1.0, -1.0):
            pt = ((x1 + x2) / 2 - (y2 - y1) / n * side, (y1 + y2) / 2 + (x2 - x1) / n * side)
            if inside(pt, poly):
                return pt
    return poly[0]


def union(paths):
    """La reunion des dessins. Les contours sont ensuite orientes selon leur profondeur : une police
    remplit d'apres le sens, et `fix_winding` (que `OpBuilder` applique toujours) perd des trous."""
    whole = pathops.Path()
    for p in paths:
        p = pathops.simplify(p, fix_winding=False, keep_starting_points=False)
        whole = pathops.op(whole, p, pathops.PathOp.UNION, fix_winding=False, keep_starting_points=False)
    whole.convertConicsToQuads()
    parts = [c for c in whole.contours if len(flat(c)) > 2]
    polys = [flat(c) for c in parts]
    out = pathops.Path()
    pen = out.getPen()
    for i, c in enumerate(parts):
        pt = within(polys[i])
        deep = sum(inside(pt, q) for j, q in enumerate(polys) if j != i)
        area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(polys[i], polys[i][1:] + polys[i][:1]))
        if (area > 0) != (deep % 2 == 0):
            c.reverse()
        c.draw(pen)
    out.fillType = pathops.FillType.WINDING
    return out


def layers(svg):
    """Le dessin par opacite, ramene a un carre de EM, l'axe vertical vers le haut."""
    root = ET.fromstring(svg)
    box = [float(x) for x in re.split(r"[ ,]+", root.get("viewBox", "0 0 24 24").strip())]
    k = EM / box[2]
    # Comme GPUI : l'echelle vient de la largeur, et le dessin est centre en hauteur.
    place = Transform(k, 0, 0, -k, -box[0] * k, EM / 2 + (box[1] + box[3] / 2) * k)
    found = {}

    def walk(node, attrs, at):
        tag = node.tag.replace(SVG, "")
        if tag in ("title", "defs", "mask"):
            return
        mine = dict(attrs)
        clear = float(node.get("opacity", 1)) * attrs.get("_o", 1.0)
        for key, value in node.attrib.items():
            if key not in ("opacity", "transform", "id", "xmlns"):
                mine[key] = value
        for part in (node.get("style") or "").split(";"):
            if ":" in part:
                key, value = part.split(":", 1)
                mine[key.strip()] = value.strip()
        mine["_o"] = clear
        at = at.transform(moves(node.get("transform")))
        if tag in ("path", "circle", "rect"):
            shape = outline(tag, mine)
            if mine.get("fill", "black") != "none":
                rule = mine.get("fill-rule", "nonzero")
                filled = pathops.Path(shape)
                filled.fillType = pathops.FillType.EVEN_ODD if rule == "evenodd" else pathops.FillType.WINDING
                add(filled, at, clear * float(mine.get("fill-opacity", 1)), True)
            if mine.get("stroke", "none") != "none":
                line = pathops.Path(shape)
                line.stroke(float(mine.get("stroke-width", 1)), CAP[mine.get("stroke-linecap", "butt")],
                            JOIN[mine.get("stroke-linejoin", "miter")], float(mine.get("stroke-miterlimit", 4)))
                add(line, at, clear * float(mine.get("stroke-opacity", 1)))
        for child in node:
            walk(child, mine, at)

    def add(path, at, clear, plain=False):
        whole = pathops.Path()
        path.convertConicsToQuads()
        path.draw(TransformPen(whole.getPen(), place.transform(at)))
        whole.fillType = path.fillType
        # Un remplissage ordinaire se garde tel quel ; un trait se recoupe et doit etre fondu.
        found.setdefault(round(clear, 2), []).append((whole, plain))

    walk(root, {}, Transform())
    out = {}
    for clear, paths in found.items():
        if len(paths) == 1 and paths[0][1] and paths[0][0].fillType == pathops.FillType.WINDING:
            out[clear] = paths[0][0]
            continue
        out[clear] = union([p for p, _ in paths])
    return out


def rust_arms(text, name):
    """Les bras d'une fonction Rust `match id { "a" | "b" => valeur, .. }`."""
    body = text[text.index(f"fn {name}("):]
    body = body[: body.index("\n}\n")]
    body = body[body.index("match"):]
    return [(re.findall(r'"([^"]*)"', keys), value.strip(' {}\n,"'))
            for keys, value in re.findall(r'((?:"[^"]*"[\s|]*)+)=>\s*(\{\s*"[^"]*"\s*\}|\([^)]*(?:\([^)]*\))?\)|[^,\n]+),?', body)]


catalog = (SRC / "src/icons/catalog.rs").read_text()
luni = (SRC / "src/lunicons.rs").read_text()
glyphs, codes, veils = [], {}, {}


def place_icon(name, svg):
    if name in codes:
        return codes[name]
    code = 0xE000 + len(codes)
    codes[name] = code
    parts = layers(svg)
    full = max(parts)
    if full < 0.95:
        # Un dessin d'un seul bloc, tout entier translucide : rien au premier plan.
        full = 1.0
        glyphs.append((code, pathops.Path()))
    else:
        glyphs.append((code, parts.pop(full)))
    if parts:
        # Un seul second plan : au-dela, on garde une opacite moyenne.
        clear = sum(parts) / len(parts)
        glyphs.append((code + 0x800, union(list(parts.values()))))
        veils[code] = clear / full
    return code


# 1. Les icones de l'interface, au repos puis en deux tons.
duo = {}
for key, art, _, tone in re.findall(r'"([^"]+)" = "([^"]+)"( => "([^"]+)")?,', luni):
    code = place_icon(key, (SRC / f"assets/lunicons/{art}.svg").read_text())
    if tone:
        duo[code] = place_icon(tone, (SRC / f"assets/lunicons/{tone}.svg").read_text())
place_icon("glyph", (SRC / "assets/glyph.svg").read_text())
place_icon("word-u", (SRC / "assets/wordmark-initial.svg").read_text())
place_icon("word-rest", (SRC / "assets/wordmark-letters.svg").read_text())
ours = list(codes)

# 2. Les logos et les types de fichiers.
paths = dict(re.findall(r'"([^"]+)" => include_bytes!\("\.\./\.\./assets/icons/([^"]+)"\)', catalog))
vivid = {k: v for keys, v in rust_arms(catalog, "vivid") for k in keys}
colors = {}
for key, file in paths.items():
    if file.endswith(".png") or key.endswith("-color"):
        colors[key] = len(colors) + 1
        if file.endswith(".png"):
            codes[key] = 0xE000 + len(codes)
    else:
        place_icon(key, (SRC / "assets/icons" / file).read_text())

# 3. La planche en couleurs.
COLS = 8
rows = (len(colors) + COLS - 1) // COLS
sheet = Image.new("RGBA", (COLS * CELL, rows * CELL))
for key, slot in colors.items():
    file = SRC / "assets/icons" / paths[key]
    if file.suffix == ".png":
        art = Image.open(file).convert("RGBA").resize((CELL, CELL), Image.LANCZOS)
    else:
        png = resvg_py.svg_to_bytes(svg_string=file.read_text(), width=CELL, height=CELL)
        art = Image.open(io.BytesIO(bytes(png))).convert("RGBA")
        assert art.size == (CELL, CELL), (key, art.size)
    sheet.paste(art, ((slot - 1) % COLS * CELL, (slot - 1) // COLS * CELL))
sheet.save(OUT / "assets/Marques.png", optimize=True)

# 4. La police.
order, charmap, strings, metrics = [".notdef"], {}, {}, {".notdef": (EM, 0)}
pen = T2CharStringPen(EM, None)
strings[".notdef"] = pen.getCharString()
for code, path in glyphs:
    name = f"uni{code:04X}"
    pen = T2CharStringPen(EM, None)
    path.draw(pen)
    order.append(name)
    charmap[code] = name
    strings[name] = pen.getCharString()
    metrics[name] = (EM, 0)
fb = FontBuilder(EM, isTTF=False)
fb.setupGlyphOrder(order)
fb.setupCharacterMap(charmap)
fb.setupCFF("AtelierIcones", {"FullName": "Atelier Icones"}, strings, {})
fb.setupHorizontalMetrics(metrics)
# Une descente nulle serait remplacee par la boite des dessins : seule leur difference compte.
UP, DOWN = EM * 6 // 5, EM // 5
fb.setupHorizontalHeader(ascent=UP, descent=-DOWN)
fb.setupNameTable({"familyName": "Atelier Icones", "styleName": "Regular"})
fb.setupOS2(sTypoAscender=UP, sTypoDescender=-DOWN, sTypoLineGap=0, usWinAscent=UP, usWinDescent=DOWN, sCapHeight=EM, sxHeight=EM)
fb.setupPost()
fb.save(OUT / "assets/Icones.otf")

# 5. La table Blood.
const = lambda name: re.sub(r"\W", "_", name).upper()
L = ["/// Icones et logos : un caractere de `Icones.otf`, et parfois une case de `Marques.png`.",
     "/// Fichier produit par `scripts/icones.py` : ne pas modifier a la main.", "namespace icones", ""]
for name in codes:
    if not name.startswith("seti-") and not name.endswith("-two-tone"):
        L.append(f"pub const {const(name)}: u32 = 0x{codes[name]:X}")
L += ["", "/// Cotes de la planche `Marques.png`, en pixels par case et en cases par ligne.",
      f"pub const CELL: u64 = {CELL}", f"pub const COLS: u64 = {COLS}", f"const LAST: u32 = 0x{max(codes.values()):X}", ""]


def table(doc, name, kind, value, width=12):
    vals = [value(c) for c in range(0xE000, max(codes.values()) + 1)]
    L.append(f"/// {doc}")
    L.append(f"const {name}: [{kind}; {len(vals)}] = [")
    for i in range(0, len(vals), width):
        L.append("    " + ", ".join(vals[i:i + width]) + ",")
    L.append("]")


table("La version en deux tons de chaque icone, ou elle-meme.", "DUO", "u16", lambda c: f"0x{duo.get(c, c):X}")
table("Opacite du second plan de chaque icone, dessine 0x800 plus loin, en centiemes.", "VEIL", "u8", lambda c: str(round(veils.get(c, 0) * 100)), 24)
back = {codes[k]: colors[v] for k, v in vivid.items()}
table("Case en couleurs a preferer sur fond sombre, a partir de 1.", "VIVID", "u8", lambda c: str(back.get(c, 0)), 24)
L += ["", "pub fn duo(code: u32) -> u32 { if code < 0xE000 || code > LAST { code } else { DUO[(code - 0xE000).to_u64()].to_u32() } }",
      "pub fn veil(code: u32) -> f32 { if code < 0xE000 || code > LAST { 0.0 } else { VEIL[(code - 0xE000).to_u64()].to_f32() * 0.01 } }",
      "pub fn vivid(code: u32) -> u32 { if code < 0xE000 || code > LAST { 0 } else { VIVID[(code - 0xE000).to_u64()].to_u32() } }"]
pictures = [k for k, f in paths.items() if f.endswith(".png")]
L += ["", "/// Un logo complet, avec son propre fond : sa case dans la planche, ou 0.",
      "pub fn picture(code: u32) -> u32 {", "    match code {"]
L += [f"        {const(k)} => {colors[k]}" for k in pictures]
L += ["        _ => 0", "    }", "}"]
L += ["", "/// Fond, encre et case en couleurs d'une marque dans sa pastille.", "pub fn palette(code: u32) -> (u32, u32, u32) {", "    match code {"]
for keys, value in rust_arms(catalog, "palette"):
    m = re.match(r'\((0x\w+), (0x\w+), (?:Some\("([^"]+)"\)|None)\)?', value) or re.match(r'\(?(0x\w+), (0x\w+), (?:Some\("([^"]+)"?\)?|None)', value)
    assert m, value
    names = " | ".join(const(k) for k in keys if k in codes)
    if names:
        L.append(f"        {names} => (0x{int(m[1],16):06x}, 0x{int(m[2],16):06x}, {colors.get(m[3], 0) if m[3] else 0})")
rest = re.search(r"_ => \((0x\w+), (0x\w+), None\)", catalog)
L += [f"        _ => ({rest[1].lower()}, {rest[2].lower()}, 0)" if rest else "        _ => (0x2b2b2d, 0xfafafa, 0)", "    }", "}"]
for fn, doc in (("provider", "Le logo d'un fournisseur de modeles, ou 0."), ("service", "Le logo d'un service, ou 0.")):
    L += ["", f"/// {doc}", f"pub fn {fn}(id: str) -> u32 {{", "    match id {"]
    for keys, value in rust_arms(catalog, fn):
        if value in codes:
            L.append("        " + " | ".join(f'"{k}"' for k in keys) + f" => {const(value)}")
        else:
            print("absent", fn, keys, value)
    L += ["        _ => 0", "    }", "}"]
files = re.search(r"const FILES: &\[\(&str, u32\)\] = &\[(.*?)\n\];", catalog, re.S)[1]
files = re.findall(r'\("([^"]+)", (0x\w+|\d+)\)', files)
L += ["", "/// Icone et couleur de chaque type de fichier.", f"pub const FILES: [(u32, u32); {len(files)}] = ["]
L += [f"    (0x{codes[k]:X}, 0x{int(t, 0):06x})," for k, t in files]
plain = re.search(r"DEFAULT: usize = (\d+)", catalog)[1]
L += ["]", f"pub const PLAIN: u64 = {plain}"]
# Des tables triees, parcourues par dichotomie.
for fn, doc in (("names", "Par nom de fichier complet."), ("exts", "Par extension."), ("langnames", "Par nom, d'apres le langage."), ("langexts", "Par extension, d'apres le langage.")):
    pairs = sorted(((k, int(v)) for keys, v in rust_arms(catalog, fn) for k in keys), key=lambda p: p[0].encode())
    assert len({k for k, _ in pairs}) == len(pairs), fn
    L += ["", f"const {fn.upper()}: [(str, u16); {len(pairs)}] = ["]
    for i in range(0, len(pairs), 8):
        L.append("    " + ", ".join(f'("{k}", {v})' for k, v in pairs[i:i + 8]) + ",")
    L += ["]", f"/// {doc}", f"pub fn {fn}(id: str) -> Option<u64> {{ seek({fn.upper()}, id) }}"]
L += ["", "priv fn seek(table: [(str, u16)], id: str) -> Option<u64> {",
      "    let lo: u64 = 0", "    let hi = table.len()",
      "    while lo < hi {", "        let mid = (lo + hi) / 2",
      "        let key: view str = table[mid].0",
      "        if key == id { return .Some(table[mid].1.to_u64()) }",
      "        if before(key, id) { lo = mid + 1 } else { hi = mid }",
      "    }", "    .None", "}",
      "priv fn before(a: str, b: str) -> bool {",
      "    for i in 0..std.num.min<u64>(a.len(), b.len()) { if a.byte(i) != b.byte(i) { return a.byte(i) < b.byte(i) } }",
      "    a.len() < b.len()", "}"]
# 6. L'introduction. La carte graphique melange en lumiere lineaire : le halo du logo y serait trop clair.
# Son opacite est donc corrigee pour rendre, sur la nuit, la meme couleur que dans la version Rust.
(OUT / "assets/Fjord.webp").write_bytes((SRC / "assets/glacier/fjord.webp").read_bytes())
art = Image.open(SRC / "assets/glacier/core.png").convert("RGBA")
lin = [((v / 255 + 0.055) / 1.055) ** 2.4 if v > 10 else v / 255 / 12.92 for v in range(256)]
night = (13, 18, 26)
pixels = []
for r, g, b, a in art.getdata():
    if 0 < a < 255:
        k = a / 255
        seen = sum(lin[round(c * k + n * (1 - k))] for c, n in zip((r, g, b), night))
        dark, full = sum(lin[n] for n in night), sum(lin[c] for c in (r, g, b))
        if full > dark + 0.01:
            a = round(255 * min(max((seen - dark) / (full - dark), 0), 1))
    pixels.append((r, g, b, a))
art.putdata(pixels)
art.save(OUT / "assets/Glacier.png", optimize=True)

(OUT / "src/icones.blood").write_text("\n".join(L) + "\n")
print(len(glyphs), "caracteres,", len(colors), "logos en couleurs,", len(ours), "icones,", len(veils), "a deux plans")
