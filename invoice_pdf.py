"""Draws invoices and invoice check reports as PDF files."""
import os

import matplotlib
from fpdf import FPDF
from fpdf.enums import XPos, YPos

import db

FONTS = os.path.join(matplotlib.get_data_path(), "fonts", "ttf")
WIDTHS = (26, 84, 16, 27, 27)
BLUE, INK, GRAY = (11, 110, 153), (25, 25, 25), (102, 102, 102)


class _Page(FPDF):
    foot = ""

    def footer(self):
        self.set_y(-20)
        self.set_font("Text", size=7)
        self.set_text_color(*GRAY)
        self.multi_cell(0, 4, f"{self.foot}\nPage {self.page_no()} of {{nb}}", align="C")


def _start(title, foot):
    pdf = _Page()
    pdf.add_font("Text", "", os.path.join(FONTS, "DejaVuSans.ttf"))
    pdf.add_font("Text", "B", os.path.join(FONTS, "DejaVuSans-Bold.ttf"))
    pdf.set_auto_page_break(True, 26)
    pdf.set_margins(15, 15)
    pdf.foot = foot
    pdf.set_title(title)
    pdf.set_creator("COVID-19 admissions and fees")
    pdf.add_page()

    def text(value, size=10, bold=False, color=INK, h=6):
        pdf.set_font("Text", "B" if bold else "", size)
        pdf.set_text_color(*color)
        pdf.multi_cell(0, h, value, new_x=XPos.LMARGIN, new_y=YPos.NEXT)

    return pdf, text


def render(inv, conf, number, issued, previous_hash):
    a, money, cur = inv["admission"], db.money, conf["currency"]
    pdf, text = _start(f"Invoice {number}", f"{number}. Ledger fingerprint before this invoice: {previous_hash}")
    text(conf["facility"], 16, True, BLUE, 9)
    text(f"Invoice {number}", 13, True, h=8)
    pdf.ln(3)
    text(f"Issued: {issued}", color=GRAY)
    text(f"Patient: {a['full_name']}", bold=True)
    text(f"Date of birth: {a['dob']}    Admission: A{a['id']:05d}")
    text(f"Admitted: {a['admitted']}    " + (f"Discharged: {a['discharged']}" if a["discharged"]
                                             else "Still admitted, interim invoice"))
    pdf.ln(4)

    def header():
        pdf.set_font("Text", "B", 9)
        pdf.set_fill_color(*BLUE)
        pdf.set_text_color(255, 255, 255)
        for w, t in zip(WIDTHS, ("Date", "Item", "Qty", "Price", "Amount")):
            pdf.cell(w, 8, t, fill=True, align="L" if w > 80 or t == "Date" else "R")
        pdf.ln()

    def line(cells, bold=False):
        pdf.set_font("Text", "B" if bold else "", 9)
        item = pdf.multi_cell(WIDTHS[1], 6, cells[1], dry_run=True, output="LINES")
        height = 6 * max(len(item), 1) + 1
        if pdf.will_page_break(height):
            pdf.add_page()
            header()
            pdf.set_font("Text", "B" if bold else "", 9)
        pdf.set_text_color(*INK)
        x, y = pdf.get_x(), pdf.get_y()
        for i, (w, t) in enumerate(zip(WIDTHS, cells)):
            pdf.set_xy(x, y)
            pdf.multi_cell(w, 6, str(t), align="L" if i < 2 else "R")
            x += w
        pdf.set_draw_color(215, 215, 215)
        pdf.line(15, y + height, 195, y + height)
        pdf.set_xy(15, y + height)

    header()
    for x in inv["lines"]:
        line((x["day"], x["item"], x["qty"], money(x["unit"]), money(x["qty"] * x["unit"])))
    line(("", "Total", "", "", money(inv["total"])), True)
    line(("", f"Insurance or programme ({a['coverage_pct']}%)", "", "", money(-inv["covered"])))
    line(("", "Patient share", "", "", money(inv["due"])), True)
    for p in inv["payments"]:
        line((p["day"], f"Payment, {p['method']} {p['reference']}".strip(), "", "", money(-p["amount"])))
    pdf.ln(4)
    label = "Balance due" if inv["balance"] >= 0 else "Credit to patient"
    text(f"{label}: {money(abs(inv['balance']))} {cur}", 13, True, BLUE, 9)
    return bytes(pdf.output())


def report(conf, user, when, results, ledger):
    """The result of an invoice check. Each result: file, verdict, about, sha256, ok."""
    blocks, problems, last = ledger
    pdf, text = _start("Invoice check report", f"Last ledger fingerprint: {last}")
    text(conf["facility"], 16, True, BLUE, 9)
    text("Invoice check report", 13, True, h=8)
    pdf.ln(2)
    good = sum(x["ok"] for x in results)
    text(f"Checked on {when} by {user}", color=GRAY)
    text(f"{good} of {len(results)} files are genuine and unchanged.", 11, True)
    text(f"Ledger: {blocks} blocks, " + ("all records match." if not problems else
                                         f"{len(problems)} problem(s) found. See the Traceability page."))
    pdf.ln(3)
    for x in results:
        if pdf.will_page_break(34):
            pdf.add_page()
        pdf.set_draw_color(215, 215, 215)
        pdf.line(15, pdf.get_y(), 195, pdf.get_y())
        pdf.ln(3)
        text(x["verdict"], 11, True, (5, 96, 58) if x["ok"] else (180, 35, 24))
        text(f"File: {x['file']}")
        text(x["about"] + ".")
        text(f"File fingerprint (SHA-256): {x['sha256']}", 7.5, color=GRAY, h=5)
        pdf.ln(3)
    text("This report shows the result at the time above. To confirm an invoice again, check the original PDF in the app.",
         8.5, color=GRAY, h=5)
    return bytes(pdf.output())
