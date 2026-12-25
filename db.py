"""Data and billing rules for the COVID-19 admissions app (SQLite)."""
import json
import os
import sqlite3
import sys
from contextlib import contextmanager
from datetime import date, datetime, timedelta
from decimal import ROUND_HALF_UP, Decimal, InvalidOperation

DB_PATH = os.environ.get("DB_PATH", "/data/health.db")

SEVERITIES = ["Mild", "Moderate", "Severe", "Critical"]
COVID_STATUS = ["Suspected", "Probable", "Confirmed"]
YNU = ["Unknown", "Yes", "No"]
OUTCOMES = ["Discharged alive", "Transferred to other facility",
            "Death", "Palliative discharge", "Left against medical advice"]
SYMPTOMS = ["Fever", "Cough", "Shortness of breath", "Fatigue", "Sore throat",
            "Loss of smell", "Loss of taste", "Headache", "Muscle aches",
            "Diarrhoea", "Nausea or vomiting", "Confusion"]
CONDITIONS = ["Hypertension", "Diabetes", "Chronic cardiac disease",
              "Chronic pulmonary disease", "Asthma", "Chronic kidney disease",
              "Chronic liver disease", "Malignant neoplasm", "HIV",
              "Tuberculosis", "Obesity", "Current smoking"]
METHODS = ["Cash", "Card", "Bank transfer", "Mobile money"]

SCHEMA = """
CREATE TABLE IF NOT EXISTS patients(
  id INTEGER PRIMARY KEY, full_name TEXT NOT NULL, dob TEXT NOT NULL,
  sex TEXT NOT NULL, phone TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS admissions(
  id INTEGER PRIMARY KEY, patient_id INTEGER NOT NULL REFERENCES patients(id),
  admitted TEXT NOT NULL, covid_status TEXT NOT NULL, severity TEXT NOT NULL,
  onset TEXT, form TEXT NOT NULL, coverage_pct INTEGER NOT NULL DEFAULT 0
    CHECK(coverage_pct BETWEEN 0 AND 100),
  discharged TEXT, outcome TEXT, notes TEXT NOT NULL DEFAULT '',
  created_by TEXT NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS one_open_admission
  ON admissions(patient_id) WHERE discharged IS NULL;
CREATE TABLE IF NOT EXISTS fees(
  id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE,
  kind TEXT NOT NULL CHECK(kind IN ('ward','service')),
  price INTEGER NOT NULL CHECK(price >= 0), beds INTEGER NOT NULL DEFAULT 0,
  icu INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS stays(
  id INTEGER PRIMARY KEY, admission_id INTEGER NOT NULL REFERENCES admissions(id),
  ward_id INTEGER NOT NULL REFERENCES fees(id), started TEXT NOT NULL,
  daily_rate INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS charges(
  id INTEGER PRIMARY KEY, admission_id INTEGER NOT NULL REFERENCES admissions(id),
  day TEXT NOT NULL, item TEXT NOT NULL, qty INTEGER NOT NULL CHECK(qty > 0),
  unit INTEGER NOT NULL, created_by TEXT NOT NULL, voided INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS payments(
  id INTEGER PRIMARY KEY, admission_id INTEGER NOT NULL REFERENCES admissions(id),
  day TEXT NOT NULL, amount INTEGER NOT NULL CHECK(amount > 0), method TEXT NOT NULL,
  reference TEXT NOT NULL DEFAULT '', created_by TEXT NOT NULL,
  voided INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS audit(
  id INTEGER PRIMARY KEY, at TEXT NOT NULL, user TEXT NOT NULL,
  action TEXT NOT NULL, detail TEXT NOT NULL);
"""

# Sample prices only. Replace them on the "Prices and settings" tab.
SAMPLE_FEES = [
    ("Isolation ward", "ward", "120.00", 30, 0),
    ("High dependency unit", "ward", "350.00", 8, 0),
    ("Intensive care unit", "ward", "900.00", 6, 1),
    ("Admission file", "service", "15.00", 0, 0),
    ("Doctor consultation", "service", "40.00", 0, 0),
    ("RT-PCR test", "service", "60.00", 0, 0),
    ("Rapid antigen test", "service", "15.00", 0, 0),
    ("Chest X-ray", "service", "45.00", 0, 0),
    ("Chest CT scan", "service", "180.00", 0, 0),
    ("Blood panel", "service", "35.00", 0, 0),
    ("Oxygen therapy, per day", "service", "50.00", 0, 0),
    ("Mechanical ventilation, per day", "service", "400.00", 0, 0),
]


@contextmanager
def connect():
    con = sqlite3.connect(DB_PATH, timeout=15)
    con.row_factory = sqlite3.Row
    con.execute("PRAGMA foreign_keys=ON")
    try:
        con.execute("BEGIN IMMEDIATE")
        yield con
        con.commit()
    except BaseException:
        con.rollback()
        raise
    finally:
        con.close()


def init():
    con = sqlite3.connect(DB_PATH, timeout=15)
    con.executescript(SCHEMA)
    con.close()
    with connect() as c:
        if not c.execute("SELECT 1 FROM settings LIMIT 1").fetchone():
            c.executemany("INSERT INTO settings VALUES(?,?)",
                          [("facility", "COVID-19 Treatment Centre"), ("currency", "EUR")])
            c.executemany("INSERT INTO fees(name,kind,price,beds,icu) VALUES(?,?,?,?,?)",
                          [(n, k, cents(p), b, i) for n, k, p, b, i in SAMPLE_FEES])


def cents(value):
    """Money is stored as whole cents, never as floating point."""
    try:
        d = Decimal(str(value))
    except InvalidOperation:
        raise ValueError("Enter a valid amount.")
    if not d.is_finite() or d < 0:
        raise ValueError("Amounts cannot be negative.")
    return int((d * 100).quantize(Decimal(1), ROUND_HALF_UP))


def money(amount):
    return f"{'-' if amount < 0 else ''}{abs(amount) // 100:,}.{abs(amount) % 100:02d}"


def rows(sql, args=()):
    with connect() as c:
        return [dict(r) for r in c.execute(sql, args)]


def settings():
    return {r["key"]: r["value"] for r in rows("SELECT * FROM settings")}


def log(c, user, action, detail):
    c.execute("INSERT INTO audit(at,user,action,detail) VALUES(?,?,?,?)",
              (datetime.now().isoformat(timespec="seconds"), user, action, detail))


def age_on(dob, day):
    dob, day = date.fromisoformat(dob), date.fromisoformat(day)
    return day.year - dob.year - ((day.month, day.day) < (dob.month, dob.day))


def suggest_severity(age, spo2, on_oxygen, resp_rate, distress, pneumonia, critical_signs):
    """Simplified from WHO severity definitions. A clinician must confirm it.

    Returns (severity, note). The breathing-rate rule is for adolescents and adults.
    """
    if critical_signs:
        return "Critical", "ARDS, sepsis, shock or life support recorded"
    if spo2 is not None and spo2 < 90:
        return "Severe", "SpO2 below 90%"
    if distress:
        return "Severe", "severe respiratory distress"
    if resp_rate is not None and resp_rate > 30 and age >= 10:
        return "Severe", "breathing rate above 30 per minute"
    note = "pneumonia without severe signs" if pneumonia else "no pneumonia or severe signs recorded"
    if spo2 is None:
        note += "; SpO2 not recorded"
    elif on_oxygen:
        note += "; SpO2 was taken on oxygen, the criteria use room air"
    if age < 10:
        note += "; child, check breathing rate against paediatric criteria"
    return ("Moderate" if pneumonia else "Mild"), note


def _check_day(day, label, earliest=None):
    if not day:
        raise ValueError(f"{label} is required.")
    if day > date.today().isoformat():
        raise ValueError(f"{label} cannot be in the future.")
    if earliest and day < earliest:
        raise ValueError(f"{label} cannot be before {earliest}.")


def admit(user, patient, adm, form):
    """patient is {'id': n} for a known patient, or the new patient's details."""
    with connect() as c:
        return admit_in(c, user, patient, adm, form)


def admit_in(c, user, patient, adm, form):
    _check_day(adm["admitted"], "Admission date")
    if adm.get("onset") and adm["onset"] > adm["admitted"]:
        raise ValueError("Symptom onset cannot be after admission.")
    if patient.get("id"):
        pid = patient["id"]
        p = c.execute("SELECT * FROM patients WHERE id=?", (pid,)).fetchone()
        if not p:
            raise ValueError("Patient not found.")
        if c.execute("SELECT 1 FROM admissions WHERE patient_id=? AND discharged IS NULL",
                     (pid,)).fetchone():
            raise ValueError("This patient is already admitted.")
        last = c.execute("SELECT MAX(discharged) d FROM admissions WHERE patient_id=?",
                         (pid,)).fetchone()["d"]
        _check_day(adm["admitted"], "Admission date", last)
        dob = p["dob"]
    else:
        name, dob = patient["full_name"].strip(), patient["dob"]
        if not name:
            raise ValueError("Patient name is required.")
        _check_day(dob, "Date of birth", "1900-01-01")
        if c.execute("SELECT 1 FROM patients WHERE lower(full_name)=lower(?) AND dob=?",
                     (name, dob)).fetchone():
            raise ValueError("A patient with this name and birth date exists. "
                             "Choose them under Patient record.")
        pid = c.execute("INSERT INTO patients(full_name,dob,sex,phone,created_at) VALUES(?,?,?,?,?)",
                        (name, dob, patient["sex"], patient.get("phone", "").strip(),
                         datetime.now().isoformat(timespec="seconds"))).lastrowid
    if adm["admitted"] < dob:
        raise ValueError("Admission cannot be before the date of birth.")
    ward = c.execute("SELECT * FROM fees WHERE id=? AND kind='ward'", (adm["ward_id"],)).fetchone()
    if not ward:
        raise ValueError("Choose a ward.")
    aid = c.execute(
        "INSERT INTO admissions(patient_id,admitted,covid_status,severity,onset,form,"
        "coverage_pct,created_by) VALUES(?,?,?,?,?,?,?,?)",
        (pid, adm["admitted"], adm["covid_status"], adm["severity"], adm.get("onset"),
         json.dumps(form), adm["coverage_pct"], user)).lastrowid
    c.execute("INSERT INTO stays(admission_id,ward_id,started,daily_rate) VALUES(?,?,?,?)",
              (aid, ward["id"], adm["admitted"], ward["price"]))
    log(c, user, "admit", f"A{aid:05d} to {ward['name']}")
    return aid


def _open(c, aid):
    a = c.execute("SELECT * FROM admissions WHERE id=?", (aid,)).fetchone()
    if not a:
        raise ValueError("Choose an admission.")
    if a["discharged"]:
        raise ValueError("This patient has already been discharged.")
    return a


def transfer(user, aid, ward_id, day, severity):
    with connect() as c:
        _open(c, aid)
        last = c.execute("SELECT * FROM stays WHERE admission_id=? ORDER BY id DESC LIMIT 1",
                         (aid,)).fetchone()
        _check_day(day, "Transfer date", last["started"])
        ward = c.execute("SELECT * FROM fees WHERE id=? AND kind='ward'", (ward_id,)).fetchone()
        if not ward:
            raise ValueError("Choose a ward.")
        if ward_id == last["ward_id"]:
            raise ValueError("The patient is already in this ward.")
        c.execute("INSERT INTO stays(admission_id,ward_id,started,daily_rate) VALUES(?,?,?,?)",
                  (aid, ward_id, day, ward["price"]))
        c.execute("UPDATE admissions SET severity=? WHERE id=?", (severity, aid))
        log(c, user, "transfer", f"A{aid:05d} to {ward['name']} on {day}, {severity}")


def discharge(user, aid, day, outcome, notes):
    with connect() as c:
        discharge_in(c, user, aid, day, outcome, notes)


def discharge_in(c, user, aid, day, outcome, notes):
    if outcome not in OUTCOMES:
        raise ValueError("Choose an outcome.")
    _open(c, aid)
    latest = c.execute(
        "SELECT MAX(d) d FROM (SELECT MAX(started) d FROM stays WHERE admission_id=? "
        "UNION ALL SELECT MAX(day) FROM charges WHERE admission_id=? AND voided=0)",
        (aid, aid)).fetchone()["d"]
    _check_day(day, "Discharge date", latest)
    c.execute("UPDATE admissions SET discharged=?,outcome=?,notes=? WHERE id=?",
              (day, outcome, notes.strip(), aid))
    log(c, user, "discharge", f"A{aid:05d} on {day}: {outcome}")


def bed_lines(stays, end):
    """One bed-day per midnight, billed to the ward occupied at that midnight.

    The discharge day is not billed. A same-day stay is billed as one day.
    """
    out = []
    for i, s in enumerate(stays):
        stop = stays[i + 1]["started"] if i + 1 < len(stays) else end
        days = (date.fromisoformat(stop) - date.fromisoformat(s["started"])).days
        if days > 0:
            out.append({"day": s["started"], "item": f"{s['ward']}, bed-days",
                        "qty": days, "unit": s["daily_rate"]})
    if not out and stays:
        s = stays[-1]
        out.append({"day": s["started"], "item": f"{s['ward']}, bed-days",
                    "qty": 1, "unit": s["daily_rate"]})
    return out


def invoice(aid):
    with connect() as c:
        a = c.execute("SELECT a.*,p.full_name,p.dob,p.sex,p.phone FROM admissions a "
                      "JOIN patients p ON p.id=a.patient_id WHERE a.id=?", (aid,)).fetchone()
        if not a:
            raise ValueError("Choose an admission.")
        return _invoice(c, dict(a))


def _invoice(c, a):
    aid = a["id"]
    stays = [dict(r) for r in c.execute(
        "SELECT s.*,f.name ward FROM stays s JOIN fees f ON f.id=s.ward_id "
        "WHERE admission_id=? ORDER BY s.id", (aid,))]
    charges = [dict(r) for r in c.execute(
        "SELECT * FROM charges WHERE admission_id=? AND voided=0 ORDER BY day,id", (aid,))]
    pays = [dict(r) for r in c.execute(
        "SELECT * FROM payments WHERE admission_id=? AND voided=0 ORDER BY day,id", (aid,))]
    lines = bed_lines(stays, a["discharged"] or date.today().isoformat()) + charges
    total = sum(x["qty"] * x["unit"] for x in lines)
    covered = int((Decimal(total) * a["coverage_pct"] / 100).quantize(Decimal(1), ROUND_HALF_UP))
    paid = sum(p["amount"] for p in pays)
    return {"admission": a, "ward": stays[-1]["ward"], "lines": lines, "charges": charges,
            "payments": pays, "total": total, "covered": covered, "due": total - covered,
            "paid": paid, "balance": total - covered - paid}


def add_charge(user, aid, fee_id, qty, day):
    if not qty or int(qty) != qty or qty < 1:
        raise ValueError("Quantity must be a whole number of 1 or more.")
    with connect() as c:
        a = c.execute("SELECT * FROM admissions WHERE id=?", (aid,)).fetchone()
        if not a:
            raise ValueError("Choose an admission.")
        _check_day(day, "Charge date", a["admitted"])
        if a["discharged"] and day > a["discharged"]:
            raise ValueError("Charge date cannot be after discharge.")
        f = c.execute("SELECT * FROM fees WHERE id=? AND kind='service'", (fee_id,)).fetchone()
        if not f:
            raise ValueError("Choose a service.")
        c.execute("INSERT INTO charges(admission_id,day,item,qty,unit,created_by) VALUES(?,?,?,?,?,?)",
                  (aid, day, f["name"], int(qty), f["price"], user))
        log(c, user, "charge", f"A{aid:05d} {f['name']} x{int(qty)} at {money(f['price'])}")


def add_payment(user, aid, amount, method, reference):
    value = cents(amount or 0)
    if value <= 0:
        raise ValueError("Payment must be more than zero.")
    inv = invoice(aid)
    if value > inv["balance"]:
        raise ValueError(f"Payment is more than the balance due ({money(max(inv['balance'], 0))}).")
    with connect() as c:
        if _invoice(c, dict(c.execute("SELECT * FROM admissions WHERE id=?", (aid,)).fetchone())
                    )["balance"] < value:
            raise ValueError("The balance changed. Check it and try again.")
        c.execute("INSERT INTO payments(admission_id,day,amount,method,reference,created_by) "
                  "VALUES(?,?,?,?,?,?)",
                  (aid, date.today().isoformat(), value, method, reference.strip(), user))
        log(c, user, "payment", f"A{aid:05d} {money(value)} by {method}")


def void(user, table, row_id):
    if user != "admin":
        raise ValueError("Only the admin account can void an entry.")
    if table not in ("charges", "payments"):
        raise ValueError("Unknown entry.")
    with connect() as c:
        n = c.execute(f"UPDATE {table} SET voided=1 WHERE id=? AND voided=0", (row_id,)).rowcount
        if not n:
            raise ValueError("Choose an entry to void.")
        log(c, user, "void", f"{table[:-1]} #{row_id}")


def save_fee(user, name, kind, price, beds, icu):
    if user != "admin":
        raise ValueError("Only the admin account can change prices.")
    name = name.strip()
    if not name:
        raise ValueError("Name is required.")
    with connect() as c:
        old = c.execute("SELECT kind FROM fees WHERE name=?", (name,)).fetchone()
        if old and old["kind"] != kind:
            raise ValueError("That name is already used for another type of price.")
        ward = kind == "ward"
        c.execute("INSERT INTO fees(name,kind,price,beds,icu) VALUES(?,?,?,?,?) ON CONFLICT(name) "
                  "DO UPDATE SET price=excluded.price,beds=excluded.beds,icu=excluded.icu",
                  (name, kind, cents(price), int(beds or 0) if ward else 0, int(bool(icu and ward))))
        log(c, user, "price", f"{name}: {money(cents(price))}")


def save_settings(user, facility, currency):
    if user != "admin":
        raise ValueError("Only the admin account can change settings.")
    if not facility.strip() or not currency.strip():
        raise ValueError("Facility name and currency are required.")
    with connect() as c:
        c.execute("UPDATE settings SET value=? WHERE key='facility'", (facility.strip(),))
        c.execute("UPDATE settings SET value=? WHERE key='currency'", (currency.strip(),))
        log(c, user, "settings", f"{facility.strip()}, {currency.strip()}")


def admissions():
    """Every admission with its current ward and money totals, newest first."""
    with connect() as c:
        found = [dict(r) for r in c.execute(
            "SELECT a.*,p.full_name,p.dob,p.sex,p.phone FROM admissions a "
            "JOIN patients p ON p.id=a.patient_id ORDER BY a.id DESC")]
        return [{**a, **{k: v for k, v in _invoice(c, a).items()
                         if k in ("ward", "total", "covered", "due", "paid", "balance")}}
                for a in found]


def load_demo(user):
    """Invented patients, for trying the app. Works only while it is empty."""
    if rows("SELECT 1 FROM patients LIMIT 1"):
        raise ValueError("Demo data can only be loaded into an empty system.")
    f = {r["name"]: r["id"] for r in rows("SELECT id,name FROM fees")}

    def ago(n):
        return (date.today() - timedelta(days=n)).isoformat()
    demo = [("Demo Patient One", "1958-04-12", "Male", "Severe", 9, 60),
            ("Demo Patient Two", "1984-11-02", "Female", "Moderate", 5, 80),
            ("Demo Patient Three", "1997-07-23", "Female", "Mild", 3, 0),
            ("Demo Patient Four", "1949-01-30", "Male", "Critical", 12, 100)]
    ids = []
    for name, dob, sex, sev, days, cov in demo:
        aid = admit(user, {"full_name": name, "dob": dob, "sex": sex},
                    {"admitted": ago(days), "onset": ago(days + 4), "covid_status": "Confirmed",
                     "severity": sev, "coverage_pct": cov, "ward_id": f["Isolation ward"]},
                    {"symptoms": ["Fever", "Cough"], "conditions": []})
        add_charge(user, aid, f["RT-PCR test"], 1, ago(days))
        ids.append(aid)
    transfer(user, ids[0], f["High dependency unit"], ago(6), "Severe")
    transfer(user, ids[3], f["Intensive care unit"], ago(10), "Critical")
    add_charge(user, ids[3], f["Mechanical ventilation, per day"], 4, ago(6))
    add_payment(user, ids[1], 50, "Card", "DEMO")
    discharge(user, ids[2], ago(1), "Discharged alive", "Demo record")


def copy_db(src, dst):
    a, b = sqlite3.connect(src), sqlite3.connect(dst)
    try:
        a.backup(b)
    finally:
        a.close()
        b.close()


if __name__ == "__main__":
    command, path = sys.argv[1:3]
    if command == "backup":
        copy_db(DB_PATH, path)
    elif command == "restore":
        check = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
        ok = check.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
        tables = {r[0] for r in check.execute("SELECT name FROM sqlite_master")}
        check.close()
        if not ok or not {"patients", "admissions", "payments"} <= tables:
            sys.exit("This file is not a valid backup of this app.")
        copy_db(path, DB_PATH)
    else:
        sys.exit("Use: db.py backup|restore PATH")
    print("Done.")
