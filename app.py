"""COVID-19 patient admissions and fees, a Panel web app."""
import hashlib
import io
import json
import zipfile
from datetime import date, datetime, timedelta
from html import escape

import pandas as pd
import panel as pn

import charts
import db
import importer
import invoice_pdf

pn.extension("tabulator", notifications=True, sizing_mode="stretch_width")
db.init()
USER = pn.state.user or "local"
CONF = db.settings()
CUR = CONF["currency"]
FILLED = (":host .bk-btn, :host .bk-btn a {background: #0b6e99 !important; color: white !important;}"
          ":host .bk-btn[disabled] {opacity: .5;}")
ACTIVE = ".bk-btn.bk-active, .bk-btn.bk-active:hover {color: white !important; font-weight: 600}"


def iso(d):
    return d.isoformat()[:10] if d else None


def attempt(action, success):
    """Run a change, show the result, and refresh every tab."""
    try:
        action()
    except ValueError as err:
        pn.state.notifications.error(str(err), duration=7000)
        return False
    except Exception:
        pn.state.notifications.error("Something went wrong and nothing was saved. See the logs.", duration=0)
        raise
    pn.state.notifications.success(success)
    refresh()
    return True


def table(paged=True, layout="fit_columns"):
    paging = {"pagination": "local", "page_size": 12} if paged else {}
    return pn.widgets.Tabulator(pd.DataFrame(), show_index=False, disabled=True,
                                layout=layout, **paging)


def label(a):
    return f"A{a['id']:05d} - {a['full_name']} (born {a['dob']})"


def csv_file(records):
    """CSV with text that spreadsheets would run as a formula made harmless."""
    def safe(v):
        return "'" + v if isinstance(v, str) and v[:1] in ("=", "+", "-", "@") else v
    df = pd.DataFrame([{k: safe(v) for k, v in r.items()} for r in records])
    return io.BytesIO(df.to_csv(index=False).encode("utf-8-sig"))


CARD = {"background": "white", "border-radius": "12px", "padding": "14px 20px 18px", "margin-bottom": "18px",
        "border": "1px solid #e3e9ef", "box-shadow": "0 1px 3px rgba(16, 42, 67, .07)"}


def card(*parts, **kw):
    parts = [pn.pane.HTML(f"<h3 style='margin:4px 0 8px;font-size:17px;color:#102a43'>{x[4:]}</h3>")
             if isinstance(x, str) and x.startswith("### ") else x for x in parts]
    return pn.Column(*parts, styles=CARD, **kw)


def gap():
    return pn.Spacer(width=18, height=1, sizing_mode="fixed")


def icon(path):
    """Line icons drawn here, so that no icon font is downloaded."""
    return ("<svg xmlns='http://www.w3.org/2000/svg' width='20' height='20' viewBox='0 0 24 24' fill='none' "
            f"stroke='currentColor' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round'>{path}</svg>")


ICONS = {
    "Overview": "<path d='M4 11l8-7 8 7v9h-5v-6H9v6H4z'/>",
    "Graphs": "<path d='M4 4v16h16M8 16v-4M12 16V8M16 16v-6'/>",
    "Admit a patient": "<circle cx='10' cy='8' r='4'/><path d='M3 20c0-4 3-6 7-6 2 0 4 .6 5 1.6M18 14v6M15 17h6'/>",
    "Import from Excel": "<path d='M12 4v11M8 11l4 4 4-4M4 19h16'/>",
    "Patients": "<circle cx='9' cy='8' r='3.5'/><path d='M3 20c0-4 2.500-6 6-6s6 2 6 6M16 5a3.500 3.500 0 010 6.500M18 14.500c2 .8 3 2.700 3 5.500'/>",
    "Fees and invoices": "<path d='M6 3h12v18l-3-2-3 2-3-2-3 2zM9 8h6M9 12h6'/>",
    "Check an invoice": "<path d='M6 3h9l4 4v14H6zM9.500 14l2 2 4-4.500'/>",
    "Traceability": "<path d='M9 15l6-6M11 6l1-1a4 4 0 016 6l-1 1M13 18l-1 1a4 4 0 01-6-6l1-1'/>",
    "Prices and settings": "<path d='M4 7h9M17 7h3M4 17h3M11 17h9'/><circle cx='15' cy='7' r='2'/><circle cx='9' cy='17' r='2'/>",
    "beds": "<path d='M3 6v13M3 15h18v4M21 15v-2a3 3 0 00-3-3h-8v5'/><circle cx='6.500' cy='11.500' r='1.500'/>",
    "pulse": "<path d='M3 12h4l2-6 4 12 2-6h6'/>",
    "money": "<rect x='3' y='6' width='18' height='12' rx='2'/><circle cx='12' cy='12' r='2.500'/>",
}

# ---------------------------------------------------------------- Overview
numbers = pn.pane.HTML()
ward_table = table(paged=False, layout="fit_data_stretch")
severity_table = table(paged=False)
demo_btn = pn.widgets.Button(name="Load demo patients", button_type="primary", width=200)
demo_box = pn.Column(pn.pane.Markdown("No patients yet. Admit one, or load four invented patients to look around."),
                     demo_btn)
demo_btn.on_click(lambda e: attempt(lambda: db.load_demo(USER), "Demo patients loaded."))
demo_box.styles = CARD
beds_chart = pn.Column()
overview = pn.Column(numbers, demo_box, beds_chart,
                     pn.Row(card("### Beds by ward", ward_table),
                            gap(),
                            card("### Current patients by severity", severity_table)))

# ------------------------------------------------- Admit (WHO CRF Module 1)
NEW = "New patient"
record = pn.widgets.Select(name="Patient record", options={NEW: None})
name = pn.widgets.TextInput(name="Full name *")
dob = pn.widgets.DatePicker(name="Date of birth *", start=date(1900, 1, 1), end=date.today())
sex = pn.widgets.Select(name="Sex at birth", options=["Female", "Male", "Not specified"])
phone = pn.widgets.TextInput(name="Phone")
residence = pn.widgets.Select(name="Place of residence")
new_patient = pn.Column(pn.Row(name, dob), pn.Row(sex, phone, residence))
admitted = pn.widgets.DatePicker(name="Admission date *", value=date.today())
onset = pn.widgets.DatePicker(name="Symptom onset")
covid = pn.widgets.Select(name="COVID-19 status", options=db.COVID_STATUS)
ward = pn.widgets.Select(name="Ward *")
coverage = pn.widgets.IntInput(name="Insurance or programme cover (%)", value=0, start=0, end=100)
worker = pn.widgets.Select(name="Health-care worker", options=db.YNU)
pregnant = pn.widgets.Select(name="Pregnant", options=db.YNU + ["Not applicable"])
vaccinated = pn.widgets.Select(name="COVID-19 vaccine received", options=db.YNU)
temp = pn.widgets.FloatInput(name="Temperature (C)", value=None, start=25, end=45, step=0.1)
heart = pn.widgets.IntInput(name="Heart rate (per min)", value=None, start=0, end=300)
resp = pn.widgets.IntInput(name="Breathing rate (per min)", value=None, start=0, end=120)
spo2 = pn.widgets.IntInput(name="Oxygen saturation SpO2 (%)", value=None, start=0, end=100)
systolic = pn.widgets.IntInput(name="Systolic BP (mmHg)", value=None, start=0, end=300)
diastolic = pn.widgets.IntInput(name="Diastolic BP (mmHg)", value=None, start=0, end=200)
oxygen = pn.widgets.Checkbox(name="SpO2 was measured while on oxygen")
pneumonia = pn.widgets.Checkbox(name="Clinical signs of pneumonia")
distress = pn.widgets.Checkbox(name="Severe respiratory distress")
critical = pn.widgets.Checkbox(name="ARDS, sepsis, septic shock, or needs life support")
symptoms = pn.widgets.MultiChoice(name="Symptoms on admission", options=db.SYMPTOMS)
conditions = pn.widgets.MultiChoice(name="Existing conditions", options=db.CONDITIONS)
hint = pn.pane.Alert("", alert_type="info")
severity = pn.widgets.RadioButtonGroup(name="Severity", options=db.SEVERITIES, value=None,
                                   button_type="primary", button_style="outline", stylesheets=[ACTIVE])
admit_btn = pn.widgets.Button(name="Admit patient", button_type="primary", width=200)
PATIENT_DOB = {}
FORM = [name, phone, dob, sex, onset, covid, coverage, worker, pregnant, vaccinated, temp, heart, resp,
        spo2, systolic, diastolic, oxygen, pneumonia, distress, critical, symptoms, conditions]
DEFAULTS = [w.value for w in FORM]


def update_hint(*_):
    born = PATIENT_DOB.get(record.value) or iso(dob.value)
    if not born:
        hint.object = "Enter the date of birth and vital signs to see a suggested severity."
        return
    level, why = db.suggest_severity(db.age_on(born, date.today().isoformat()), spo2.value, oxygen.value,
                                     resp.value, distress.value, pneumonia.value, critical.value)
    hint.object = f"**Suggested severity: {level}** ({why}). A clinician must choose the severity below."


def on_record(event):
    new_patient.visible = event.new is None
    update_hint()


record.param.watch(on_record, "value")
for w in (dob, spo2, oxygen, resp, distress, pneumonia, critical):
    w.param.watch(update_hint, "value")


def do_admit(_):
    def save():
        if severity.value is None:
            raise ValueError("Choose the severity.")
        patient = {"id": record.value} if record.value else {
            "full_name": name.value_input or name.value, "dob": iso(dob.value),
            "sex": sex.value, "phone": phone.value, "residence": residence.value}
        form = {"health_worker": worker.value, "pregnant": pregnant.value, "vaccinated": vaccinated.value,
                "temperature_c": temp.value, "heart_rate": heart.value, "breathing_rate": resp.value,
                "spo2": spo2.value, "spo2_on_oxygen": oxygen.value, "systolic_bp": systolic.value,
                "diastolic_bp": diastolic.value, "pneumonia": pneumonia.value,
                "respiratory_distress": distress.value, "critical_signs": critical.value,
                "symptoms": symptoms.value, "conditions": conditions.value}
        db.admit(USER, patient, {"admitted": iso(admitted.value), "onset": iso(onset.value),
                                 "covid_status": covid.value, "severity": severity.value,
                                 "coverage_pct": coverage.value or 0, "ward_id": ward.value}, form)
    if attempt(save, "Patient admitted."):
        record.value = None
        for w, v in zip(FORM, DEFAULTS):
            w.value = v
        severity.value = None
        admitted.value = date.today()
        residence.value = None


admit_btn.on_click(do_admit)
admit_tab = pn.Column(
    card("### 1. Patient", record, new_patient),
    card("### 2. Admission", pn.Row(admitted, onset, covid), pn.Row(ward, coverage),
         pn.Row(worker, pregnant, vaccinated)),
    card("### 3. Vital signs", pn.Row(temp, heart, resp), pn.Row(spo2, systolic, diastolic),
         pn.Row(oxygen, pneumonia), pn.Row(distress, critical)),
    card("### 4. Symptoms and severity", pn.Row(symptoms, conditions), hint, "**Severity (required)**", severity,
         admit_btn),
    max_width=1050)

# ------------------------------------------------------------- Excel import
files = pn.widgets.FileInput(accept=".xlsx", multiple=True)
import_btn = pn.widgets.Button(name="Load patients", button_type="primary", width=200)
import_result = pn.pane.HTML()


def do_import(_):
    if not files.value:
        pn.state.notifications.error("Choose one or more Excel files first.")
        return
    names = files.filename if isinstance(files.filename, list) else [files.filename]
    data = files.value if isinstance(files.value, list) else [files.value]
    out = []
    import_btn.loading = True
    try:
        for title, content in sorted(zip(names, data)):
            try:
                added, skipped, problems = importer.load(USER, content)
            except ValueError as err:
                added, skipped, problems = 0, 0, [str(err)]
            if problems:
                more = f"<li>and {len(problems) - 20} more</li>" if len(problems) > 20 else ""
                out.append(f"<p><b>{escape(title)}</b>: not loaded. Fix these and load it again:</p><ul>"
                           + "".join(f"<li>{escape(p)}</li>" for p in problems[:20]) + more + "</ul>")
            else:
                out.append(f"<p><b>{escape(title)}</b>: {added} admissions added, "
                           f"{skipped} already in the system.</p>")
        import_result.object = "".join(out)
        refresh()
    finally:
        import_btn.loading = False


import_btn.on_click(do_import)
import_tab = card(
    "Choose one or more .xlsx files with a sheet named **Patients**. A file with an error is not loaded at all. "
    "An admission with the same name, birth date and admission date is skipped, so loading a file twice is safe.",
    files, import_btn, import_result, max_width=1000)

# --------------------------------------- Patients (WHO CRF Modules 2 and 3)
search = pn.widgets.TextInput(name="Search name or admission number")
show = pn.widgets.RadioButtonGroup(options=["Currently admitted", "All admissions"],
                               button_type="primary", button_style="outline", stylesheets=[ACTIVE])
patient_table = table(layout="fit_data_stretch")
export = pn.widgets.FileDownload(label="Download de-identified CSV", filename="covid_admissions.csv",
                                 button_type="default", width=260)
open_case = pn.widgets.Select(name="Admitted patient")
details = pn.pane.HTML()
move_ward = pn.widgets.Select(name="New ward")
move_day = pn.widgets.DatePicker(name="Transfer date", value=date.today())
move_sev = pn.widgets.Select(name="Severity now", options=db.SEVERITIES)
move_btn = pn.widgets.Button(name="Transfer", button_type="primary", width=160)
out_day = pn.widgets.DatePicker(name="Discharge date", value=date.today())
outcome = pn.widgets.Select(name="Outcome", options=db.OUTCOMES)
out_notes = pn.widgets.TextAreaInput(name="Notes", height=80)
out_ok = pn.widgets.Checkbox(name="I checked the outcome. It cannot be changed here.")
out_btn = pn.widgets.Button(name="Discharge", button_type="danger", width=160)


def do_discharge(_):
    def save():
        if not out_ok.value:
            raise ValueError("Tick the box to confirm the outcome.")
        db.discharge(USER, open_case.value, iso(out_day.value), outcome.value,
                     out_notes.value_input or out_notes.value)
    if attempt(save, "Patient discharged."):
        out_ok.value, out_notes.value = False, ""


def show_details(*_):
    a = CASES.get(open_case.value)
    if not a:
        details.object = "<p>No patient is currently admitted.</p>"
        return
    move_sev.value = a["severity"]
    f = json.loads(a["form"])

    def val(key):
        v = f.get(key)
        if isinstance(v, list):
            v = ", ".join(v)
        return "not recorded" if v in (None, "") else escape(str(v))
    details.object = (
        f"<p><b>{escape(a['full_name'])}</b>, {db.age_on(a['dob'], date.today().isoformat())} years, "
        f"{escape(a['sex'])}. Now in {escape(a['ward'])}. Admitted {a['admitted']}. {escape(a['severity'])}, "
        f"{escape(a['covid_status'])}.<br>On admission: SpO2 {val('spo2')}, temperature {val('temperature_c')}, "
        f"breathing rate {val('breathing_rate')}.<br>Symptoms: {val('symptoms')}.<br>"
        f"Conditions: {val('conditions')}.</p>")


open_case.param.watch(show_details, "value")
move_btn.on_click(lambda e: attempt(lambda: db.transfer(USER, open_case.value, move_ward.value,
                                                       iso(move_day.value), move_sev.value),
                                    "Patient transferred."))
out_btn.on_click(do_discharge)
patients_tab = pn.Column(
    card(pn.Row(search, pn.Column(pn.pane.HTML("Show", margin=(5, 10, 0, 10)), show)), patient_table, export),
    card("### Update an admitted patient", open_case, details),
    pn.Row(card("### Transfer ward or ICU", move_ward, move_day, move_sev, move_btn),
           gap(),
           card("### Discharge", out_day, outcome, out_notes, out_ok, out_btn)))


def deidentified():
    out = []
    for a in db.admissions():
        f = json.loads(a["form"])
        out.append({"admission": f"A{a['id']:05d}", "age": db.age_on(a["dob"], a["admitted"]),
                    "sex": a["sex"], "admitted": a["admitted"], "onset": a["onset"],
                    "covid_status": a["covid_status"], "severity": a["severity"], "ward": a["ward"],
                    "discharged": a["discharged"], "outcome": a["outcome"],
                    **{k: "; ".join(v) if isinstance(v, list) else v for k, v in f.items()}})
    return csv_file(out)


export.callback = deidentified

# -------------------------------------------------------------------- Fees
fee_case = pn.widgets.Select(name="Admission")
bill = pn.pane.HTML()
service = pn.widgets.Select(name="Service")
qty = pn.widgets.IntInput(name="Quantity", value=1, start=1, end=1000)
charge_day = pn.widgets.DatePicker(name="Date", value=date.today())
charge_btn = pn.widgets.Button(name="Add charge", button_type="primary", width=160)
amount = pn.widgets.FloatInput(name=f"Amount ({CUR})", value=None, start=0, step=0.01)
method = pn.widgets.Select(name="Method", options=db.METHODS)
reference = pn.widgets.TextInput(name="Receipt or reference (never a card number)")
pay_btn = pn.widgets.Button(name="Record payment", button_type="primary", width=160)
void_pick = pn.widgets.Select(name="Entry to void")
void_btn = pn.widgets.Button(name="Void entry", button_type="danger", width=160)
invoice_dl = pn.widgets.FileDownload(label="Download invoice (PDF)", filename="invoice.pdf", width=220,
                                     button_type="primary", stylesheets=[FILLED])
bulk_which = pn.widgets.Select(name="Admissions", options={"Finished stays": "done", "Still admitted": "open", "All": "all"})
bulk_count = pn.widgets.IntInput(name="How many, newest first", value=20, start=1, end=200)
bulk_dl = pn.widgets.FileDownload(label="Download invoices (ZIP)", filename="invoices.zip", width=260,
                                  button_type="primary", stylesheets=[FILLED])


def invoice_html(inv):
    a = inv["admission"]
    cell = "style='text-align:right'"
    body = "".join(f"<tr><td>{x['day']}</td><td>{escape(x['item'])}</td><td {cell}>{x['qty']}</td>"
                   f"<td {cell}>{db.money(x['unit'])}</td><td {cell}>{db.money(x['qty'] * x['unit'])}</td></tr>"
                   for x in inv["lines"])
    paid = "".join(f"<tr><td>{p['day']}</td><td colspan='3'>Payment, {escape(p['method'])} "
                   f"{escape(p['reference'])}</td><td {cell}>-{db.money(p['amount'])}</td></tr>"
                   for p in inv["payments"])
    sums = [("Total", inv["total"]), (f"Insurance or programme ({a['coverage_pct']}%)", -inv["covered"]),
            ("Patient share", inv["due"])]

    def line(t, v):
        return f"<tr><td colspan='4'><b>{t}</b></td><td {cell}><b>{db.money(v)}</b></td></tr>"
    state = f"discharged {a['discharged']}" if a["discharged"] else "still admitted, interim bill"
    return (f"<p><b>A{a['id']:05d} {escape(a['full_name'])}</b><br>Admitted {a['admitted']}, {state}. "
            f"All amounts in {escape(CUR)}.</p>"
            "<table class='bill' style='width:100%;border-collapse:collapse' cellpadding='6'>"
            f"<tr><th align='left'>Date</th><th align='left'>Item</th><th {cell}>Qty</th><th {cell}>Price</th>"
            f"<th {cell}>Amount</th></tr>{body}{''.join(line(*s) for s in sums)}{paid}"
            f"{line('Balance due' if inv['balance'] >= 0 else 'Credit to patient', abs(inv['balance']))}</table>")


def invoice_file():
    number, pdf = db.issue_invoice(USER, fee_case.value, invoice_pdf.render)
    invoice_dl.filename = f"{number}.pdf"
    return io.BytesIO(pdf)


def bulk_file():
    wanted = [a for a in CASES.values() if bulk_which.value == "all" or bool(a["discharged"]) == (bulk_which.value == "done")]
    if not wanted:
        raise ValueError("No admissions match.")
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for a in wanted[:bulk_count.value or 20]:
            number, pdf = db.issue_invoice(USER, a["id"], invoice_pdf.render)
            z.writestr(f"{number}_A{a['id']:05d}.pdf", pdf)
    out.seek(0)
    return out


def bulk_ready(*_):
    n = sum(bulk_which.value == "all" or bool(a["discharged"]) == (bulk_which.value == "done") for a in CASES.values())
    n = min(n, bulk_count.value or 20)
    bulk_dl.label, bulk_dl.disabled = f"Download {n} invoice{'' if n == 1 else 's'} (ZIP)", not n


def show_bill(*_):
    chosen = fee_case.value is not None
    for w in (charge_btn, pay_btn, invoice_dl):
        w.disabled = not chosen
    if not chosen:
        bill.object, void_pick.options = "<p>No admissions yet.</p>", {}
        return
    inv = db.invoice(fee_case.value)
    bill.object = invoice_html(inv)
    void_pick.options = {
        **{f"Charge {c['day']}: {c['item']} x{c['qty']} ({db.money(c['qty'] * c['unit'])})": ("charges", c["id"])
           for c in inv["charges"]},
        **{f"Payment {p['day']}: {db.money(p['amount'])} {p['method']}": ("payments", p["id"])
           for p in inv["payments"]}}


def do_void(_):
    kind, row = void_pick.value or ("charges", -1)
    attempt(lambda: db.void(USER, kind, row), "Entry voided.")


def do_pay(_):
    if attempt(lambda: db.add_payment(USER, fee_case.value, amount.value, method.value, reference.value),
               "Payment recorded."):
        amount.value, reference.value = None, ""


fee_case.param.watch(show_bill, "value")
charge_btn.on_click(lambda e: attempt(lambda: db.add_charge(USER, fee_case.value, service.value, qty.value,
                                                           iso(charge_day.value)), "Charge added."))
pay_btn.on_click(do_pay)
void_btn.on_click(do_void)
invoice_dl.callback = invoice_file
bulk_dl.callback = bulk_file
bulk_which.param.watch(bulk_ready, "value")
bulk_count.param.watch(bulk_ready, "value")
fees_tab = pn.Column(
    card(fee_case),
    pn.Row(pn.Column(card("### Bill", bill, invoice_dl),
                     card("### Many invoices at once", "Makes one PDF per admission and records each one, so the "
                          "PDFs can be checked on the **Check an invoice** page.", pn.Row(bulk_which, bulk_count), bulk_dl),
                     min_width=400),
           gap(),
           pn.Column(card("### Add a charge", service, pn.Row(qty, charge_day), charge_btn),
                     card("### Record a payment", pn.Row(amount, method), reference, pay_btn),
                     card("### Correct a mistake", void_pick, void_btn, visible=USER == "admin"), max_width=460)))

# ----------------------------------------------------- Prices and settings
fee_table = table()
f_name = pn.widgets.TextInput(name="Name (an existing name updates its price)")
f_kind = pn.widgets.Select(name="Type", options={"Service": "service", "Ward, per day": "ward"})
f_price = pn.widgets.FloatInput(name=f"Price ({CUR})", value=0, start=0, step=0.01)
f_beds = pn.widgets.IntInput(name="Beds", value=0, start=0)
f_icu = pn.widgets.Checkbox(name="Intensive care")
f_btn = pn.widgets.Button(name="Save price", button_type="primary", width=160)
ward_only = pn.Row(f_beds, f_icu, visible=False)
f_kind.param.watch(lambda e: ward_only.param.update(visible=e.new == "ward"), "value")
f_btn.on_click(lambda e: attempt(lambda: db.save_fee(USER, f_name.value_input or f_name.value, f_kind.value,
                                                     f_price.value or 0, f_beds.value, f_icu.value), "Price saved."))
s_facility = pn.widgets.TextInput(name="Facility name", value=CONF["facility"])
s_currency = pn.widgets.TextInput(name="Currency code", value=CUR, max_length=5)
s_btn = pn.widgets.Button(name="Save settings", button_type="primary", width=160)
s_btn.on_click(lambda e: attempt(lambda: db.save_settings(USER, s_facility.value, s_currency.value),
                                 "Saved. Reload the page to see it everywhere."))
is_admin = USER == "admin"
place_table = table()
p_name = pn.widgets.TextInput(name="Place")
p_lat = pn.widgets.FloatInput(name="Latitude", value=None, step=0.01)
p_lon = pn.widgets.FloatInput(name="Longitude", value=None, step=0.01)
p_btn = pn.widgets.Button(name="Save place", button_type="primary", width=160)
p_btn.on_click(lambda e: attempt(lambda: db.save_place(USER, p_name.value_input or p_name.value, p_lat.value,
                                                       p_lon.value), "Place saved."))
settings_tab = pn.Column(
    card("### Prices", "The prices installed with the app are samples. New prices apply to new charges and "
         "new ward stays; existing bills keep the price they started with.", fee_table),
    pn.Column(card("### Add or update a price", f_name, pn.Row(f_kind, f_price), ward_only, f_btn),
              card("### Facility", pn.Row(s_facility, s_currency), s_btn),
              card("### Places for the map", "The list starts with French cities as samples.",
                   pn.Row(p_name, p_lat, p_lon), p_btn, place_table), visible=is_admin))

# ------------------------------------------------------------------ Graphs
ALL = "All"
g_show = pn.widgets.Select(name="Graph", options={"All graphs": "All graphs", **{f"{t} ({g[0].lower()})": t for t, g in charts.GRAPHS.items()}})
g_period = pn.widgets.Select(name="Admitted", options={"Any time": None, "Last 7 days": 7, "Last 30 days": 30,
                                                       "Last 90 days": 90})
g_ward = pn.widgets.Select(name="Ward", options=[ALL])
g_severity = pn.widgets.Select(name="Severity", options=[ALL] + db.SEVERITIES)
g_sex = pn.widgets.Select(name="Sex", options=[ALL, "Female", "Male", "Not specified"])
g_count = pn.pane.Markdown()
g_area = pn.Column()


def graph_data():
    return {"wards": [w["name"] for w in db.rows("SELECT name FROM fees WHERE kind='ward' ORDER BY id")],
            "stays": db.rows("SELECT s.*,f.name ward FROM stays s JOIN fees f ON f.id=s.ward_id "
                             "ORDER BY s.admission_id,s.id"),
            "places": {p["name"]: (p["lat"], p["lon"]) for p in db.rows("SELECT * FROM places")}, "currency": CUR}


def graph_card(title, rows, data, height=None):
    """One graph with its description on the left."""
    kind, draw, about, reading, fact = charts.GRAPHS[title]
    drawn = draw(rows, **data)
    if drawn is None:
        drawn = pn.pane.Markdown("No data recorded for this graph.")
    elif height and hasattr(drawn, "toolbar"):
        drawn.height = height
    text = pn.pane.HTML(
        f"<div style='font-size:14px;line-height:1.5;color:#334155'>"
        f"<span style='background:#e3f1f7;color:#0b5a7e;border-radius:20px;padding:3px 11px;font-size:12px'>{kind}</span>"
        f"<h3 style='margin:12px 0 6px;font-size:18px;line-height:1.3;color:#102a43'>{escape(title)}</h3>"
        f"<p style='margin:0 0 12px'>{escape(about)}</p>"
        f"<p style='margin:0 0 12px'><b>How to read it</b><br>{escape(reading)}</p>"
        f"<p style='margin:0;border-top:1px solid #e3e9ef;padding-top:12px;color:#102a43'><b>In this selection</b><br>"
        f"{escape(fact(rows))}</p></div>", min_width=250, max_width=250, margin=(5, 24, 5, 0))
    return pn.Row(text, drawn, styles=CARD)


def show_graphs(*_):
    if PAGE["now"] == "Overview":
        beds_chart.objects = [graph_card("Occupied beds by ward", charts.frame(CASES.values()), graph_data(), 300)
                              ] if CASES else []
    if PAGE["now"] != "Graphs":
        return
    start = (date.today() - timedelta(days=g_period.value - 1)).isoformat() if g_period.value else ""
    chosen = [a for a in CASES.values() if a["admitted"] >= start and g_ward.value in (ALL, a["ward"])
              and g_severity.value in (ALL, a["severity"]) and g_sex.value in (ALL, a["sex"])]
    g_count.object = (f"**{len(chosen)}** of {len(CASES)} admissions. Ward means the patient's latest ward. "
                      "Point at a graph for details; use the tools above it to zoom or save a picture.")
    if not chosen:
        g_area.objects = [card("No admissions match. Change the menus above, or load patients first.")]
        return
    rows, data, one = charts.frame(chosen), graph_data(), g_show.value != "All graphs"
    g_area.objects = [graph_card(t, rows, data, 520 if one else 330)
                      for t in ([g_show.value] if one else charts.GRAPHS)]


for w in (g_show, g_period, g_ward, g_severity, g_sex):
    w.param.watch(show_graphs, "value")
graphs_tab = pn.Column(card(pn.Row(g_show, g_period, g_ward, g_severity, g_sex), g_count), g_area)

# ------------------------------------------------------------ Traceability
verify_btn = pn.widgets.Button(name="Verify all records", button_type="primary", width=200)
verify_out = pn.pane.Alert("Nothing checked yet.", alert_type="light")
pdf_in = pn.widgets.FileInput(accept=".pdf", multiple=True)
pdf_out = pn.pane.HTML("<p style='color:#52606d'>No file checked yet.</p>")
b_ref = pn.widgets.Select(name="Record", options=[ALL])
b_action = pn.widgets.Select(name="Action", options=[ALL])
block_table = table(layout="fit_data_stretch")


def do_verify(_):
    count, problems, last = db.verify_ledger()
    if problems:
        verify_out.alert_type = "danger"
        verify_out.object = (f"**{len(problems)} problem(s) found in {count} blocks.**\n\n"
                             + "\n".join(f"- {escape(p)}" for p in problems[:20]))
    else:
        verify_out.alert_type = "success"
        verify_out.object = (f"**All {count} blocks and their records match.** Last block: {count - 1}. "
                             f"Its fingerprint: `{last}`. Write it down elsewhere to compare later.")


CHECKED = []
report_dl = pn.widgets.FileDownload(label="Download check report (PDF)", filename="invoice_check_report.pdf", width=260,
                                    button_type="primary", stylesheets=[FILLED], visible=False)
report_dl.callback = lambda: io.BytesIO(invoice_pdf.report(
    db.settings(), USER, datetime.now().strftime("%Y-%m-%d %H:%M"), CHECKED, db.verify_ledger()))
try_case = pn.widgets.Select(name="Admission")
try_dl = pn.widgets.FileDownload(label="Make invoice (PDF)", filename="invoice.pdf", width=220, button_type="primary",
                                 stylesheets=[FILLED])


def try_file():
    number, pdf = db.issue_invoice(USER, try_case.value, invoice_pdf.render)
    try_dl.filename = f"{number}.pdf"
    return io.BytesIO(pdf)


try_dl.callback = try_file


def check_pdf(event):
    if not event.new:
        return
    names = pdf_in.filename if isinstance(pdf_in.filename, list) else [pdf_in.filename]
    files_in = event.new if isinstance(event.new, list) else [event.new]
    out = []
    CHECKED.clear()
    for title, content in zip(names, files_in):
        found = db.check_invoice(content)
        if found and found["intact"]:
            ink, tint, verdict = "#05603a", "#e4f6ee", "Genuine and unchanged"
            about = (f"{found['number']}, admission A{found['admission_id']:05d}, {found['full_name']}, "
                     f"issued {found['issued']}, block {found['block']}")
        elif found:
            ink, tint, verdict = "#93540a", "#fdf1df", "Record altered"
            about = f"The app issued {found['number']}, but its record no longer matches the ledger"
        else:
            ink, tint, verdict = "#b42318", "#fdeceb", "Not recognised"
            about = "This file was changed, or this app did not issue it"
        out.append(f"<div style='background:{tint};color:{ink};border-radius:8px;padding:11px 14px;margin:0 0 8px'>"
                   f"<b>{verdict}:</b> {escape(title or 'PDF')}<br>{escape(about)}.</div>")
        CHECKED.append({"file": title or "PDF", "verdict": verdict, "about": about, "ok": bool(found and found["intact"]),
                        "sha256": hashlib.sha256(content).hexdigest()})
    pdf_out.object = "".join(out)
    report_dl.visible = True


def show_blocks(*_):
    found = db.rows("SELECT * FROM blocks WHERE (?='All' OR ref=?) AND (?='All' OR action=?) "
                    "ORDER BY idx DESC LIMIT 1000", (b_ref.value, b_ref.value, b_action.value, b_action.value))
    block_table.value = pd.DataFrame(
        [{"Block": b["idx"], "Time": b["at"].replace("T", " "), "User": b["user"], "Action": b["action"],
          "Record": b["ref"], "Detail": b["detail"], "Previous": b["prev_hash"][:12], "Fingerprint": b["hash"][:12]}
         for b in found], columns=["Block", "Time", "User", "Action", "Record", "Detail", "Previous", "Fingerprint"])


verify_btn.on_click(do_verify)
pdf_in.param.watch(check_pdf, "value")
b_ref.param.watch(show_blocks, "value")
b_action.param.watch(show_blocks, "value")
check_tab = pn.Column(card("### Choose an invoice PDF to check that it is genuine and unchanged.",
                 "Only the original PDF files that this app made are recognised. You can choose several. A scan, a photo, a "
                 "re-saved copy or an Excel file cannot be checked.", pdf_in, pdf_out, report_dl),
    card("### No PDF yet? Make one here", "Choose an admission and save its invoice. Then choose that file above.",
         try_case, try_dl), max_width=1000)
trace_tab = pn.Column(
    card("### Check every record", "Every change is written to a chain of blocks. Each block holds the fingerprint of the one "
    "before it, so a later change to a block or a record shows up here. The chain is kept on this computer; it is not "
    "a public blockchain.", verify_btn, verify_out),
    card("### Blocks", pn.Row(b_ref, b_action), block_table))

CASES = {}


def keep(widget, options):
    """Replace a menu's options without losing the current choice."""
    old = widget.value
    values = list(options.values())
    widget.param.update(options=options, value=old if old in values else (values[0] if values else None))


def show_patients(*_):
    q = search.value_input.strip().lower()
    found = [a for a in CASES.values() if (show.value == "All admissions" or not a["discharged"])
             and q in label(a).lower()]
    ended = ["Discharged", "Outcome"] if show.value == "All admissions" else []
    patient_table.value = pd.DataFrame(
        [{"No.": f"A{a['id']:05d}", "Name": a["full_name"], "Age": db.age_on(a["dob"], date.today().isoformat()),
          "Admitted": a["admitted"], "Ward": a["ward"], "COVID-19": a["covid_status"], "Severity": a["severity"],
          "Discharged": a["discharged"] or "", "Outcome": a["outcome"] or "",
          f"Balance ({CUR})": db.money(a["balance"])} for a in found],
        columns=["No.", "Name", "Age", "Admitted", "Ward", "COVID-19", "Severity", *ended,
                 f"Balance ({CUR})"])


search.param.watch(show_patients, "value_input")
show.param.watch(show_patients, "value")


def refresh(*_):
    CASES.clear()
    CASES.update({a["id"]: a for a in db.admissions()})
    current = [a for a in CASES.values() if not a["discharged"]]
    fees = db.rows("SELECT * FROM fees ORDER BY kind DESC, id")
    wards = [f for f in fees if f["kind"] == "ward"]
    used = {w["name"]: sum(a["ward"] == w["name"] for a in current) for w in wards}
    icu = sum(used[w["name"]] for w in wards if w["icu"])
    owed = sum(max(a["balance"], 0) for a in CASES.values())
    tiles = [("Currently admitted", len(current), "beds", "#0b6e99", "#e3f1f7"),
             ("In intensive care", icu, "pulse", "#b42318", "#fdeceb"),
             ("Free beds", sum(max(w["beds"] - used[w["name"]], 0) for w in wards), "beds", "#067647", "#e4f6ee"),
             ("Admitted today", sum(a["admitted"] == date.today().isoformat() for a in CASES.values()),
              "Admit a patient", "#5b3cc4", "#eeeafc"),
             (f"Patients owe ({CUR})", db.money(owed), "money", "#93540a", "#fdf1df")]
    numbers.object = "<div style='display:flex;flex-wrap:wrap;gap:16px;margin-bottom:18px'>" + "".join(
        f"<div style='flex:1;min-width:165px;padding:16px 18px;background:white;border:1px solid #e3e9ef;"
        f"border-radius:12px;box-shadow:0 1px 3px rgba(16,42,67,.07);display:flex;gap:14px;align-items:center'>"
        f"<span style='display:inline-flex;padding:10px;border-radius:10px;color:{ink};background:{tint}'>{icon(ICONS[i])}</span>"
        f"<div><div style='font-size:13px;color:#52606d'>{escape(t)}</div>"
        f"<div style='font-size:25px;font-weight:650;color:#102a43;white-space:nowrap'>{v}</div></div></div>"
        for t, v, i, ink, tint in tiles) + "</div>"
    demo_box.visible = not CASES
    ward_table.value = pd.DataFrame([{"Ward": w["name"], "Occupied": used[w["name"]], "Beds": w["beds"],
                                      "Free": w["beds"] - used[w["name"]]} for w in wards])
    severity_table.value = pd.DataFrame([{"Severity": s, "Patients": sum(a["severity"] == s for a in current)}
                                         for s in db.SEVERITIES])
    people = db.rows("SELECT * FROM patients ORDER BY full_name")
    PATIENT_DOB.clear()
    PATIENT_DOB.update({p["id"]: p["dob"] for p in people})
    in_now = {a["patient_id"] for a in current}
    keep(record, {NEW: None, **{f"{p['full_name']} (born {p['dob']}, P{p['id']:05d})": p["id"]
                                for p in people if p["id"] not in in_now}})
    beds = {f"{w['name']} ({w['beds'] - used[w['name']]} free)": w["id"] for w in wards}
    keep(ward, beds)
    keep(move_ward, beds)
    keep(service, {f"{f['name']} ({db.money(f['price'])})": f["id"] for f in fees if f["kind"] == "service"})
    keep(open_case, {label(a): a["id"] for a in current})
    keep(fee_case, {label(a): a["id"] for a in CASES.values()})
    keep(try_case, fee_case.options)
    try_dl.disabled = not CASES
    move_btn.disabled = out_btn.disabled = not current
    fee_table.value = pd.DataFrame([{"Name": f["name"], "Type": "Ward, per day" if f["kind"] == "ward" else "Service",
                                     f"Price ({CUR})": db.money(f["price"]),
                                     "Beds": f["beds"] if f["kind"] == "ward" else ""} for f in fees])
    places = db.rows("SELECT * FROM places ORDER BY name")
    keep(residence, {"Not recorded": None, **{p["name"]: p["name"] for p in places}})
    names = [ALL] + [w["name"] for w in wards]
    keep(g_ward, dict(zip(names, names)))
    if is_admin:
        place_table.value = pd.DataFrame(places, columns=["name", "lat", "lon"]).rename(
            columns={"name": "Place", "lat": "Latitude", "lon": "Longitude"})
        for menu, column in ((b_ref, "ref"), (b_action, "action")):
            found = [ALL] + [x["v"] for x in db.rows(f"SELECT DISTINCT {column} v FROM blocks WHERE {column}<>'' ORDER BY v")]
            keep(menu, dict(zip(found, found)))
        show_blocks()
    show_patients()
    show_details()
    show_bill()
    bulk_ready()
    show_graphs()


# -------------------------------------------------------------- Navigation
# group: (page, short name in the address, content, line under the title)
MENU = {
    "Dashboard": [("Overview", "overview", overview, "Beds, severity and open bills right now."),
                  ("Graphs", "graphs", graphs_tab, "Choose a graph and filter it with the menus.")],
    "Patients": [("Admit a patient", "admit", admit_tab, "Record a new admission, step by step."),
                 ("Import from Excel", "import", import_tab, "Load many admissions at once."),
                 ("Patients", "patients", patients_tab, "Find patients, move them between wards or discharge them.")],
    "Billing": [("Fees and invoices", "fees", fees_tab, "Add charges and payments, and download the invoice."),
                ("Check an invoice", "check", check_tab, "Find out whether an invoice PDF is genuine.")],
    "Control": ([("Traceability", "traceability", trace_tab, "See every change and check that nothing was altered.")]
                if is_admin else [])
    + [("Prices and settings", "settings", settings_tab, "Prices, wards, facility details and map places.")],
}
PAGES = {p[0]: p for group in MENU.values() for p in group}
LINKS = {p[1]: p[0] for p in PAGES.values()}
PAGE = {"now": "Overview"}
LINK = """:host {margin: 1px 0;}
:host .bk-btn, :host .bk-btn:hover, :host .bk-btn:focus {display: flex; justify-content: flex-start; align-items: center;
 gap: 11px; width: 100%; padding: 9px 12px; border: 0; border-radius: 8px; box-shadow: none; font-size: 14.5px; text-align: left;
 background: transparent !important; color: #334155 !important;}
:host .bk-btn:hover {background: #e3e9ef !important;}
:host .bk-btn:focus-visible {outline: 2px solid #0b6e99;}"""
CHOSEN = LINK + """
:host .bk-btn, :host .bk-btn:hover, :host .bk-btn:focus {background: #0b6e99 !important; color: white !important; font-weight: 600;}"""
title_bar = pn.pane.HTML(margin=(4, 0, 14, 0))
page_area = pn.Column()
links, sidebar = {}, []
for group, items in MENU.items():
    sidebar.append(pn.pane.HTML(f"<div style='font-size:12px;font-weight:600;color:#66788a;padding:10px 12px 2px'>{group}</div>",
                                margin=0))
    for page, *_ in items:
        links[page] = pn.widgets.Button(name=page, icon=icon(ICONS[page]), icon_size="20px", stylesheets=[LINK], margin=(1, 0))
        links[page].on_click(lambda e, page=page: go(page))
        sidebar.append(links[page])


def go(page):
    before, PAGE["now"] = PAGE["now"], page
    _, address, content, line = PAGES[page]
    links[before].stylesheets, links[page].stylesheets = [LINK], [CHOSEN]
    title_bar.object = (f"<h1 style='margin:0;font-size:25px;color:#102a43'>{page}</h1>"
                        f"<div style='font-size:15px;color:#52606d;margin-top:3px'>{line}</div>")
    refresh()
    page_area.objects = [content]
    if pn.state.location and pn.state.location.hash != "#" + address:
        pn.state.location.hash = "#" + address


def follow_address(*_):
    page = LINKS.get((pn.state.location.hash or "").lstrip("#"))
    if page and page != PAGE["now"]:
        go(page)


go(LINKS.get((pn.state.location.hash or "").lstrip("#"), "Overview") if pn.state.location else "Overview")
update_hint()
if pn.state.location:
    pn.state.location.param.watch(follow_address, "hash")
pn.template.FastListTemplate(
    title=CONF["facility"], accent="#0b6e99", header_background="#0b4f6c", background_color="#f4f7fa", main_layout=None,
    font_url="", theme_toggle=False, sidebar=sidebar, sidebar_width=250, main_max_width="1500px",
    header=[pn.pane.HTML(f"<div style='text-align:right;color:white'>Signed in as <b>{escape(USER)}</b> &nbsp; "
                         "<a href='/logout' style='color:white'>Sign out</a></div>")],
    main=[title_bar, page_area,
          pn.pane.HTML("<small style='color:#52606d'>Admission, ICU and outcome fields are modelled on the WHO COVID-19 "
                       "case report form. This is not a WHO product or a certified medical record system.</small>")],
).servable(title="COVID-19 admissions and fees")
