"""The graphs on the Graphs tab, drawn with Bokeh. Each takes the filtered admissions."""
import json
import math
import os
from datetime import date, timedelta

import pandas as pd
import panel as pn
from bokeh.models import ColumnDataSource, FixedTicker, HoverTool, LabelSet, NumeralTickFormatter, Range1d
from bokeh.plotting import figure

import db

# Fixed order, checked for colour-blind readers. A ward or outcome always keeps its colour.
COLORS = ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647"]
OTHER = "#9c9c9c"
RAMP = ["#ffffff", "#cce3fd", "#9dc8f7", "#6aabf1", "#338ced", "#2370cd", "#1757ac", "#0e3d7e"]
SEVERITY = dict(zip(db.SEVERITIES, ["#84b9f3", "#338ced", "#1b64be", "#0e3d7e"]))
SHAPES = dict(zip(db.SEVERITIES, ["circle", "triangle", "square", "diamond"]))
BLUE, INK, MUTED, GRID = COLORS[0], "#191919", "#666666", "#e6e6e6"
AGES = [(0, 17), (18, 39), (40, 59), (60, 79), (80, 130)]


def _outlines():
    """Country outlines, Natural Earth (public domain), as web-map coordinates."""
    xs, ys = [], []
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "world.txt")) as f:
        for shape in f.read().split(";"):
            n = [int(v) for v in shape.split()]
            x = y = 0
            px, py = [], []
            for dx, dy in zip(n[::2], n[1::2]):
                x, y = x + dx, y + dy
                mx, my = mercator(y / 100, x / 100)
                px.append(mx)
                py.append(my)
            if px:
                xs.append(px)
                ys.append(py)
    return xs, ys


def mercator(lat, lon):
    lat = max(min(lat, 85), -85)
    return lon * 111319.49, 6378137 * math.log(math.tan(math.pi / 4 + math.radians(lat) / 2))


WORLD = _outlines()


def _plot(tips=None, **kw):
    p = figure(height=340, sizing_mode="stretch_width", tools="pan,box_zoom,save,reset",
               toolbar_location="above", background_fill_color="white", border_fill_color="white", **kw)
    p.toolbar.logo = None
    p.outline_line_color = None
    for axis in p.axis:
        axis.axis_line_color = axis.major_tick_line_color = GRID
        axis.minor_tick_line_color = None
        axis.major_label_text_color = MUTED
        axis.axis_label_text_color = MUTED
        axis.axis_label_text_font_style = "normal"
        axis.major_label_text_font_size = "12px"
    p.grid.grid_line_color = GRID
    if tips:
        p.add_tools(HoverTool(tooltips=tips))
    return p


def _legend(p, side="above"):
    p.legend.orientation = "horizontal" if side == "above" else "vertical"
    p.legend.border_line_color = None
    p.legend.label_text_color = INK
    p.legend.label_text_font_size = "12px"
    p.legend.click_policy = "hide"
    p.legend.ncols = "auto"
    p.add_layout(p.legend[0], side)


def _counts(p, axis):
    axis.formatter = NumeralTickFormatter(format="0,0")
    p.toolbar.active_drag = None


def frame(admissions):
    """Admissions as a table, with the values the graphs need."""
    today = date.today().isoformat()
    out = []
    for a in admissions:
        f = json.loads(a["form"])
        out.append({"no": f"A{a['id']:05d}", "admitted": a["admitted"], "discharged": a["discharged"],
                    "age": db.age_on(a["dob"], a["admitted"]), "sex": a["sex"], "severity": a["severity"],
                    "ward": a["ward"], "outcome": a["outcome"], "residence": a["residence"],
                    "spo2": f.get("spo2"), "breathing": f.get("breathing_rate"),
                    "conditions": f.get("conditions") or [],
                    "days": (date.fromisoformat(a["discharged"] or today) - date.fromisoformat(a["admitted"])).days,
                    "total": a["total"], "balance": a["balance"], "id": a["id"]})
    return pd.DataFrame(out)


def histogram(d, **_):
    ages = d["age"].clip(upper=99)
    top = pd.Series([int(((ages >= b) & (ages < b + 10)).sum()) for b in range(0, 100, 10)])
    src = ColumnDataSource(dict(left=[b + 0.4 for b in range(0, 100, 10)], right=[b + 9.6 for b in range(0, 100, 10)],
                                top=top, name=[f"{b} to {b + 9}" if b < 90 else "90 and over" for b in range(0, 100, 10)]))
    p = _plot([("Age", "@name"), ("Admissions", "@top")], x_axis_label="Age in years", y_axis_label="Admissions")
    p.quad(left="left", right="right", top="top", bottom=0, source=src, fill_color=BLUE, line_color=None,
           hover_fill_color="#1757ac")
    p.xaxis.ticker = FixedTicker(ticks=list(range(0, 101, 10)))
    p.xgrid.grid_line_color = None
    p.y_range.start = 0
    _counts(p, p.yaxis)
    return p


def pie(d, **_):
    counts = d["outcome"].dropna().value_counts()
    names = [o for o in db.OUTCOMES if counts.get(o)]
    if not names:
        return None
    total, start, parts = sum(counts[n] for n in names), math.pi / 2, []
    for n in names:
        end = start - 2 * math.pi * counts[n] / total
        parts.append(dict(name=n, count=int(counts[n]), share=counts[n] / total, start=start, end=end,
                          color=COLORS[db.OUTCOMES.index(n)], label=f"{n} ({counts[n] / total:.0%})"))
        start = end
    p = _plot([("Outcome", "@name"), ("Patients", "@count"), ("Share", "@share{0%}")],
              x_range=(-1.1, 1.1), y_range=(-1.1, 1.1))
    p.wedge(x=0, y=0, radius=120, radius_units="screen", start_angle="start", end_angle="end", direction="clock", color=None,
            fill_color="color", line_color="white", line_width=2, legend_field="label",
            source=ColumnDataSource(pd.DataFrame(parts)))
    p.axis.visible = p.grid.visible = False
    _legend(p, "right")
    p.legend.click_policy = "none"
    p.toolbar.active_drag = None
    return p


def scatter(d, **_):
    d = d.dropna(subset=["spo2", "breathing"])
    if d.empty:
        return None
    p = _plot([("Admission", "@no"), ("Severity", "@severity"), ("SpO2", "@spo2%"), ("Breaths per minute", "@breathing"),
               ("Age", "@age")], x_axis_label="Oxygen saturation, SpO2 (%)", y_axis_label="Breaths per minute")
    for s in db.SEVERITIES:
        part = d[d["severity"] == s]
        if len(part):
            p.scatter("spo2", "breathing", size=11, marker=SHAPES[s], fill_color=SEVERITY[s], line_color="white",
                      line_width=1.5, legend_label=s, source=ColumnDataSource(part.drop(columns="conditions")))
    _legend(p)
    return p


def bar(d, wards, **_):
    names = [w for w in wards if (d["ward"] == w).any()]
    values = [int((d["ward"] == w).sum()) for w in names]
    src = ColumnDataSource(dict(ward=names, n=values, text=[str(v) for v in values]))
    p = _plot([("Ward", "@ward"), ("Admissions", "@n")], x_range=names, y_axis_label="Admissions")
    p.vbar(x="ward", top="n", width=min(0.5, 0.07 * len(names)), source=src, color=BLUE,
           hover_fill_color="#1757ac", border_radius={"top_left": 4, "top_right": 4})
    p.add_layout(LabelSet(x="ward", y="n", text="text", source=src, y_offset=4, text_align="center",
                          text_color=INK, text_font_size="12px"))
    p.xgrid.grid_line_color = None
    p.y_range = Range1d(0, max(values) * 1.15)
    _counts(p, p.yaxis)
    return p


def barh(d, **_):
    counts = d["conditions"].explode().dropna().value_counts().sort_values()
    if counts.empty:
        return None
    src = ColumnDataSource(dict(name=list(counts.index), n=list(counts), text=[str(v) for v in counts]))
    p = _plot([("Condition", "@name"), ("Admissions", "@n")], y_range=list(counts.index), x_axis_label="Admissions")
    p.hbar(y="name", right="n", height=0.6, source=src, color=BLUE, hover_fill_color="#1757ac",
           border_radius={"top_right": 4, "bottom_right": 4})
    p.add_layout(LabelSet(x="n", y="name", text="text", source=src, x_offset=5, text_baseline="middle",
                          text_color=INK, text_font_size="12px"))
    p.ygrid.grid_line_color = None
    p.x_range = Range1d(0, counts.max() * 1.12)
    _counts(p, p.xaxis)
    return p


def heatmap(d, **_):
    names = [f"{a} to {b}" if b < 130 else f"{a} and over" for a, b in AGES]
    cells = [dict(age=n, severity=s, n=int((d["age"].between(a, b) & (d["severity"] == s)).sum()))
             for (a, b), n in zip(AGES, names) for s in db.SEVERITIES]
    top = max(c["n"] for c in cells) or 1
    for c in cells:
        step = 0 if not c["n"] else 1 + round((len(RAMP) - 2) * c["n"] / top)
        c.update(color=RAMP[step], ink="white" if step >= 4 else INK, text=str(c["n"]))
    src = ColumnDataSource(pd.DataFrame(cells))
    p = _plot([("Age", "@age"), ("Severity", "@severity"), ("Admissions", "@n")], x_range=names,
              y_range=db.SEVERITIES, x_axis_label="Age in years")
    p.rect(x="age", y="severity", width=1, height=1, source=src, fill_color="color", line_color="white", line_width=2)
    p.text(x="age", y="severity", text="text", text_color="ink", text_align="center", text_baseline="middle",
           text_font_size="13px", source=src)
    p.grid.grid_line_color = None
    p.toolbar.active_drag = None
    return p


def residence_map(d, places, **_):
    counts = d["residence"].dropna().value_counts()
    found = [dict(place=n, n=int(c), pos=mercator(*places[n]), size=10 + 26 * math.sqrt(c / counts.max()))
             for n, c in counts.items() if n in places]
    if not found:
        return None
    src = ColumnDataSource(dict(x=[f["pos"][0] for f in found], y=[f["pos"][1] for f in found],
                                place=[f["place"] for f in found], n=[f["n"] for f in found],
                                size=[f["size"] for f in found],
                                gap=[f["size"] / 2 + 4 for f in found]))
    xs, ys = src.data["x"], src.data["y"]
    half = max(max(xs) - min(xs), max(ys) - min(ys), 600000) * 0.6
    cx, cy = (max(xs) + min(xs)) / 2, (max(ys) + min(ys)) / 2
    p = _plot(x_range=Range1d(cx - half * 1.7, cx + half * 1.7), y_range=Range1d(cy - half, cy + half),
              match_aspect=True, active_scroll=None)
    p.background_fill_color = "#eef3f7"
    p.patches(*WORLD, fill_color="#fbfbfa", line_color="#b9b9b9", line_width=0.8)
    dots = p.scatter("x", "y", size="size", source=src, fill_color=BLUE, fill_alpha=0.75, line_color="white",
                     line_width=2)
    biggest = ColumnDataSource({k: v[:5] for k, v in src.data.items()})
    p.add_layout(LabelSet(x="x", y="y", text="place", source=biggest, x_offset="gap", text_baseline="middle",
                          text_color=INK, text_font_size="12px"))
    p.add_tools(HoverTool(renderers=[dots], tooltips=[("Place", "@place"), ("Admissions", "@n")]))
    p.axis.visible = p.grid.visible = False
    return p


def _days(d):
    first = date.fromisoformat(d["admitted"].min())
    return [first + timedelta(days=i) for i in range((date.today() - first).days + 1)]


def area(d, stays, wards, **_):
    """Patients in a bed at the end of each day."""
    days, ends = _days(d), {i: x if isinstance(x, str) else None for i, x in zip(d["id"], d["discharged"])}
    used = {w: [0] * len(days) for w in wards}
    chosen = [s for s in stays if s["admission_id"] in ends]
    for i, s in enumerate(chosen):
        nxt = chosen[i + 1] if i + 1 < len(chosen) and chosen[i + 1]["admission_id"] == s["admission_id"] else None
        stop = nxt["started"] if nxt else ends[s["admission_id"]]
        begin = (date.fromisoformat(s["started"]) - days[0]).days
        finish = (date.fromisoformat(stop) - days[0]).days if stop else len(days)
        for n in range(begin, finish):
            used[s["ward"]][n] += 1
    shown = [w for w in wards if any(used[w])]
    if not shown:
        return None
    keys = [f"w{i}" for i in range(len(shown))]
    src = ColumnDataSource({"day": pd.to_datetime(days), "all": [sum(used[w][i] for w in shown) for i in range(len(days))],
                            **{k: used[w] for k, w in zip(keys, shown)}})
    p = _plot(x_axis_type="datetime", y_axis_label="Occupied beds")
    p.varea_stack(keys, x="day", source=src, legend_label=shown, fill_alpha=0.85,
                  color=[COLORS[wards.index(w)] if wards.index(w) < len(COLORS) else OTHER for w in shown])
    edge = p.line("day", "all", source=src, line_color=INK, line_width=1)
    p.add_tools(HoverTool(renderers=[edge], mode="vline", formatters={"@day": "datetime"},
                          tooltips=[("Day", "@day{%Y-%m-%d}")] + [(w, "@" + k) for k, w in zip(keys, shown)]
                          + [("Total", "@all")]))
    p.y_range.start = 0
    _counts(p, p.yaxis)
    _legend(p)
    p.legend.click_policy = "none"
    return p


def line(d, **_):
    days = _days(d)
    src = ColumnDataSource(dict(day=pd.to_datetime(days),
                                into=[int((d["admitted"] == x.isoformat()).sum()) for x in days],
                                out=[int((d["discharged"] == x.isoformat()).sum()) for x in days]))
    p = _plot(x_axis_type="datetime", y_axis_label="Patients per day")
    first = p.line("day", "into", source=src, color=COLORS[0], line_width=2, legend_label="Admissions")
    p.line("day", "out", source=src, color=COLORS[1], line_width=2, legend_label="Discharges and other exits")
    p.scatter("day", "into", source=src, color=COLORS[0], size=6)
    p.scatter("day", "out", source=src, color=COLORS[1], size=6, marker="square")
    p.add_tools(HoverTool(renderers=[first], mode="vline", formatters={"@day": "datetime"},
                          tooltips=[("Day", "@day{%Y-%m-%d}"), ("Admissions", "@into"), ("Exits", "@out")]))
    p.y_range.start = 0
    _counts(p, p.yaxis)
    _legend(p)
    return p


def boxplot(d, **_):
    """Middle line: median. Box: middle half. Whiskers: up to 1.5 box heights. Dots: beyond."""
    d = d[d["discharged"].notna()]
    boxes, dots = [], []
    for s in db.SEVERITIES:
        v = d.loc[d["severity"] == s, "days"]
        if v.empty:
            continue
        q1, q2, q3 = v.quantile([0.25, 0.5, 0.75])
        inside = v[(v >= q1 - 1.5 * (q3 - q1)) & (v <= q3 + 1.5 * (q3 - q1))]
        boxes.append(dict(s=s, q1=q1, q2=q2, q3=q3, low=inside.min(), high=inside.max(), n=len(v)))
        dots += [dict(s=s, days=int(x)) for x in v.drop(inside.index)]
    if not boxes:
        return None
    src = ColumnDataSource(pd.DataFrame(boxes))
    p = _plot(x_range=[b["s"] for b in boxes], y_axis_label="Days in hospital")
    p.segment("s", "low", "s", "high", source=src, line_color=MUTED, line_width=1.5)
    for end in ("low", "high"):
        p.scatter("s", end, source=src, marker="dash", size=16, line_color=MUTED, line_width=1.5)
    box = p.vbar(x="s", bottom="q1", top="q3", width=0.35, source=src, fill_color="#9dc8f7", line_color=None)
    p.rect(x="s", y="q2", width=0.35, height=3, height_units="screen", source=src, color="#0e3d7e")
    if dots:
        p.scatter("s", "days", source=ColumnDataSource(pd.DataFrame(dots)), size=8, color=BLUE)
    p.add_tools(HoverTool(renderers=[box], tooltips=[
        ("Severity", "@s"), ("Patients", "@n"), ("Median", "@q2{0.0} days"),
        ("Middle half", "@q1{0.0} to @q3{0.0} days"), ("Whiskers", "@low to @high days")]))
    p.xgrid.grid_line_color = None
    p.y_range.start = 0
    _counts(p, p.yaxis)
    return p


def summary(d, wards, currency, **_):
    rows = []
    for w in wards + [None]:
        part = d if w is None else d[d["ward"] == w]
        if len(part):
            rows.append({"Ward": w or "All wards", "Admissions": len(part), "Average age": f"{part['age'].mean():.0f}",
                         "Average days": f"{part['days'].mean():.1f}",
                         f"Billed ({currency})": db.money(int(part["total"].sum())),
                         f"Patients owe ({currency})": db.money(int(part["balance"].clip(lower=0).sum()))})
    return pn.widgets.Tabulator(pd.DataFrame(rows), show_index=False, disabled=True, layout="fit_data_stretch",
                                sizing_mode="stretch_width", text_align={c: "right" for c in rows[0] if c != "Ward"})


def _top(series, unit):
    counts = series.dropna().value_counts()
    if counts.empty:
        return "Nothing recorded."
    best = [str(k) for k, v in counts.items() if v == counts.max()]
    return f"Most common: {' and '.join(best[:3])}, {counts.max()} {unit} each." if len(best) > 1 else \
        f"Most common: {best[0]}, {counts.max()} {unit}."


def _busiest(d):
    counts = d["admitted"].value_counts()
    return f"Busiest day: {min(counts[counts == counts.max()].index)}, with {counts.max()} admissions."


def _in_bed(d):
    return f"{int(d['discharged'].isna().sum())} of these patients are in a bed now."


def _death_share(d):
    done = d["outcome"].dropna()
    if done.empty:
        return "No stay has finished yet."
    return f"{len(done)} finished stays, {int((done == 'Discharged alive').sum())} discharged alive."


def _low_oxygen(d):
    known = d["spo2"].dropna()
    return f"{int((known < 90).sum())} of {len(known)} patients with a reading were below 90%."


def _median_stay(d):
    done = d.loc[d["discharged"].notna(), "days"]
    return f"Median stay: {done.median():g} days, over {len(done)} finished stays." if len(done) else \
        "No stay has finished yet."


def _largest_cell(d):
    cells = {(f"{a} to {b}" if b < 130 else f"{a} and over", s): int((d["age"].between(a, b) & (d["severity"] == s)).sum())
             for a, b in AGES for s in db.SEVERITIES}
    (ages, level), n = max(cells.items(), key=lambda x: x[1])
    return f"Largest group: {level.lower()}, aged {ages}, {n} admissions."


# title: (graph type, drawing, what it shows, how to read it, a fact from the current selection)
GRAPHS = {
    "Admissions and exits per day": (
        "Line", line, "How many patients arrived and left each day.",
        "When the blue line stays above the orange one, the hospital is filling up. Exits include transfers and deaths.",
        _busiest),
    "Occupied beds by ward": (
        "Area", area, "How many beds were in use at the end of each day.",
        "The colours stack up, so the top edge is the total for all wards. A thick band means a busy ward.", _in_bed),
    "Admissions by ward": (
        "Bar", bar, "Which wards the admissions belong to.",
        "The taller the bar, the more admissions. Each patient counts in the latest ward only.",
        lambda d: _top(d["ward"], "admissions")),
    "Existing conditions": (
        "Horizontal bar", barh, "Health problems patients already had when they arrived.",
        "The longest bar is the most frequent condition. One patient can count in several bars.",
        lambda d: _top(d["conditions"].explode(), "admissions")),
    "Age of patients": (
        "Histogram", histogram, "How old patients were on the day of admission.",
        "Each bar covers ten years of age. A peak on the right means mostly older patients.",
        lambda d: f"Median age: {d['age'].median():g}. Youngest {d['age'].min()}, oldest {d['age'].max()}."),
    "Outcome of finished stays": (
        "Pie", pie, "How hospital stays ended.",
        "Each slice is a share of the finished stays. Patients still in hospital are not included.", _death_share),
    "Oxygen and breathing rate": (
        "Scatter", scatter, "Two vital signs on admission, one dot per patient.",
        "Dots at the top left had low oxygen and fast breathing, which are signs of severe illness.", _low_oxygen),
    "Length of stay by severity": (
        "Box plot", boxplot, "How many days finished stays lasted.",
        "The dark line is the median. The box holds the middle half of patients. Single dots are unusual stays.",
        _median_stay),
    "Severity by age group": (
        "Heatmap", heatmap, "How severity and age go together.",
        "Each square counts the admissions in one age group and severity. Darker means more.", _largest_cell),
    "Where patients live": (
        "Map", residence_map, "The place of residence of the patients.",
        "The bigger the circle, the more admissions. Patients with no recorded place are not shown.",
        lambda d: _top(d["residence"], "admissions")),
    "Summary by ward": (
        "Table", summary, "The main figures for each ward, side by side.",
        "Select a column title to sort. Bills include stays that are still open.",
        lambda d: f"{len(d)} admissions in total."),
}
