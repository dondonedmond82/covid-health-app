"""COVID-19 patient admissions and fees, a Panel web app."""
import io
import json
from datetime import date
from html import escape

import pandas as pd
import panel as pn

import db
import importer

pn.extension("tabulator", notifications=True, sizing_mode="stretch_width")
db.init()
USER = pn.state.user or "local"
CONF = db.settings()
CUR = CONF["currency"]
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


# ---------------------------------------------------------------- Overview
numbers = pn.pane.HTML()
ward_table = table(paged=False)
severity_table = table(paged=False)
demo_btn = pn.widgets.Button(name="Load demo patients", button_type="primary", width=200)
demo_box = pn.Column(pn.pane.Markdown("No patients yet. Admit one, or load four invented patients to look around."),
                     demo_btn)
demo_btn.on_click(lambda e: attempt(lambda: db.load_demo(USER), "Demo patients loaded."))
overview = pn.Column(numbers, demo_box,
                     pn.Row(pn.Column("### Beds by ward", ward_table),
                            pn.Column("### Current patients by severity", severity_table)))

# ------------------------------------------------- Admit (WHO CRF Module 1)
NEW = "New patient"
record = pn.widgets.Select(name="Patient record", options={NEW: None})
name = pn.widgets.TextInput(name="Full name *")
dob = pn.widgets.DatePicker(name="Date of birth *", start=date(1900, 1, 1), end=date.today())
sex = pn.widgets.Select(name="Sex at birth", options=["Female", "Male", "Not specified"])
phone = pn.widgets.TextInput(name="Phone")
new_patient = pn.Column(pn.Row(name, dob), pn.Row(sex, phone))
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
            "sex": sex.value, "phone": phone.value}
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


admit_btn.on_click(do_admit)
admit_tab = pn.Column(
    "### Patient", record, new_patient,
    "### Admission", pn.Row(admitted, onset, covid), pn.Row(ward, coverage),
    pn.Row(worker, pregnant, vaccinated),
    "### Vital signs", pn.Row(temp, heart, resp), pn.Row(spo2, systolic, diastolic),
    pn.Row(oxygen, pneumonia), pn.Row(distress, critical),
    "### Clinical", pn.Row(symptoms, conditions), hint, "**Severity (required)**", severity, admit_btn,
    max_width=1000)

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
import_tab = pn.Column(
    "### Load patients from Excel",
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
    pn.Row(search, pn.Column("Show", show)), patient_table, export,
    "### Update an admitted patient", open_case, details,
    pn.Row(pn.Column("#### Transfer ward or ICU", move_ward, move_day, move_sev, move_btn),
           pn.Column("#### Discharge", out_day, outcome, out_notes, out_ok, out_btn)))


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
invoice_dl = pn.widgets.FileDownload(label="Download invoice", filename="invoice.html", width=200)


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
    inv = db.invoice(fee_case.value)
    invoice_dl.filename = f"invoice_A{fee_case.value:05d}.html"
    return io.BytesIO((
        "<!doctype html><meta charset='utf-8'><title>Invoice</title><style>body{font:15px sans-serif;"
        "max-width:800px;margin:40px auto}td,th{border-bottom:1px solid #ccc}</style>"
        f"<h1>{escape(CONF['facility'])}</h1><h2>Invoice, {date.today()}</h2>{invoice_html(inv)}").encode())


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
fees_tab = pn.Column(
    fee_case,
    pn.Row(pn.Column(bill, invoice_dl, min_width=420),
           pn.Column("#### Add a charge", service, pn.Row(qty, charge_day), charge_btn,
                     "#### Record a payment", pn.Row(amount, method), reference, pay_btn,
                     "#### Correct a mistake (admin)", void_pick, void_btn, max_width=460)))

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
audit_table = table()
is_admin = USER == "admin"
settings_tab = pn.Column(
    "### Prices", "The prices installed with the app are samples. New prices apply to new charges and "
    "new ward stays; existing bills keep the price they started with.", fee_table,
    pn.Column("#### Add or update a price", f_name, pn.Row(f_kind, f_price), ward_only, f_btn,
              "### Facility", pn.Row(s_facility, s_currency), s_btn,
              "### Activity log", visible=is_admin),
    pn.Column(audit_table, visible=is_admin))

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
    patient_table.value = pd.DataFrame(
        [{"No.": f"A{a['id']:05d}", "Name": a["full_name"], "Age": db.age_on(a["dob"], date.today().isoformat()),
          "Admitted": a["admitted"], "Ward": a["ward"], "COVID-19": a["covid_status"], "Severity": a["severity"],
          "Discharged": a["discharged"] or "", "Outcome": a["outcome"] or "",
          f"Balance ({CUR})": db.money(a["balance"])} for a in found],
        columns=["No.", "Name", "Age", "Admitted", "Ward", "COVID-19", "Severity", "Discharged", "Outcome",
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
    cards = [("Currently admitted", len(current)), ("In intensive care", icu),
             ("Free beds", sum(max(w["beds"] - used[w["name"]], 0) for w in wards)),
             ("Admitted today", sum(a["admitted"] == date.today().isoformat() for a in CASES.values())),
             (f"Patients owe ({CUR})", db.money(owed))]
    numbers.object = "<div style='display:flex;flex-wrap:wrap;gap:12px'>" + "".join(
        f"<div style='flex:1;min-width:150px;padding:14px 18px;border:1px solid #8885;border-radius:8px'>"
        f"<div style='font-size:14px'>{escape(t)}</div><div style='font-size:28px;font-weight:600'>{v}</div></div>"
        for t, v in cards) + "</div>"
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
    move_btn.disabled = out_btn.disabled = not current
    fee_table.value = pd.DataFrame([{"Name": f["name"], "Type": "Ward, per day" if f["kind"] == "ward" else "Service",
                                     f"Price ({CUR})": db.money(f["price"]),
                                     "Beds": f["beds"] if f["kind"] == "ward" else ""} for f in fees])
    if is_admin:
        audit_table.value = pd.DataFrame(db.rows("SELECT at,user,action,detail FROM audit ORDER BY id DESC LIMIT 500"),
                                         columns=["at", "user", "action", "detail"])
    show_patients()
    show_details()
    show_bill()


refresh()
update_hint()
tabs = pn.Tabs(("Overview", overview), ("Admit", admit_tab), ("Import", import_tab), ("Patients", patients_tab),
               ("Fees", fees_tab), ("Prices and settings", settings_tab))
tabs.param.watch(refresh, "active")
pn.template.FastListTemplate(
    title=CONF["facility"], accent="#0b6e99", main_layout=None, font_url="", theme_toggle=False,
    header=[pn.pane.HTML(f"<div style='text-align:right;color:white'>{escape(USER)} &nbsp; "
                         "<a href='/logout' style='color:white'>Sign out</a></div>")],
    main=[tabs, pn.pane.HTML("<small>Admission, ICU and outcome fields are modelled on the WHO COVID-19 case report "
                             "form. This is not a WHO product or a certified medical record system.</small>")],
).servable(title="COVID-19 admissions and fees")
