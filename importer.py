"""Loads patient admissions from an Excel file. A file loads completely or not at all."""
import io
from datetime import date, datetime

from openpyxl import load_workbook

import db

SHEET = "Patients"
MAX_ROWS = 5000
YES_NO = {"yes": True, "no": False, "": False}
# header: (field, type, allowed values or range). A * marks a required column.
COLUMNS = {
    "Full name *": ("full_name", "text", None),
    "Date of birth *": ("dob", "date", None),
    "Sex *": ("sex", "choice", ["Female", "Male", "Not specified"]),
    "Phone": ("phone", "text", None),
    "Admission date *": ("admitted", "date", None),
    "Symptom onset": ("onset", "date", None),
    "COVID-19 status *": ("covid_status", "choice", db.COVID_STATUS),
    "Severity *": ("severity", "choice", db.SEVERITIES),
    "Ward *": ("ward", "text", None),
    "Cover %": ("coverage_pct", "int", (0, 100)),
    "Health-care worker": ("health_worker", "choice", db.YNU),
    "Pregnant": ("pregnant", "choice", db.YNU + ["Not applicable"]),
    "Vaccinated": ("vaccinated", "choice", db.YNU),
    "Temperature (C)": ("temperature_c", "number", (25, 45)),
    "Heart rate": ("heart_rate", "int", (0, 300)),
    "Breathing rate": ("breathing_rate", "int", (0, 120)),
    "SpO2 %": ("spo2", "int", (0, 100)),
    "SpO2 on oxygen": ("spo2_on_oxygen", "flag", None),
    "Systolic BP": ("systolic_bp", "int", (0, 300)),
    "Diastolic BP": ("diastolic_bp", "int", (0, 200)),
    "Pneumonia": ("pneumonia", "flag", None),
    "Severe respiratory distress": ("respiratory_distress", "flag", None),
    "Critical signs": ("critical_signs", "flag", None),
    "Symptoms": ("symptoms", "list", db.SYMPTOMS),
    "Existing conditions": ("conditions", "list", db.CONDITIONS),
    "Discharge date": ("discharged", "date", None),
    "Outcome": ("outcome", "choice", db.OUTCOMES),
    "Notes": ("notes", "text", None),
    "Residence": ("residence", "text", None),
}
FORM = ["health_worker", "pregnant", "vaccinated", "temperature_c", "heart_rate", "breathing_rate",
        "spo2", "spo2_on_oxygen", "systolic_bp", "diastolic_bp", "pneumonia", "respiratory_distress",
        "critical_signs", "symptoms", "conditions"]


def _pick(text, allowed):
    for option in allowed:
        if option.lower() == text.lower():
            return option
    raise ValueError(f"'{text}' is not one of: {', '.join(allowed)}")


def _convert(value, kind, rule):
    if isinstance(value, float) and value.is_integer() and kind == "text":
        value = int(value)
    text = "" if value is None else str(value).strip()
    if kind == "flag":
        if text.lower() not in YES_NO:
            raise ValueError("write Yes or No")
        return YES_NO[text.lower()]
    if kind == "list":
        return [_pick(part.strip(), rule) for part in text.split(";") if part.strip()]
    if not text:
        return "" if kind == "text" else None
    if kind == "text":
        return text
    if kind == "choice":
        return _pick(text, rule)
    if kind == "date":
        if isinstance(value, datetime):
            return value.date().isoformat()
        if isinstance(value, date):
            return value.isoformat()
        try:
            return date.fromisoformat(text).isoformat()
        except ValueError:
            raise ValueError("write a date as YYYY-MM-DD") from None
    try:
        number = float(text)
    except ValueError:
        raise ValueError("write a number") from None
    if not rule[0] <= number <= rule[1]:
        raise ValueError(f"must be from {rule[0]} to {rule[1]}")
    if kind == "int":
        if not number.is_integer():
            raise ValueError("write a whole number")
        number = int(number)
    return number


def read(data):
    """Return (rows, problems). Each row carries its Excel row number."""
    try:
        book = load_workbook(io.BytesIO(data), read_only=True, data_only=True)
    except Exception:
        raise ValueError("This is not a readable .xlsx file.") from None
    try:
        if SHEET not in book.sheetnames:
            raise ValueError(f"The file has no sheet named '{SHEET}'.")
        lines = book[SHEET].iter_rows(values_only=True)
        header = [str(h).strip() if h is not None else "" for h in next(lines, [])]
        missing = [h for h in COLUMNS if h.endswith("*") and h not in header]
        if missing:
            raise ValueError("Missing columns: " + ", ".join(missing))
        found, problems = [], []
        for number, line in enumerate(lines, start=2):
            if all(v is None or str(v).strip() == "" for v in line):
                continue
            if len(found) >= MAX_ROWS:
                raise ValueError(f"The file has more than {MAX_ROWS} patients. Split it.")
            cells = dict(zip(header, line))
            row = {"row": number}
            for title, (field, kind, rule) in COLUMNS.items():
                try:
                    row[field] = _convert(cells.get(title), kind, rule)
                    if title.endswith("*") and row[field] in (None, ""):
                        raise ValueError("is required")
                except ValueError as err:
                    row[field] = None
                    problems.append(f"Row {number}, {title.rstrip(' *')}: {err}")
            if bool(row["discharged"]) != bool(row["outcome"]):
                problems.append(f"Row {number}: fill in both Discharge date and Outcome, or neither")
            found.append(row)
        return found, problems
    finally:
        book.close()


class _Undo(Exception):
    pass


def load(user, data):
    """Return (added, skipped, problems). Nothing is saved when there are problems."""
    found, problems = read(data)
    added = skipped = 0
    if problems:
        return 0, 0, problems
    try:
        with db.connect() as c:
            places = {r["name"].lower(): r["name"] for r in c.execute("SELECT name FROM places")}
            wards = {r["name"].lower(): r["id"] for r in c.execute("SELECT id,name FROM fees WHERE kind='ward'")}
            for row in sorted(found, key=lambda r: r["admitted"]):
                try:
                    if row["ward"].lower() not in wards:
                        raise ValueError(f"ward '{row['ward']}' is not on the Prices and settings tab")
                    if row["residence"] and row["residence"].lower() not in places:
                        raise ValueError(f"place '{row['residence']}' is not on the Prices and settings tab")
                    home = places.get((row["residence"] or "").lower())
                    known = c.execute("SELECT id,residence FROM patients WHERE lower(full_name)=lower(?) AND dob=?",
                                      (row["full_name"], row["dob"])).fetchone()
                    if known and home and not known["residence"]:
                        db.set_residence(c, user, known["id"], home)
                    if known and c.execute("SELECT 1 FROM admissions WHERE patient_id=? AND admitted=?",
                                           (known["id"], row["admitted"])).fetchone():
                        skipped += 1
                        continue
                    patient = {"id": known["id"]} if known else {
                        **{k: row[k] for k in ("full_name", "dob", "sex", "phone")}, "residence": home}
                    aid = db.admit_in(c, user, patient, {
                        **{k: row[k] for k in ("admitted", "onset", "covid_status", "severity")},
                        "notes": row["notes"], "coverage_pct": row["coverage_pct"] or 0, "ward_id": wards[row["ward"].lower()]},
                        {k: row[k] if row[k] is not None else
                         ("Unknown" if k in ("health_worker", "pregnant", "vaccinated") else None) for k in FORM})
                    if row["discharged"]:
                        db.discharge_in(c, user, aid, row["discharged"], row["outcome"], row["notes"])
                    added += 1
                except ValueError as err:
                    problems.append(f"Row {row['row']}: {err}")
            if problems:
                raise _Undo
            db.log(c, user, "import", f"{added} added, {skipped} already present")
    except _Undo:
        return 0, 0, problems
    return added, skipped, []
