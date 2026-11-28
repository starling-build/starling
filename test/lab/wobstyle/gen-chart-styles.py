#!/usr/bin/env python3
# W-OB-5 Chart Styles (lenovo-5): turns Word's own output for each chart style into the table WordChartStyles applies.
# Input: word-win4/style-NNN.xml, Word's flat-OPC dump ($d.WordOpenXML) of wobstyle.docx after style-lab.ps1 set
# ChartStyle = NNN on every chart (201-214 are the clustered column's styles, 251-262 the pie's).
# For each style it records what Word wrote in each place ("role") of the chart part. Series and slices are
# templated: their colour element becomes {C} (or {O}, its opening tag, where it has children), a slice's or a
# label's index {I}; Word's c16 uniqueId extensions are left out. The script checks that every series (slice) is
# the template with its own colour, so the table holds one entry per role.
# Writes apps/OfficeApp/Sources/OfficeApp/WordChartStylesData.swift.
import os, re, sys, glob

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, '../../../apps/OfficeApp/Sources/OfficeApp/WordChartStylesData.swift')


def parts(path):
    t = open(path, encoding='utf-8-sig').read()
    out = {}
    for m in re.finditer(r'<pkg:part pkg:name="([^"]+)"[^>]*>(.*?)</pkg:part>', t, re.S):
        body = re.sub(r'^.*?<pkg:xmlData>(.*)</pkg:xmlData>.*$', r'\1', m.group(2), flags=re.S)
        out[m.group(1)] = body
    return out


def span(t, name, start=0, end=None):
    """(start, end) of the first element `name` in t[start:end], nesting counted; None when absent."""
    end = len(t) if end is None else end
    m = re.compile(r'<' + re.escape(name) + r'(?=[\s/>])').search(t, start, end)
    if not m:
        return None
    i = m.start()
    depth = 0
    tok = re.compile(r'<(/?)' + re.escape(name) + r'(?=[\s/>])[^>]*?(/?)>')
    for k in tok.finditer(t, i, end):
        if k.group(1):
            depth -= 1
        elif not k.group(2):
            depth += 1
        else:
            if depth == 0:
                return (i, k.end())
            continue
        if depth == 0:
            return (i, k.end())
    raise ValueError('unclosed ' + name)


def child(t, sp, name):
    """The direct child `name` of the element at sp (skipping same-named grandchildren by walking children)."""
    s, e = sp
    i = t.index('>', s) + 1
    close = t.rindex('</', s, e)
    while i < close:
        m = re.compile(r'<([\w:]+)').match(t, i)
        if not m:
            i = t.index('<', i + 1) if '<' in t[i + 1:close] else close
            continue
        c = span(t, m.group(1), i, e)
        if m.group(1) == name:
            return c
        i = c[1]
    return None


def children(t, sp, name):
    out = []
    s, e = sp
    i = t.index('>', s) + 1
    close = t.rindex('</', s, e)
    while i < close:
        m = re.compile(r'<([\w:]+)').match(t, i)
        c = span(t, m.group(1), i, e)
        if m.group(1) == name:
            out.append(c)
        i = c[1]
    return out


def text(t, sp):
    return t[sp[0]:sp[1]] if sp else None


def strip_ext(x):
    return re.sub(r'<c:extLst>.*?</c:extLst>', '', x, flags=re.S)


def colour_template(x, k):
    slot = 'accent%d' % (k % 6 + 1)
    x = x.replace('<a:schemeClr val="%s"/>' % slot, '{C}')
    x = x.replace('<a:schemeClr val="%s">' % slot, '{O}')
    return x


# Word's automatic marker shapes, series by series. The first three are from the lab (line Style 13, 239); the rest
# follow Excel's documented order of automatic markers.
SYMBOLS = ['diamond', 'square', 'triangle', 'x', 'star', 'circle', 'plus', 'dot', 'dash']


def symbol_template(x, k):
    """A marker whose shape is the series' automatic one: the shape becomes {S}."""
    return x.replace('<c:symbol val="%s"/>' % SYMBOLS[k % len(SYMBOLS)], '<c:symbol val="{S}"/>', 1)


def index_template(x, k):
    return x.replace('<c:idx val="%d"/>' % k, '<c:idx val="{I}"/>', 1)


def labels_template(x):
    """A dLbls with one c:dLbl per point: the points' labels become one template between {L} marks."""
    ds = []
    i = 0
    while True:
        sp = span(x, 'c:dLbl', i)
        if not sp:
            break
        ds.append(sp)
        i = sp[1]
    if not ds:
        return x
    tmpl = {index_template(strip_ext(x[s:e]), k) for k, (s, e) in enumerate(ds)}
    assert len(tmpl) == 1, 'labels differ beyond their index'
    return x[:ds[0][0]] + '{L}' + tmpl.pop() + '{L}' + x[ds[-1][1]:]


def roles(t, kind):
    r = {}
    space = (t.index('<c:chartSpace'), len(t))
    chart = child(t, space, 'c:chart')
    for n in ('c:spPr', 'c:txPr'):
        if child(t, space, n):
            r['space/' + n] = text(t, child(t, space, n))
    title = child(t, chart, 'c:title')
    if title:
        for n in ('c:overlay', 'c:spPr', 'c:txPr'):
            if child(t, title, n):
                r['title/' + n] = text(t, child(t, title, n))
    legend = child(t, chart, 'c:legend')
    r['legend'] = None if legend else 'remove'
    if legend:
        for n in ('c:legendPos', 'c:overlay', 'c:spPr', 'c:txPr'):
            if child(t, legend, n):
                r['legend/' + n] = text(t, child(t, legend, n))
    plot = child(t, chart, 'c:plotArea')
    if child(t, plot, 'c:spPr'):
        r['plotArea/c:spPr'] = text(t, child(t, plot, 'c:spPr'))
    group = child(t, plot, kind)
    for n in ('c:scatterStyle', 'c:radarStyle', 'c:varyColors', 'c:dLbls', 'c:gapWidth', 'c:overlap', 'c:dropLines',
              'c:hiLowLines', 'c:upDownBars', 'c:marker', 'c:smooth', 'c:firstSliceAng', 'c:holeSize'):
        if child(t, group, n):
            r['group/' + n] = text(t, child(t, group, n))
    sers = children(t, group, 'c:ser')
    for role in ('c:spPr', 'c:marker', 'c:dLbls', 'c:smooth'):
        each = [text(t, child(t, s, role)) for s in sers]
        if any(each):
            tm = {colour_template(labels_template(strip_ext(x)), k) if x else None for k, x in enumerate(each)}
            if len(tm) > 1 and role == 'c:marker':
                tm = {symbol_template(colour_template(strip_ext(x), k), k) for k, x in enumerate(each)}
            assert len(tm) == 1, ('series differ', role)
            r['ser/' + role] = tm.pop()
    if kind in ('c:pieChart', 'c:doughnutChart'):
        pts = children(t, sers[0], 'c:dPt')
        if pts:
            tm = {colour_template(index_template(strip_ext(text(t, p)), k), k) for k, p in enumerate(pts)}
            assert len(tm) == 1, 'slices differ'
            r['ser/c:dPt'] = tm.pop()
    # The axes in order; a second axis of the same name (a scatter chart's two value axes) is "c:valAx2".
    seen = {}
    for a in children(t, plot, 'c:catAx') + children(t, plot, 'c:valAx'):
        name = re.match(r'<([\w:]+)', t[a[0]:]).group(1)
        seen[name] = seen.get(name, 0) + 1
        ax = name + (str(seen[name]) if seen[name] > 1 else '')
        for n in ('c:delete', 'c:majorGridlines', 'c:minorGridlines', 'c:majorTickMark', 'c:minorTickMark',
                  'c:tickLblPos', 'c:spPr', 'c:txPr'):
            if child(t, a, n):
                r[ax + '/' + n] = text(t, child(t, a, n))
    return r


def main():
    src = os.path.join(HERE, 'word-win4')
    # Each kind's gallery: Style 1 is the style Word gives a new chart of the kind (lab 3, AddChart2 -1); it ends
    # where the next kind's gallery starts, or before where the dumps (lab 2, test/lab/wobstyle2) show a value
    # drawing the chart as plain style 201 does, the first style of another kind.
    w2 = os.path.join(HERE, '../wobstyle2/word-win')
    families = {'column': ('word/charts/chart1.xml', 'c:barChart', range(201, 215), src),
                'pie': ('word/charts/chart2.xml', 'c:pieChart', range(251, 263), src),
                'bar': ('word/charts/chart1.xml', 'c:barChart', range(216, 227), w2),
                'line': ('word/charts/chart2.xml', 'c:lineChart', range(227, 240), w2),
                'area': ('word/charts/chart3.xml', 'c:areaChart', range(276, 286), w2),
                'scatter': ('word/charts/chart4.xml', 'c:scatterChart', range(240, 251), w2),
                'doughnut': ('word/charts/chart5.xml', 'c:doughnutChart', range(251, 262), w2),
                'radar': ('word/charts/chart6.xml', 'c:radarChart', range(317, 322), w2)}
    pool = []
    index = {}

    def ref(x):
        if x not in index:
            index[x] = len(pool)
            pool.append(x)
        return index[x]

    lines = []
    for fam, (part, kind, ids, where) in families.items():
        styles = {}
        for i in ids:
            p = parts(os.path.join(where, 'style-%d.xml' % i))
            styles[i] = roles(p['/' + part], kind)
        keys = sorted({k for v in styles.values() for k in v if v[k] is not None})
        lines.append('    static let %s: [Int: [(String, Int?)]] = [' % fam)
        for i in ids:
            v = styles[i]
            # A role another style of the family writes and this one does not: Word takes it out.
            row = ', '.join('("%s", %s)' % (k, ref(v[k]) if v.get(k) not in (None, 'remove') else 'nil') for k in keys
                            if not (k == 'legend' and v.get(k) is None))
            lines.append('        %d: [%s],' % (i, row))
        lines.append('    ]')
    sw = ['// Generated by test/lab/wobstyle/gen-chart-styles.py from Word\'s own output (style-lab.ps1). Do not edit.',
          '// W-OB-5 Chart Styles: what Word writes in each place of a chart part for each of its chart styles.',
          '',
          'extension WordChartStyles {',
          '    /// Role -> index into `fragments`, or nil where the style takes the element out.']
    sw += lines
    # Word's chart style part (cs:chartStyle id=NNN) for each style: its entries, each an index into `styleEntries`.
    epool, eindex = [], {}
    sparts = {}
    for fam, (part, kind, ids, where) in families.items():
        for i in ids:
            p = parts(os.path.join(where, 'style-%d.xml' % i))
            rels = p['/' + part.replace('charts/', 'charts/_rels/') + '.rels']
            target = re.search(r'Type="[^"]*/chartStyle" Target="([^"]+)"', rels).group(1)
            x = p['/word/charts/' + target]
            root = span(x, 'cs:chartStyle')
            assert re.search(r'<cs:chartStyle [^>]*id="%d"' % i, x), ('style part id', i)
            row = []
            j = x.index('>', root[0]) + 1
            while True:
                m = re.compile(r'\s*<([\w:]+)').match(x, j)
                if not m:
                    break
                e = span(x, m.group(1), m.start(1) - 1)
                body = x[e[0]:e[1]]
                if body not in eindex:
                    eindex[body] = len(epool)
                    epool.append(body)
                row.append(eindex[body])
                j = e[1]
            sparts[i] = row
    sw.append('    /// Word\'s chart style part for each style: its entries in order, each an index into `styleEntries`.')
    sw.append('    static let styleParts: [Int: [Int]] = [')
    for i in sorted(sparts):
        sw.append('        %d: [%s],' % (i, ', '.join(map(str, sparts[i]))))
    sw.append('    ]')
    sw.append('    static let styleEntries: [String] = [')
    for x in epool:
        sw.append('        "' + x.replace('\\', '\\\\').replace('"', '\\"') + '",')
    sw.append('    ]')
    sw.append('    static let fragments: [String] = [')
    for x in pool:
        sw.append('        "' + x.replace('\\', '\\\\').replace('"', '\\"') + '",')
    sw.append('    ]')
    sw.append('}')
    open(OUT, 'w').write('\n'.join(sw) + '\n')
    print('wrote', OUT, len(pool), 'fragments', sum(map(len, pool)), 'bytes')


main()
