@echo off
rem ===================================================================
rem  COVID-19 patient admissions and fees - Windows installer
rem  Needs Docker Desktop. The Python Panel app is stored in this file.
rem
rem  Double-click to install, then again for a menu. Or from a prompt:
rem    covid-health-setup.bat install ^| start ^| stop ^| logs
rem    covid-health-setup.bat backup  ^| restore "C:\path\backup.db"
rem ===================================================================
setlocal EnableExtensions DisableDelayedExpansion

rem ---- Settings you may change, then run install again ----
set "APP_PORT=5006"
set "APP_TZ=Europe/Paris"
rem Password for the "admin" user, applied each time the app starts from here.
rem "admin" is easy to guess: change it before entering real patient data.
rem Leave it empty to manage the password only in users.json.
set "APP_PASSWORD="
rem Name shown in the browser address. Keep the .localhost ending: browsers
rem then open this PC directly, and the app stays closed to the network.
set "APP_HOST=%COMPUTERNAME%.localhost"
set "APP_DIR=%USERPROFILE%\covid-health"
rem ---------------------------------------------------------

for %%I in ("%APP_DIR%") do set "APP_DIR=%%~fI"
set "SELF=%~f0"
set "ACTION=%~1"
set "FILE=%~f2"
if "%~2"=="" set "FILE="
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not defined ACTION if not exist "%APP_DIR%\docker-compose.yml" set "ACTION=install"
if not defined ACTION goto menu
for %%A in (install start stop logs backup restore) do if /i "%ACTION%"=="%%A" goto run
echo Unknown command: %ACTION%
echo Use: install, start, stop, logs, backup or restore
goto fail

:menu
echo.
echo   COVID-19 admissions and fees
echo.
echo   1  Start and open the app
echo   2  Stop the app
echo   3  Back up the data
echo   4  Install again or update (keeps data and passwords)
echo   5  Quit
echo.
choice /c 12345 /n /m "Choose 1 to 5: "
if errorlevel 5 exit /b 0
if errorlevel 4 set "ACTION=install" & goto run
if errorlevel 3 set "ACTION=backup" & goto run
if errorlevel 2 set "ACTION=stop" & goto run
if errorlevel 1 set "ACTION=start" & goto run
exit /b 1

:run
where docker >nul 2>nul
if errorlevel 1 (
  echo Docker was not found. Install Docker Desktop, then run this file again.
  goto fail
)
docker info >nul 2>nul
if not errorlevel 1 goto docker_ready
echo Docker is not running. Trying to start Docker Desktop...
if exist "%ProgramFiles%\Docker\Docker\Docker Desktop.exe" start "" "%ProgramFiles%\Docker\Docker\Docker Desktop.exe"
set /a TRIES=0
:wait_docker
ping -n 4 127.0.0.1 >nul
docker info >nul 2>nul
if not errorlevel 1 goto docker_ready
set /a TRIES+=1
if %TRIES% lss 60 goto wait_docker
echo Docker did not start. Open Docker Desktop, wait until it is running, then try again.
goto fail

:docker_ready
set "OSTYPE="
for /f %%O in ('docker info --format "{{.OSType}}"') do set "OSTYPE=%%O"
if /i not "%OSTYPE%"=="linux" (
  echo Docker is using Windows containers. Right-click the Docker icon,
  echo choose "Switch to Linux containers", then run this file again.
  goto fail
)
docker compose version >nul 2>nul
if errorlevel 1 (
  echo Docker Compose is missing. Update Docker Desktop, then try again.
  goto fail
)
if /i "%ACTION%"=="install" goto install
if not exist "%APP_DIR%\docker-compose.yml" (
  echo The app is not installed yet. Run this file with: install
  goto fail
)
cd /d "%APP_DIR%"
if /i not "%CD%"=="%APP_DIR%" goto fail
rem An older version is installed: update it first.
if /i "%ACTION%"=="start" if not exist importer.py goto install
if /i "%ACTION%"=="start" goto start
if /i "%ACTION%"=="stop" goto stop
if /i "%ACTION%"=="logs" goto logs
if /i "%ACTION%"=="backup" goto backup
if /i "%ACTION%"=="restore" goto restore
goto fail

:install
echo Installing to %APP_DIR%
if not exist "%APP_DIR%" mkdir "%APP_DIR%"
cd /d "%APP_DIR%"
if /i not "%CD%"=="%APP_DIR%" goto fail
rem Copy each file stored below this script, then create the password and settings.
"%PS%" -NoProfile -Command ^
 "$ErrorActionPreference='Stop'; $d=$env:APP_DIR;" ^
 "$t=[IO.File]::ReadAllText($env:SELF) -replace '\r','';" ^
 "$p=[regex]::Split($t,'(?m)^:::FILE (\S+)\n');" ^
 "if($p.Count -lt 15){throw 'The setup file is incomplete. Download it again.'};" ^
 "for($i=1;$i -lt $p.Count;$i+=2){[IO.File]::WriteAllText((Join-Path $d $p[$i]),$p[$i+1])};" ^
 "function New-Secret($n){$b=New-Object byte[] $n; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b); -join($b|ForEach-Object{$_.ToString('x2')})};" ^
 "$u=Join-Path $d 'users.json';" ^
 "if(-not(Test-Path $u)){[IO.File]::WriteAllText($u,(ConvertTo-Json @{admin=(New-Secret 8)}))};" ^
 "[IO.File]::WriteAllText((Join-Path $d '.env'),('APP_PORT='+$env:APP_PORT+[char]10+'APP_HOST='+$env:APP_HOST+[char]10+'APP_TZ='+$env:APP_TZ+[char]10+'COOKIE_SECRET='+(New-Secret 32)+[char]10))"
if errorlevel 1 (
  echo Could not write the app files.
  goto fail
)
echo Building the app. The first time needs internet and takes a few minutes.
docker compose build
if errorlevel 1 (
  echo The build failed. Check the internet connection and the messages above.
  goto fail
)

:start
if not defined APP_PASSWORD goto start_app
"%PS%" -NoProfile -Command ^
 "$ErrorActionPreference='Stop'; $f=Join-Path $env:APP_DIR 'users.json';" ^
 "$u=[IO.File]::ReadAllText($f)|ConvertFrom-Json;" ^
 "$u|Add-Member -Force -NotePropertyName admin -NotePropertyValue $env:APP_PASSWORD;" ^
 "[IO.File]::WriteAllText($f,($u|ConvertTo-Json))"
if errorlevel 1 (
  echo Could not set the password. Check users.json in the app folder.
  goto fail
)
:start_app
rem Recreate the container so changes to users.json are always picked up.
docker compose up -d --force-recreate
if errorlevel 1 (
  echo The app could not start. If the port is in use, change APP_PORT at the
  echo top of this file and run install again.
  goto fail
)
echo Waiting for the app...
set "CID="
for /f %%C in ('docker compose ps -q app') do set "CID=%%C"
set /a TRIES=0
:wait_app
set "STATE="
for /f %%S in ('docker inspect -f "{{.State.Health.Status}}" %CID%') do set "STATE=%%S"
if /i "%STATE%"=="healthy" goto ready
set /a TRIES+=1
if %TRIES% geq 45 (
  docker compose logs --tail 40 app
  echo The app did not become ready. The messages above should say why.
  goto fail
)
ping -n 3 127.0.0.1 >nul
goto wait_app

:ready
echo.
echo   The app is ready:  http://%APP_HOST%:%APP_PORT%
echo   If that address does not open, use http://localhost:%APP_PORT%
echo   User names and passwords are in:
echo   %APP_DIR%\users.json
echo.
if /i "%ACTION%"=="install" type users.json & echo.
start "" "http://%APP_HOST%:%APP_PORT%"
goto done

:stop
docker compose stop
if errorlevel 1 goto fail
echo The app is stopped. The data is kept.
goto done

:logs
docker compose logs --tail 200 app
if errorlevel 1 goto fail
goto done

:backup
call :make_backup
if errorlevel 1 goto fail
echo Backup saved: %APP_DIR%\%BACKUP%
echo It contains patient data. Keep it somewhere safe.
goto done

:restore
if not defined FILE (
  echo Give the backup file, for example: restore "C:\path\backup.db"
  goto fail
)
if not exist "%FILE%" (
  echo File not found: %FILE%
  goto fail
)
echo This replaces ALL current data with: %FILE%
echo The current data is backed up first.
choice /c YN /m "Continue"
if not "%ERRORLEVEL%"=="1" (
  echo Nothing was changed.
  goto done
)
call :make_backup
if errorlevel 1 goto fail
echo Current data saved: %APP_DIR%\%BACKUP%
docker compose cp "%FILE%" app:/tmp/restore.db
if errorlevel 1 goto fail
docker compose exec -T app python db.py restore /tmp/restore.db
set "RESULT=%ERRORLEVEL%"
docker compose exec -T -u root app rm -f /tmp/restore.db
if not "%RESULT%"=="0" goto fail
echo Restored. Reload the page in the browser.
goto done

:make_backup
if not exist backups mkdir backups
set "STAMP="
for /f %%D in ('%PS% -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmmss"') do set "STAMP=%%D"
if not defined STAMP exit /b 1
set "BACKUP=backups\health-%STAMP%.db"
docker compose exec -T app python db.py backup /tmp/backup.db
if errorlevel 1 exit /b 1
docker compose cp app:/tmp/backup.db "%BACKUP%"
if errorlevel 1 exit /b 1
docker compose exec -T app rm -f /tmp/backup.db
exit /b 0

:fail
echo.
echo Not completed.
if "%~1"=="" pause
exit /b 1

:done
if "%~1"=="" pause
exit /b 0

rem Everything below is the app's own files. The installer copies them out.
:::FILE app.py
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
:::FILE db.py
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
:::FILE importer.py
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
            wards = {r["name"].lower(): r["id"] for r in c.execute("SELECT id,name FROM fees WHERE kind='ward'")}
            for row in sorted(found, key=lambda r: r["admitted"]):
                try:
                    if row["ward"].lower() not in wards:
                        raise ValueError(f"ward '{row['ward']}' is not on the Prices and settings tab")
                    known = c.execute("SELECT id FROM patients WHERE lower(full_name)=lower(?) AND dob=?",
                                      (row["full_name"], row["dob"])).fetchone()
                    if known and c.execute("SELECT 1 FROM admissions WHERE patient_id=? AND admitted=?",
                                           (known["id"], row["admitted"])).fetchone():
                        skipped += 1
                        continue
                    patient = {"id": known["id"]} if known else {
                        k: row[k] for k in ("full_name", "dob", "sex", "phone")}
                    aid = db.admit_in(c, user, patient, {
                        **{k: row[k] for k in ("admitted", "onset", "covid_status", "severity")},
                        "coverage_pct": row["coverage_pct"] or 0, "ward_id": wards[row["ward"].lower()]},
                        {k: row[k] if row[k] is not None else
                         ("Unknown" if k in ("health_worker", "pregnant", "vaccinated") else None) for k in FORM})
                    if row["discharged"]:
                        db.discharge_in(c, user, aid, row["discharged"], row["outcome"], row["notes"])
                    elif row["notes"]:
                        c.execute("UPDATE admissions SET notes=? WHERE id=?", (row["notes"], aid))
                    added += 1
                except ValueError as err:
                    problems.append(f"Row {row['row']}: {err}")
            if problems:
                raise _Undo
            db.log(c, user, "import", f"{added} added, {skipped} already present")
    except _Undo:
        return 0, 0, problems
    return added, skipped, []
:::FILE requirements.txt
panel==1.12.0
bokeh==3.10.2
pandas==3.0.5
openpyxl==3.1.5
:::FILE Dockerfile
FROM python:3.13-slim
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
RUN useradd --create-home appuser && mkdir /data && chown appuser /data
COPY app.py db.py importer.py ./
USER appuser
EXPOSE 5006
CMD ["sh", "-c", "HOST=$(printf %s \"$APP_HOST\" | tr A-Z a-z); exec panel serve app.py --address 0.0.0.0 --port 5006 --index app --liveness --basic-auth /config/users.json --cookie-secret \"$COOKIE_SECRET\" --allow-websocket-origin localhost:$APP_PORT --allow-websocket-origin 127.0.0.1:$APP_PORT --allow-websocket-origin \"$HOST:$APP_PORT\""]
:::FILE docker-compose.yml
name: covid-health
services:
  app:
    build: .
    restart: unless-stopped
    ports:
      - "127.0.0.1:${APP_PORT}:5006"
    environment:
      APP_PORT: "${APP_PORT}"
      APP_HOST: "${APP_HOST}"
      COOKIE_SECRET: "${COOKIE_SECRET}"
      TZ: "${APP_TZ}"
    volumes:
      - health-data:/data
      - ./users.json:/config/users.json:ro
    healthcheck:
      test: ["CMD", "python", "-c", "import urllib.request as u; u.urlopen('http://127.0.0.1:5006/liveness', timeout=4)"]
      interval: 5s
      timeout: 5s
      retries: 20
volumes:
  health-data:
:::FILE .dockerignore
*
!app.py
!db.py
!requirements.txt
!importer.py
