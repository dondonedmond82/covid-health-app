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
set "VERSION=1a70494f5e3d"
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
rem Another version is installed: update it first.
set "INSTALLED="
if exist version.txt for /f %%V in (version.txt) do set "INSTALLED=%%V"
if /i "%ACTION%"=="start" if not "%INSTALLED%"=="%VERSION%" goto install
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
 "if($p.Count -lt 23){throw 'The setup file is incomplete. Download it again.'};" ^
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
:::FILE db.py
"""Data, billing rules and the tamper-evident ledger of the COVID-19 admissions app (SQLite)."""
import hashlib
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
CREATE TABLE IF NOT EXISTS places(name TEXT PRIMARY KEY, lat REAL NOT NULL, lon REAL NOT NULL);
CREATE TABLE IF NOT EXISTS invoices(
  id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE,
  admission_id INTEGER NOT NULL REFERENCES admissions(id), issued TEXT NOT NULL,
  content TEXT NOT NULL, sha256 TEXT NOT NULL, pdf BLOB NOT NULL);
CREATE TABLE IF NOT EXISTS blocks(
  idx INTEGER PRIMARY KEY, at TEXT NOT NULL, user TEXT NOT NULL, action TEXT NOT NULL,
  ref TEXT NOT NULL, detail TEXT NOT NULL, data_hash TEXT NOT NULL,
  prev_hash TEXT NOT NULL, hash TEXT NOT NULL);
CREATE TRIGGER IF NOT EXISTS blocks_no_update BEFORE UPDATE ON blocks
  BEGIN SELECT RAISE(ABORT, 'ledger blocks cannot be changed'); END;
CREATE TRIGGER IF NOT EXISTS blocks_no_delete BEFORE DELETE ON blocks
  BEGIN SELECT RAISE(ABORT, 'ledger blocks cannot be deleted'); END;
"""

# Places for the residence map. Add others on the "Prices and settings" tab.
SAMPLE_PLACES = [
    ("Paris", 48.857, 2.352), ("Marseille", 43.296, 5.370), ("Lyon", 45.764, 4.836),
    ("Toulouse", 43.605, 1.444), ("Nice", 43.710, 7.262), ("Nantes", 47.218, -1.554),
    ("Montpellier", 43.611, 3.877), ("Strasbourg", 48.573, 7.752), ("Bordeaux", 44.838, -0.579),
    ("Lille", 50.629, 3.057), ("Rennes", 48.117, -1.678), ("Reims", 49.258, 4.032),
    ("Le Havre", 49.494, 0.108), ("Grenoble", 45.188, 5.724), ("Dijon", 47.322, 5.041),
    ("Clermont-Ferrand", 45.777, 3.087), ("Brest", 48.390, -4.486), ("Limoges", 45.834, 1.262)]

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
        if "residence" not in {r["name"] for r in c.execute("PRAGMA table_info(patients)")}:
            c.execute("ALTER TABLE patients ADD COLUMN residence TEXT")
        if not c.execute("SELECT 1 FROM blocks LIMIT 1").fetchone():
            c.executemany("INSERT OR IGNORE INTO places VALUES(?,?,?)", SAMPLE_PLACES)
            _start_ledger(c)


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


# --------------------------------------------------------------- Ledger
# Each block holds the SHA-256 of the block before it and of the record it is
# about. Changing an old block, or a record behind the app's back, breaks a link.
# Blocks hold record numbers, never patient names.

def _sha(value):
    text = json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    return hashlib.sha256(text.encode()).hexdigest()


def _state(c, ref):
    """Fingerprint of a record as it is now. Empty when the block is about no record."""
    def get(sql, *args):
        return [{k: v for k, v in dict(r).items() if v is not None} for r in c.execute(sql, args)]
    if ref == "PRICES":
        return _sha(get("SELECT * FROM fees ORDER BY id"))
    if ref == "SETTINGS":
        return _sha([get("SELECT * FROM settings ORDER BY key"), get("SELECT * FROM places ORDER BY name")])
    if ref.startswith("INV-"):
        found = c.execute("SELECT * FROM invoices WHERE number=?", (ref,)).fetchone()
        return _sha([{**dict(found), "pdf": hashlib.sha256(found["pdf"]).hexdigest()}] if found else [])
    if ref.startswith("A"):
        aid = int(ref[1:])
        return _sha([get("SELECT * FROM admissions WHERE id=?", aid),
                     get("SELECT p.* FROM patients p JOIN admissions a ON a.patient_id=p.id WHERE a.id=?", aid)]
                    + [get(f"SELECT * FROM {t} WHERE admission_id=? ORDER BY id", aid)
                       for t in ("stays", "charges", "payments")])
    return ""


def _block_hash(b):
    return _sha([b["idx"], b["at"], b["user"], b["action"], b["ref"], b["detail"], b["data_hash"], b["prev_hash"]])


def log(c, user, action, detail, ref=""):
    """Add a block. Call it after the change, in the same transaction."""
    last = c.execute("SELECT idx,hash FROM blocks ORDER BY idx DESC LIMIT 1").fetchone()
    b = {"idx": last["idx"] + 1 if last else 0, "at": datetime.now().isoformat(timespec="seconds"),
         "user": user, "action": action, "ref": ref, "detail": detail, "data_hash": _state(c, ref),
         "prev_hash": last["hash"] if last else "0" * 64}
    b["hash"] = _block_hash(b)
    c.execute("INSERT INTO blocks VALUES(:idx,:at,:user,:action,:ref,:detail,:data_hash,:prev_hash,:hash)", b)
    return b


def _start_ledger(c):
    log(c, "system", "ledger started", "First block")
    for r in c.execute("SELECT * FROM audit ORDER BY id").fetchall():
        log(c, r["user"], "earlier " + r["action"], f"{r['at']}: {r['detail']}")
    log(c, "system", "starting state", "Prices", "PRICES")
    log(c, "system", "starting state", "Settings and places", "SETTINGS")
    for r in c.execute("SELECT id FROM admissions ORDER BY id").fetchall():
        log(c, "system", "starting state", "Admission as it was when the ledger started", f"A{r['id']:05d}")


def verify_ledger():
    """Recalculate every link and compare every record. Returns (blocks, problems, last hash)."""
    problems, prev, latest = [], "0" * 64, {}
    with connect() as c:
        blocks = [dict(r) for r in c.execute("SELECT * FROM blocks ORDER BY idx")]
        for n, b in enumerate(blocks):
            if b["idx"] != n:
                problems.append(f"Block {n} is missing.")
                break
            if b["prev_hash"] != prev:
                problems.append(f"Block {n} does not link to the block before it.")
            if _block_hash(b) != b["hash"]:
                problems.append(f"Block {n} was changed after it was written.")
            prev = b["hash"]
            if b["ref"]:
                latest[b["ref"]] = b
        for ref, b in latest.items():
            if _state(c, ref) != b["data_hash"]:
                problems.append(f"Record {ref} was changed or deleted outside the app (last valid block: {b['idx']}).")
        known = [f"A{r['id']:05d}" for r in c.execute("SELECT id FROM admissions")]
        known += [r["number"] for r in c.execute("SELECT number FROM invoices")]
        problems += [f"Record {ref} was added outside the app." for ref in known if ref not in latest]
    return len(blocks), problems, prev


def issue_invoice(user, aid, render):
    """Return (number, pdf). An unchanged bill gives the same PDF again.

    render(invoice, settings, number, issued, previous hash) makes the PDF.
    """
    with connect() as c:
        a = c.execute("SELECT a.*,p.full_name,p.dob,p.sex,p.phone FROM admissions a "
                      "JOIN patients p ON p.id=a.patient_id WHERE a.id=?", (aid,)).fetchone()
        if not a:
            raise ValueError("Choose an admission.")
        inv = _invoice(c, dict(a))
        conf = {r["key"]: r["value"] for r in c.execute("SELECT * FROM settings")}
        content = _sha([inv, conf])
        old = c.execute("SELECT * FROM invoices WHERE admission_id=? ORDER BY id DESC LIMIT 1", (aid,)).fetchone()
        if old and old["content"] == content:
            return old["number"], old["pdf"]
        issued = date.today().isoformat()
        number = f"INV-{c.execute('SELECT COALESCE(MAX(id),0)+1 n FROM invoices').fetchone()['n']:06d}"
        prev = c.execute("SELECT hash FROM blocks ORDER BY idx DESC LIMIT 1").fetchone()["hash"]
        pdf = render(inv, conf, number, issued, prev)
        c.execute("INSERT INTO invoices(number,admission_id,issued,content,sha256,pdf) VALUES(?,?,?,?,?,?)",
                  (number, aid, issued, content, hashlib.sha256(pdf).hexdigest(), pdf))
        log(c, user, "invoice", f"A{aid:05d}, balance {money(inv['balance'])} {conf['currency']}", number)
        return number, pdf


def check_invoice(pdf):
    """Return the invoice this exact PDF belongs to, or None.

    "intact" says whether the invoice still matches its block in the ledger.
    """
    with connect() as c:
        found = c.execute("SELECT i.number,i.admission_id,i.issued,p.full_name FROM invoices i "
                          "JOIN admissions a ON a.id=i.admission_id JOIN patients p ON p.id=a.patient_id "
                          "WHERE i.sha256=?", (hashlib.sha256(pdf).hexdigest(),)).fetchone()
        if not found:
            return None
        b = c.execute("SELECT * FROM blocks WHERE ref=? ORDER BY idx DESC LIMIT 1", (found["number"],)).fetchone()
        intact = bool(b) and _block_hash(b) == b["hash"] and b["data_hash"] == _state(c, found["number"])
        return {**dict(found), "intact": intact, "block": b["idx"] if b else None}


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
        pid = c.execute("INSERT INTO patients(full_name,dob,sex,phone,created_at,residence) VALUES(?,?,?,?,?,?)",
                        (name, dob, patient["sex"], patient.get("phone", "").strip(),
                         datetime.now().isoformat(timespec="seconds"),
                         patient.get("residence") or None)).lastrowid
    if adm["admitted"] < dob:
        raise ValueError("Admission cannot be before the date of birth.")
    ward = c.execute("SELECT * FROM fees WHERE id=? AND kind='ward'", (adm["ward_id"],)).fetchone()
    if not ward:
        raise ValueError("Choose a ward.")
    aid = c.execute(
        "INSERT INTO admissions(patient_id,admitted,covid_status,severity,onset,form,"
        "coverage_pct,created_by,notes) VALUES(?,?,?,?,?,?,?,?,?)",
        (pid, adm["admitted"], adm["covid_status"], adm["severity"], adm.get("onset"),
         json.dumps(form), adm["coverage_pct"], user, adm.get("notes") or "")).lastrowid
    c.execute("INSERT INTO stays(admission_id,ward_id,started,daily_rate) VALUES(?,?,?,?)",
              (aid, ward["id"], adm["admitted"], ward["price"]))
    log(c, user, "admit", f"to {ward['name']}", f"A{aid:05d}")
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
        log(c, user, "transfer", f"to {ward['name']} on {day}, {severity}", f"A{aid:05d}")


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
    log(c, user, "discharge", f"on {day}: {outcome}", f"A{aid:05d}")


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
        log(c, user, "charge", f"{f['name']} x{int(qty)} at {money(f['price'])}", f"A{aid:05d}")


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
        log(c, user, "payment", f"{money(value)} by {method}", f"A{aid:05d}")


def void(user, table, row_id):
    if user != "admin":
        raise ValueError("Only the admin account can void an entry.")
    if table not in ("charges", "payments"):
        raise ValueError("Unknown entry.")
    with connect() as c:
        n = c.execute(f"UPDATE {table} SET voided=1 WHERE id=? AND voided=0", (row_id,)).rowcount
        if not n:
            raise ValueError("Choose an entry to void.")
        aid = c.execute(f"SELECT admission_id a FROM {table} WHERE id=?", (row_id,)).fetchone()["a"]
        log(c, user, "void", f"{table[:-1]} #{row_id}", f"A{aid:05d}")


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
        log(c, user, "price", f"{name}: {money(cents(price))}", "PRICES")


def save_settings(user, facility, currency):
    if user != "admin":
        raise ValueError("Only the admin account can change settings.")
    if not facility.strip() or not currency.strip():
        raise ValueError("Facility name and currency are required.")
    with connect() as c:
        c.execute("UPDATE settings SET value=? WHERE key='facility'", (facility.strip(),))
        c.execute("UPDATE settings SET value=? WHERE key='currency'", (currency.strip(),))
        log(c, user, "settings", f"{facility.strip()}, {currency.strip()}", "SETTINGS")


def admissions():
    """Every admission with its current ward and money totals, newest first."""
    with connect() as c:
        found = [dict(r) for r in c.execute(
            "SELECT a.*,p.full_name,p.dob,p.sex,p.phone,p.residence FROM admissions a "
            "JOIN patients p ON p.id=a.patient_id ORDER BY a.id DESC")]
        return [{**a, **{k: v for k, v in _invoice(c, a).items()
                         if k in ("ward", "total", "covered", "due", "paid", "balance")}}
                for a in found]


def set_residence(c, user, patient_id, place):
    """Fill in where a patient lives. Every admission of the patient gets a block."""
    c.execute("UPDATE patients SET residence=? WHERE id=?", (place, patient_id))
    for r in c.execute("SELECT id FROM admissions WHERE patient_id=? ORDER BY id", (patient_id,)).fetchall():
        log(c, user, "residence", "Place of residence updated", f"A{r['id']:05d}")


def save_place(user, name, lat, lon):
    if user != "admin":
        raise ValueError("Only the admin account can change places.")
    if not name.strip() or lat is None or lon is None or not (-85 <= lat <= 85 and -180 <= lon <= 180):
        raise ValueError("Enter a name, a latitude from -85 to 85 and a longitude from -180 to 180.")
    with connect() as c:
        c.execute("INSERT INTO places VALUES(?,?,?) ON CONFLICT(name) DO UPDATE SET lat=excluded.lat,lon=excluded.lon",
                  (name.strip(), lat, lon))
        log(c, user, "place", name.strip(), "SETTINGS")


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
        init()
        with connect() as con:
            log(con, "system", "restore", "Data restored from a backup")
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
:::FILE charts.py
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
:::FILE invoice_pdf.py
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
:::FILE world.txt
-440 5420 -20 -15 -10 5 -5 -5 -5 0 5 5 5 10 10 5 10 15 5 0 5 0 5 -15 -5 -5
;
-265 5160 -10 0 -25 -5 -10 -5 -15 -10 -5 0 -25 0 -20 15 -15 5 -5 0 -5 0 -10 -5 -15 0 10 10 5 0 -20 5 -5 0 -5 5 -15 0 -5 0 -10 -5 -20 -5 -20 5 -5 5 0 5 -5 5 -5 5 5 5 10 5 20 5 35 10 15 5 20 10 5 5 5 5 5 5 5 10 -5 0 -5 5 5 5 0 5 0 5 -5 5 0 5 0 5 -15 0 -10 0 -10 -5 -15 -5 -10 0 0 5 5 5 10 5 15 5 5 5 0 5 10 5 15 5 30 10 5 0 10 0 10 0 10 5 15 0 20 -10 -5 15 10 5 15 -15 5 0 10 0 -5 5 -5 0 -5 0 -5 5 -10 10 0 10 5 5 5 10 -5 0 -5 0 0 10 0 5 15 5 5 10 0 10 0 5 -15 -5 -5 0 -5 0 -5 0 -15 10 -10 5 -15 15 -5 10 15 20 20 15 20 5 -5 0 -35 0 -10 0 -10 -5 -5 0 -10 -5 -5 0 -5 -5 -5 0 -15 0 -5 0 -5 5 -5 0 -5 0 -10 -5 -10 -5 -15 5 -15 5 -5 0 -5 -10 0 -5 -15 5 -10 10 0 5 0 10 5 0 5 0 10 15 15 20 10 5 0 10 0 5 -5 5 -15 10 0 10 5 5 0 10 5 0 20 0 -5 0 -20 10 0 5 5 5 -5 -5 -10 -5 0 -5 -15 0 0 -5 -5 0 -5 0 0 -5 -5 0 0 5 0 5 5 5 0 5 20 15 -10 -5 -20 -10 -10 -10 0 -5 5 -10 -5 -10 -15 -35 -5 -5 -5 0 -10 0 0 5 0 5 5 15 5 5 5 5 10 10 -5 0 -5 0 0 25 5 10 0 10 5 10 5 5 5 10 5 5 5 5 5 10 5 5 -35 -20 -10 0 -10 0 -10 0
-10 5 0 10 -10 0 -10 0 10 5 15 5 15 5 -10 5 10 5 15 15 5 15 -10 5 0 5 -15 5 0 5 5 5 5 0 10 5 -10 0 0 5 -5 5 5 15 5 0 5 10 25 0 5 0 15 0 -5 0 -20 15 5 10 0 5 0 5 10 0 20 0 5 0 -5 5 -5 5 0 5 5 10 5 5 0 5 10 0 10 -5 5 0 5 -5 15 5 5 0 5 -5 25 5 35 5 20 0 20 0 20 5 20 0 0 -5 -5 -10 0 -5 0 -5 -5 0 -5 -10 -20 -5 -35 -20 -25 -10 0 -5 -5 -5 15 0 5 -5 -5 0 -20 -10 -5 -10 15 0 15 0 20 5 25 5 10 0 20 -5 5 0 10 5 10 0 60 0 15 0 15 0 10 -10 5 -10 0 -5 -5 -5 -10 -5 -5 -10 -5 -5 0 -5 -5 -5 -15 -25 -20 -10 -5 -10 -10 -10 -10 -5 -5 0 -30 -5 -5 0 -10 -5 -10 -5 10 0 10 5 20 0 25 -10 0 -5 -10 -5 -25 0 -20 -10 -5 -5 -10 0 -15 0 -20 0 -10 5 10 -5 10 -5 55 -5 5 0 15 10 25 0 45 -15 15 -10 15 -15 10 -5 10 -5 5 -5 10 -25 10 -20 10 -30 5 -5 10 -5 40 -10 10 -5 15 -10 15 -10 10 -10 15 -10 -5 0 -5 -10 5 -5 5 -10 10 -10 10 -15 0 5 -5 0 -5 0 -5 0 -10 5 -10 5 -20 -5 -10 0 -10 0 15 0 20 0 45 -25 10 -10 10 -20 -5 -5 -10 -5 -10 -10 -5 -5 25 -10 5 0 5 5 5 0 5 10 5 0 15 5 15 -5 10 0 10 0 20 -5 15 0 25 -15 5 -5 5 -10 0 -15
-5 -10 -5 -5 -5 -15 0 -5 -5 0 -15 -10 -10 -5 -5 0 0 -5 5 -5 -10 -5 -10 0 -15 0 -20 -5 15 -5 5 -5 -5 -10 -10 0 -10 -5 -10 0 -10 0 -10 -5 15 5 5 -5 5 -5 5 0 20 -5 10 0 25 5 10 -5 5 0 0 -5 0 -10 -5 -5 -30 -10 -5 -10 -5 0 -20 0 -5 -5 -15 -5 -15 -5 -10 0 -10 -5 -40 5 -25 0 -35 -5 -5 0 -15 5 -15 5 -15 0 -10 5 5 -10 -15 -5 -10 0 -10 0 -15 -5 -20 0 5 -5 5 0 -5 -5 -5 0 -30 5 -5 0 -5 -5 -10 0 -10 5 -15 5 -10 0 -10 0 -40 -5 -10 -10 -5 -10 -5 -15 -10 -5 -10 0 -10 5 -20 5 -5 5 -5 0 -10 -5 -10 0 -10 0 -25 -5 -5 -5 -20 -10 -5 0 -5 -10 -15 -5 -5 10 -15 0 -10 0 -5 -5 -5 5 0 5 10 5 20 5 20 10 10 10 5 5 5 0 5 5 5 5 25 20 5 0 0 10 5 10 20 5 10 15 5 0 30 5 25 0 20 -5 15 0 10 0 10 5 15 15 10 5 10 10 10 5 15 15 -10 -5 -10 -10
;
-420 5330 5 0 10 0 -5 -5 -10 -5 -10 -5 -5 0 -5 5 -5 0 -10 5 0 15 10 0 15 0 10 -10
;
-130 6055 0 -10 5 5 10 -10 5 0 5 5 0 -5 -10 -20 0 -10 -5 0 0 -10 -5 -5 -5 -5 -5 0 5 15 0 5 0 5 0 5 -10 0 -10 -5 0 5 0 5 -10 0 -5 0 0 5 5 0 10 0 15 5 -10 10 -10 5 5 5 10 5 5 0 5 0 0 -5
;
-305 5905 0 -5 5 0 10 0 10 0 5 -5 -5 -5 -5 0 -15 5 -15 -5 -5 5 -5 0 0 5 -5 -5 -5 0 0 5 0 5 5 10 5 0 10 0 10 -5 5 0 0 -5 -5 0
;
-580 5635 -40 -5 -10 0 -5 0 5 5 10 0 5 15 -15 5 0 5 10 5 5 0 5 0 5 -5 10 -5 10 -5 10 0 -5 -15
;
-615 5595 5 -15 5 -10 -5 -5 -15 -5 -5 0 5 5 -5 10 0 5 -5 -5 -10 -5 -5 0 5 5 0 5 0 5 5 0 5 0 5 0 10 5 5 5
;
-620 5835 -15 -15 -5 -5 -15 -5 10 0 5 0 0 -5 0 -5 -20 -5 -10 -5 -10 -5 -5 0 -5 -10 -5 0 -5 0 -10 5 15 5 0 5 10 0 0 5 -15 0 -5 5 5 5 -5 0 -5 5 0 5 0 5 5 0 5 5 5 -5 5 0 10 0 5 0 5 0 -10 10 5 0 20 10 25 10 5 0 5 0 0 -5 0 -10
;
-615 5750 0 -5 0 -5 0 -5 0 -5 5 0 5 0 15 -5 20 0 5 0 -5 -5 -10 -5 -10 -10 -5 0 -5 0 -5 15 -10 0 -10 0 -5 0 -5 5 -10 10 -25 0 -5 5 0 5 5 5 5 0 5 0 0 5 20 5 5 5 5 0 5 0 10 -5 0 -10
;
-620 5410 -10 0 -5 0 -5 -5 -5 0 -10 0 -10 0 0 5 0 5 0 5 -10 0 -5 0 -5 5 0 5 -5 5 -5 0 -5 5 -5 0 -10 -5 -5 -5 5 -5 -5 -5 -10 -5 -5 -5 -5 5 -15 0 -5 0 -10 5 -15 0 -5 10 -20 10 -5 5 5 5 5 0 25 5 5 5 -5 5 -10 0 0 5 5 0 5 0 5 0 5 5 10 0 5 0 5 10 5 5 5 10 0 5 20 5 0 -5 10 0 5 5 10 10 5 0 10 0 10 0 25 5 10 0 10 -5 10 0 10 -5 5 -10 15 -15 15 -10 0 -5 -5 -5 -15 0 0 -5 10 0 5 0 15 0 5 -5 5 -5 5 -5 -5 -5 -5 5 -5 5 -5 0 0 -5 0 -10 0 -5 10 0 -5 -10 -10 0 -15 0 0 -5 -5 -5 -5 -5 -5 -5 -10 0 -10 5
;
3820 4710 -35 0 -10 0 -20 -5 -20 -15 -15 0 -15 0 -10 -5 -15 -15 -10 5 -15 0 -10 0 -15 -10 -10 0 -20 0 -15 -5 -45 -20 -15 -20 -5 -5 -5 0 -10 -5 -5 0 20 15 10 5 0 5 -5 10 -20 -20 -10 0 -10 -5 0 -15 0 -5 5 -10 10 -15 -5 0 -15 5 0 10 -10 10 -20 0 -5 -5 -10 10 -15 5 -5 0 -10 0 -25 10 -15 0 0 -5 -5 -5 -10 0 -5 -5 -20 10 -5 5 -25 -10 -15 5 -30 -5 -15 5 -30 10 -10 5 -10 0 -5 0 5 5 5 0 10 0 0 5 0 5 -15 0 -15 0 -10 5 -5 5 15 0 20 -5 25 0 20 0 5 0 15 10 5 0 -25 -5 -20 5 -10 5 -10 5 0 10 0 5 0 15 -10 10 0 5 -10 5 10 -10 0 -10 5 -5 0 -25 -5 -5 -5 0 -15 0 -10 0 0 15 -5 -5 -10 -10 -10 -5 -15 0 -35 -5 -5 -10 -5 -10 -5 -5 0 -5 -15 -15 -30 -25 -20 -5 -10 -5 -10 0 -10 0 -5 -5 -5 0 0 -10 5 -5 10 -20 -5 -10 -5 5 -10 5 -15 5 -20 0 -15 -10 -15 0 -10 0 -5 0 0 -5 5 0 -5 0 -30 5 -15 5 -10 10 5 5 5 0 15 0 5 0 0 5 0 5 0 5 5 10 10 5 10 5 0 10 10 5 10 5 0 10 5 5 -5 10 0 5 0 5 0 5 10 5 10 5 5 -5 0 -10 5 0 5 5 5 0 5 0 5 0 5 0 5 -5 5 0 5 0 5 5 5 0 10 -10 5 0 20 5 5 0 -20 15 0 5 0 10 -5 10 0 5 -20 5 -10 5 -5 0 0 5 0 5
-5 5 0 5 5 5 0 5 -5 5 -5 0 -5 5 -5 5 -15 5 -5 0 0 5 -5 5 5 5 5 5 0 10 0 5 0 10 -5 5 -5 5 -5 -5 -10 0 -5 0 -5 5 -10 10 -15 5 -5 0 -10 -5 -5 5 -5 0 0 5 -5 5 -15 0 -5 0 0 5 -5 0 -10 5 -5 0 -10 5 -10 5 -15 0 0 5 -10 -5 -5 -5 -5 5 -10 -10 -25 0 -10 0 -5 5 -20 -10 -5 -5 -5 0 -10 0 -15 -5 0 -10 -5 -5 -10 -5 -25 -5 -20 0 -25 -5 -30 -10 -10 -5 -5 -5 -10 0 -5 5 -20 15 -5 5 -10 0 -10 0 -10 -5 -10 0 -15 5 -5 0 -30 5 -5 0 -25 0 -20 10 -5 0 -5 -5 -5 -5 -15 -5 -5 0 0 5 0 5 -5 5 -5 0 -5 0 -5 0 -5 5 -10 5 -10 5 -5 0 -5 5 0 5 -5 0 0 5 -10 0 0 15 15 15 5 5 5 10 5 10 5 5 0 5 5 0 5 5 10 -5 10 -5 5 5 0 5 -10 5 -5 0 0 5 0 5 5 5 -5 5 -5 15 0 5 5 5 20 15 5 10 10 5 20 15 15 10 10 10 15 10 5 5 25 0 5 5 5 5 5 5 0 5 -5 10 -5 5 0 5 5 0 5 5 -10 10 -5 5 -10 15 -15 10 -5 5 0 5 5 5 -5 5 -5 5 0 5 0 5 5 5 5 0 10 0 5 -5 10 0 5 0 15 5 15 15 0 5 5 0 15 5 10 0 10 0 15 0 15 0 5 5 20 0 35 -5 20 0 15 0 30 -5 15 0 5 -5 10 0 20 -5 20 0 10 0 10 0 10 -15 5 0 5 0 10 0 15 0 10 -5 0 -5 5 0 5 5 5 5 15 -5 10 0 5 5 5 0 10 0 10 -5 15 0 5
0 5 -10 5 0 5 0 5 5 5 5 10 0 5 0 0 5 5 5 5 0 5 -5 10 -10 5 -10 5 0 10 0 10 5 15 0 20 0 15 5 10 0 5 -5 10 -5 5 -5 10 -10 10 0 5 5 5 5 -5 5 0 5 -5 10 0 5 5 10 5 5 0 5 10 10 10 5 15 10 10 5 5 -5 5 0 15 5 20 0 20 0 5 0 10 -5 5 0 10 0 5 0 10 5 10 0 5 15 5 5 5 0 5 0 15 0 15 -5 10 0 25 10 15 0 15 0 15 0 15 0 5 -5 10 -5 10 -10 10 -15 30 -20 0 -5 0 -5 -15 0 -15 0 0 -5 5 -5 5 -5 0 -5 0 -10 5 -5 5 -5 -5 0 -5 -5 5 0 25 0 10 -5 10 -5 5 0 10 5 15 0 5 0 5 0 0 -10 5 -5 5 0 5 0 5 0 5 -5 -5 0 0 -5 5 -5 5 -10 0 -5 5 0 0 -5 -5 -5 0 -5 0 -5 10 -10 5 0 5 -10 5 0 15 5 10 5 10 -5 10 0 10 -5 5 -5 5 0 5 0 15 0 5 -5 5 -5 10 5 5 5 25 5 15 0 10 5 10 0 5 0 10 -5 10 -5 0 -10 10 -10 25 -15 10 -5 5 5 5 0 5 10 5 0 20 -10 10 0 10 0 15 -5 10 -10 15 0 5 5 5 0 5 0 5 -5 5 -5 5 0 10 0 20 -10 15 -10 10 0 5 5 10 0 5 0 0 -5 -5 -5 0 -5 10 -10 0 -5 -5 -5 -5 -5 -5 -5 -10 -10 -15 0 -5 -5 0 -5 5 -5 10 0 15 -5 0 -5 -10 0 -10 0 -5 0 -5 -5 -5 -10 0 -5 10 -5 10 0 0 -5 5 -10 0 -5 -5 0 0 -5 5 0 5 -5 -5 -10 -10 -10 -5 -10 5 -5 -5 -5 -10 0
-25 0 -25 0 -10 0 -15 0 -10 0 -10 -15 -5 -5 -15 -5 -15 0 -5 -5 -5 -5 0 -10 0 -5 -5 0 0 -5 5 0 5 0 0 -5 -5 0 -5 -5 0 -5 0 -5
;
4150 4150 10 0 10 -5 10 0 10 5 20 0 10 0 10 0 5 -5 10 0 5 0 5 10 5 0 0 5 10 0 5 0 5 -5 0 -5 10 -5 15 -10 10 -5 0 -5 5 -5 10 0 5 0 5 0 5 -5 0 -5 0 -5 5 -5 10 -5 5 0 5 -15 0 -10 0 -5 -5 -10 -10 -5 5 -5 0 -5 0 -5 10 -10 0 -10 -5 0 15 -10 15 -5 5 0 20 5 10 0 10 -5 15 -10 20 -15 0 -5 5 0 0 -5 -5 5 -15 5 -10 0 -5 -10 -5 -25 -5 0 -10 0 -15 0 -5 0 -5 0 5 -5 0 -5 0 -5 5 -5 10 -5 0 -5 -5 -5 0 -5 0 -5 10 -10 0 -15 5 -5 0 -10 0 -15 0 -5 10 0 5 0 0 -5 -5 -5 -5 -5 0 -5 0 -5 -10 -5 0 -10 -5 -5 15 -5 5 0 15 -10 5 -5 -5 -5 0 -5 5 -5 -5 -5 0 -5 5 -5 10 -5 10 -5 0 -5 -5 -5 0 -5 -10 0 -5 5 -5 -5 -5 -5 -10 -5 -5 -5 -5 0 -5 0 -5 0 0 5 0 15 0 5 -5 5 -5 0 -5 0 -5 0 -5 -5 -10 -5 -15 5 -15 0 -5 0 -20 5 -5 0 -5 5 -10 0 -15 -5 -10 5 -10 0 -10 -10 -20 -10 -10 -5 -5 15 -5 5 -5 0 -5 0 -10 -10 -15 -5 -15 0 -25 -5 -15 -5 -10 0 -15 5 -15 0 -15 0 -10 0 -25 -10 -45 -15 -30 -10 -20 -5 -15 0 -25 0 -20 0 -15 0 -5 0 -10 10 -15 5 -5 5 -10 0 -10 0 -30 -10 -10 -5 -10 0 -20 -5 -5 -5 -10 0 -15 0 -15 0 -5 5 -5 5 -15 5 -15 0 -5 -10
-5 -20 0 -5 10 -20 -10 -5 -5 0 -10 0 0 -5 -5 -15 -10 -5 -5 0 -5 -10 -20 5 -5 0 5 10 -5 15 -10 15 10 10 15 10 15 15 0 10 0 5 -5 5 -10 5 -15 -5 -10 -5 -5 -5 -10 -5 -5 -5 -5 -5 -15 -5 -20 10 -25 10 -15 5 -10 0 -10 0 -30 -20 -30 -25 -5 -5 -25 -10 -20 -5 -5 0 -35 -5 -15 0 -15 -5 -25 5 -15 10 -10 5 -15 20 -15 10 -20 5 -45 20 -10 0 -30 5 -30 0 -5 -5 -5 -25 -5 -10 0 -15 -5 -5 -5 0 -10 5 -5 0 -15 -5 -30 -10 -10 0 -35 10 -15 5 -5 10 -5 10 -5 10 0 5 0 5 -10 0 -5 -5 -10 5 -10 0 -20 10 -20 0 -10 -10 -10 -5 -10 0 10 10 -30 0 -15 -5 -10 0 -10 0 0 5 10 0 10 5 30 0 5 5 10 5 15 10 0 5 -10 0 -50 -5 -30 0 -5 0 -5 0 0 10 5 5 5 -5 20 5 -5 10 -10 5 0 5 -10 0 -10 5 0 10 -5 10 -10 5 5 5 15 5 0 15 0 10 -10 0 -20 5 -5 0 -10 10 -10 5 -10 0 0 -5 -10 0 -5 5 -10 5 -5 5 5 5 5 0 5 10 -10 10 5 5 5 5 5 0 10 -10 0 -5 0 -10 5 -5 5 5 5 0 10 -5 25 5 5 5 -20 0 -5 5 -5 5 -5 10 -5 5 5 5 10 5 10 10 -5 0 -5 5 -5 -5 -5 5 0 5 5 5 0 5 -15 15 0 5 0 5 10 5 10 10 0 5 -5 0 -35 -5 -15 0 -25 -5 0 5 0 5 5 10 0 20 5 15 10 0 20 20 25 20 25
0 10 5 20 0 0 -5 5 0 15 -10 25 5 5 0 5 5 -10 10 10 0 15 0 0 -5 -5 0 0 -5 0 -5 35 5 35 0 10 0 25 0 5 0 -10 5 -5 5 -5 0 -5 5 15 10 10 0 45 5 35 5 -5 0 -45 5 -10 5 -15 10 -5 5 0 10 5 10 5 0 15 5 60 -10 45 5 45 -10 45 0 10 5 10 15 65 30 20 15 25 5 40 10 35 10 10 0 80 -5 55 0 25 10 15 0 0 -5 -5 -5 0 -5 10 -10 10 -5 25 -10 35 5 10 0 5 0 15 -25 10 -10 10 -10 10 0 10 10 5 0 15 0 20 -5 5 -10 40 -10 30 0 15 -10 50 -5 15 0 30 5 60 10 35 -10 10 -5 10 5 15 -5 10 0 45 15 10 10 15 0 15 5 30 15 10 10
;
2800 4195 0 -10 5 -10 15 -20 15 -10 60 -20 10 0 0 -10 -5 -10 -5 -5 -15 -5 -50 10 -15 5 -5 -5 -20 -5 -15 0 -25 -5 -5 -10 -20 -15 -30 -15 -20 -5 -30 -25 -10 -15 -10 0 -5 -5 0 10 5 5 0 5 0 5 10 10 10 5 25 10 10 10 -20 -5 -25 0 -15 0 -10 0 -5 10 0 5 5 0 10 10 5 5 10 5 0 5 0 5 0 5 0 5 0 10 20 10 5 0 0 5 0 10 0 10 -5 0 -5 5 -5 0 -5 5 -10 0 0 5 5 0 0 5 15 5 5 0 0 5 5 5 10 0 10 5 10 0 5 5 5 0 20 5 5 0 5 0 5 -5 10 -10 10 -5 5 5 5 0 10 0 5 0 5 5 5 0 10 -5
;
1150 3320 0 -5 -5 -20 0 -5 0 -10 0 -15 10 -15 0 -5 -5 -5 -15 -5 -20 -10 -15 -10 -15 -5 -10 -10 -5 0 -10 -5 0 -5 -5 -10 -10 -5 -15 -5 -10 -10 -5 -5 -5 -10 5 -20 10 -20 0 -10 0 -10 -5 -5 -5 -15 -10 -5 -10 -15 -5 -5 -10 -5 -15 -5 -15 -5 -5 20 -5 20 -5 20 -5 30 -5 20 -10 25 -5 25 -5 20 -5 5 -15 10 -15 10 -20 10 -15 15 -5 15 -10 25 -10 10 0 5 -20 5 -15 10 -5 10 -5 20 -10 15 -5 15 0 15 0 10 5 5 20 10 10 15 10 5 10 5 5 5 10 10 5 10 0 10 5 15 0 10 10 10 -5 10 -5 10 5 20 -5 5 0 5 -5 10 0 5 5 20 0 15 5 15 0 5 -5 5 -10 5 5 5 10 10 10 10 5 5 10 5 0 5 0 5 20 5 25 15 10 5 55 15 5 0 10 -5 -5 -5 0 -5 5 -5 5 5 0 5 10 0 10 0 10 -5 0 -15 15 -20 -5 -5 10 -5 10 5 5 10 20 5 20 10 10 0 5 -10 5 -10 -10 0 -10 -10 -15 -25 -15 -10 -15 -10 0 -5 0 -5 0 -15 10 -15 10 -10 10 -5 20 -10 0 -10 5 -10 0 -10 5 -10 -15 -20 -10 -15 -15 -20 -15 -15 -35 -20 -10 -5 -5 -10 0 -5 0 -10 10 -20 15 -10 15 -10 25 5 0 -10 0 -10 15 0 5 5 5 10 15 -10 5 -20 10 -5 0 -5 -5 0 5 0 10 -5 5 0 10 0
;
950 4750 5 0 5 -5 0 -5 -5 -15 -5 -10 0 -5 0 -5 10 0 15 0 10 -5 5 -5 10 -5 15 -5 5 0 15 15 5 -5 5 -5 0 -5 -5 -10 0 -10 5 -5 0 -5 -10 0 -10 0 -5 5 -5 0 -5 0 -5 -5 0 -5 0 -5 5 -5 0 -5 5 -5 0 -5 -5 0 -5 0 -10 10 -5 0 -10 0 -15 -5 -5 0 -5 0 -5 5 -5 10 0 5 -5 0 -10 0 -5 0 0 -10 0 -10 -5 -10 -15 -10 -5 -5 0 -5 0 -5 5 -5 -5 -5 -5 0 -5 0 0 5 -10 10 5 5 -5 5 -15 0 -10 5 -10 10 0 5 0 10 0 5 -5 0 -5 0 -5 -5 -5 -5 -15 -10 5 -5 -5 -5 -10 -10 0 -5 -15 -5 -5 -5 -20 5 -5 5 -10 -5 -10 -5 -20 0 -10 0 -5 5 -5 5 -5 5 -5 5 -5 5 -5 0 5 15 -5 5 5 5 -5 0 -15 5 -15 0 -15 -5 -5 -5 -5 -5 5 0 0 -5 -5 -5 -10 -5 -10 0 -5 0 0 5 10 5 5 5 0 5 0 5 -5 5 5 5 5 5 0 5 15 10 10 5 5 10 0 10 20 5 0 5 5 0 10 10 15 10 5 5 0 5 -10 0 0 5 5 5 10 5 10 0 0 -5 5 0 5 0 10 0 5 0 5 5 5 5 10 5 10 -5 25 0 15 5 10 0 15 0 5 0 5 0 5 0 5 0 0 5 -10 0 -5 0 0 5 5 5 5 0 5 5 5 -5 15 -5 5 0 5 0 0 -5 5 0 25 0 5 0 15 -5 15 -10
;
1905 5785 -5 -5 -5 -5 -5 0 -10 -5 0 -20 10 -10 -5 0 -5 -5 -5 -5 -5 -5 -15 -5 -5 -5 -10 -5 -5 -10 -10 -5 -10 -5 5 10 10 10 -10 5 -5 5 -5 5 5 10 0 10 0 10 5 5 10 5 10 10 15 10 15 0 10 0 5 5 5 0 5 0 10 -5
;
1655 5630 -5 -5 -5 0 -5 5 0 20 0 5 25 35 10 0 10 20 5 5 5 10 5 5 5 5 5 0 0 -5 -5 0 0 -5 0 -5 -15 -20 -5 -15 -5 -5 -25 -50
;
1140 5905 5 -15 10 0 10 5 5 5 5 15 5 15 -5 15 -5 10 0 5 15 10 5 10 5 5 5 5 5 0 10 0 15 5 10 10 10 5 0 15 0 5 5 5 5 10 -5 10 -10 15 -15 20 0 10 5 0 10 5 25 0 5 5 0 5 10 5 0 10 5 5 -15 10 -15 10 -10 0 -20 10 -15 5 10 30 5 15 0 5 0 10 -20 30 0 5 5 5 -5 15 0 5 5 5 5 5 -5 10 -15 20 20 20 -5 10 15 5 25 20 10 10 5 0 10 5 20 5 20 0 10 0 35 0 30 -5 5 5 5 5 10 5 0 10 -5 15 0 5 -25 5 -20 10 25 20 20 15 25 20 10 10 5 5 5 35 5 10 5 5 0 5 -5 10 -5 20 35 0 15 0 10 5 20 5 15 5 -10 20 15 5 35 20 35 25 15 5 0 5 5 5 -10 10 -5 5 -15 15 5 5 10 0 15 5 10 5 5 5 20 25 35 15 20 5 20 -5 35 -10 15 15 5 5 10 5 -5 10 0 15 0 10 15 0 10 0 35 -5 10 0 20 0 20 -5 45 -5 15 -5 10 0 10 5 20 10 -30 5 20 5 10 5 5 10 5 10 0 5 -5 5 -20 5 40 5 10 0 30 -5 0 -5 0 -5 30 -5 5 -5 15 -10 5 0 15 -5 10 -5 15 -5 15 -5 20 0 15 -5 45 -5 5 -5 10 -5 15 -5 10 -10 10 0 5 -5 10 -10 20 -5 -15 -10 0 -5 0 -10 5 -10 -5 -5 -5 -5 0 -5 10 0 10 0 10 -5 5 -5 -5 -5 -10 -5 -5 -5 5 -5 5 -10 5 -5 10 -5 10 -5 0 -5 5 -5 -5 0 -5 -10 0 -5 -5 -5 -10 -10 -5 0 0
-5 -5 -5 5 -10 0 -5 0 -5 5 0 15 -5 10 -10 5 -5 10 -20 -25 0 -20 5 -10 -5 -20 0 -20 0 -5 -5 -5 0 -20 5 -15 5 -15 -5 -5 0 -10 5 -5 0 -5 0 0 -5 -5 -5 -5 -15 -15 0 5 -5 -5 0 -20 0 0 -5 5 -5 -5 0 0 -5 -20 0 -15 0 -5 -5 5 0 5 -5 0 -5 -5 0 -10 5 -5 0 5 0 5 -5 5 -5 5 -5 -5 0 -10 -15 -15 -5 -10 -5 -5 -10 5 -5 10 -5 5 -5 5 -10 10 -10 0 -5 -5 0 -20 -10 -25 -10 -25 -35 -5 0 -25 -10 -10 -5 -15 -5 -30 -5 -10 -5 -10 -10 -5 0 -5 5 -10 0 0 -5 0 -5 -15 10 -5 -5 -5 -10 -20 -10 -25 0 5 -5 -5 0 -5 0 -10 0 -5 0 0 -5 -5 -10 -15 0 -5 0 -5 -5 20 0 0 -5 -5 -5 -20 -5 -5 -5 -5 0 -10 0 5 0 0 5 -15 0 -5 5 0 -5 5 -5 0 -10 -5 -5 5 0 5 0 5 -5 -10 0 -10 -10 -15 0 -5 -5 -10 0 -5 5 -10 0 0 -5 -5 0 10 -10 10 -10 10 0 -10 -5 -5 -5 -5 -15 -5 -5 0 -10 0 -5 0 -5 5 -5 -10 0 -15 0 0 -5 -5 -10 0 -5 0 -5 0 -5 5 -5 0 -5 -5 0 5 -5 0 -10 0 -15 0 -5 10 -15 -5 -5 0 -5 10 -5 10 0 10 0 5 0 5 -5 0 -5 10 0 10 5 10 0 5 -10 15 -10 10 -5 15 0 15 -10 0 -10 5 -5 20 0 5 -5 5 -5 5 -5 5 -10 -5 -10 -5 0 -20 -10 -5 -5 -5 -5 -20 -5 -5 0 -5 -5 -10 -5
-5 5 -20 -10 5 0 15 -5 5 5 5 0 10 5 5 -5 5 5 5 0 5 0 5 -5 -10 -5 -10 0 -5 -10 -5 -5 0 -5 -20 -5 -15 -5 -10 -5 -10 0 -10 -5 -20 -5 -10 -5 -25 -10 -10 -5 -35 0 -35 0 -10 0 10 0 10 -5 10 0 20 0 10 0 15 -10 -15 -5 -15 0 5 -15 5 -10 -5 -5 0 -25 -10 0 -5 -10 5 -5 0 -10 0 -10 5 -5 0 -5 -15 -20 0 -5 0 -5 5 -10 -10 -10 -5 -15 -5 -10 -15 -10 -5 -10 -15 -30 -10 -5 -5 0 -15 0 -5 5 -15 0 -15 -5 -30 0 -25 0 -10 0 5 -10 -10 -5 -10 5 -10 -5 -5 0 -15 -10 -5 -5 0 -10 10 -10 5 -10 -15 -15 -10 0 -30 5 -50 -10 -40 5 5 10 0 5 0 5 5 10 -5 5 0 5 -10 10 -25 25 -10 10 -5 5 5 0 20 -5 5 0 5 0 -5 10 -5 5 -5 5 10 0 10 0 5 5 0 10 -10 5 -10 0 -15 15 -15 10 -25 35 -10 20 -10 0 -5 5 0 10 0 10 -15 0 0 5 -5 20 -15 5 -10 10 0 25 -10 5 -10 -5 0 5 0 10 -5 20 0 15 -5 5 0 10 0 5 5 5 10 0 10 -5
;
315 3980 10 -5 10 5 5 0 5 -5 0 -5 -5 -5 -5 -10 -5 -5 -5 -10 -10 -5 -10 -5 -15 5 -10 5 -5 0 0 10 -5 5 -5 0 -5 0 -10 -5 -5 5 -5 0 -5 0 0 5 45 25 10 5 25 5 5 0 -5 -5 5 0 0 -5 -5 0 0 -5
;
-180 4340 0 -5 5 -5 5 0 5 0 10 0 10 -5 5 0 0 -5 0 -5 -5 -5 -5 -5 5 0 5 0 5 0 5 5 0 -5 10 -5 25 -5 10 0 10 0 0 -5 15 -10 5 0 5 0 10 0 5 5 5 0 5 -5 5 0 5 -5 5 -5 5 0 25 0 5 0 5 0 10 0 10 0 15 0 0 10 0 5 5 0 5 0 25 -5 10 -5 10 -5 10 0 5 0 10 -10 -5 -5 5 -5 0 -5 5 0 5 0 5 0 10 5 15 -5 10 0 0 -5 5 -5 5 0 5 5 10 0 15 0 20 -5 10 0 0 5 5 0 5 0 5 5 10 0 5 0 10 0 10 0 5 0 5 -10 5 0 0 -5 -10 -5 -5 0 0 -10 5 -5 5 0 0 -15 -10 -10 -15 -10 -70 -30 -15 -15 -5 0 -55 -10 -35 -10 -15 -5 -25 -15 -10 -10 10 0 10 -10 -5 0 -15 -5 -5 -5 -5 0 -25 -30 -20 -20 -10 -10 -10 -10 -30 -40 0 -10 15 -35 5 -10 10 -5 20 -10 5 -5 -5 -5 -20 -10 -35 -15 -10 -15 -5 -10 -10 -5 -5 -15 -5 -10 0 -5 -5 -10 0 -5 10 -5 -5 -5 -5 0 -15 -5 -40 0 -30 -15 -15 -15 -15 -30 -15 -15 -10 -5 -10 5 -15 5 -15 -5 -5 -5 -15 -5 -10 5 -25 0 -10 0 -20 -5 -15 5 -25 0 -50 -5 -10 0 -5 -5 -15 -15 -30 0 -20 -10 -10 -5 -10 -10 0 -10 -5 0 -5 0 0 -10 -10 0 -10 0 -15 5 -15 10 -10 0 -10 15 -10 10 0 10 0 5 -15 5 0 10 5 10 10 5 5 0 -10 0 -10 -5 -10 10 -40 25 5
5 0 5 -10 -10 -5 0 -20 0 -20 0 -5 25 -5 5 0 10 5 15 5 5 10 10 10 10 15 5 5 0 0 5 5 10 -5 0 -10 0 -25 25 0 5 5 5 0 10 0 5 10 5 5 10 10 5 5 10 0 5 -5 5 -10 5 -15 20 -5 10 0 5 -10 5 -10 10 10 5 35 0 5 0 5 10 10 15 0 5 0 5 -15 10 5 5 5 5 10 5 5 5 0 5 -5 0 0 5 0 5 0 10 5 5 -5 15 0 10 -10 10 5 5 10 5 10 10 15 10 15 5 10 10 5 5 5 5 -5 5 -5 5 -10 0 -10 0 -5 0 0 5 0 10 0 5 -5 5 0 5 -10 0 -10 0 -5 0 -20 0 -5 0 -5 5 -5 -5 0 -5 -5 -5 -15 0 -10 0 -10 0 -5 0 -5 5 -20 -5 0 5 -10 -5 -10 -5 -5 0 -5 5 0 5 0 5 5 5 0 5 -5 5 0 5 -5 0 -5 -5 -25 -5 -5 0 -10 -5 -10 -5 -5 0 -5 0 0 15 15 10 5 5 -5 5 -5 0 0 5 5 0 0 5 -5 5 0 10 0 5 0 5 -20 -5 -5 0 0 5 10 10 0 5 -10 0 -10 5 -5 5 -5 10 0 5 5 10 10 5 10 5 15 10 20 -5 10 5 15 5 5 0 10 5 0 5 -5 5 5 5 10 5 15 5 15 0 15 5 10 0 10 0 10 -5 15 -10 20 -5 15 5 30 0 15 0 25 0 10 0 25 5 20 -5 35 -5 20 -5 60 -10 20 0 30 5 10 5 15 0 15 0 10 0 10 -5 35 -10 10 10 10 0 25 -5 25 -5 15 -5 20 5 15 5 5 0
;
2255 4905 -5 0 0 -5 -5 -5 -5 -10 -5 -10 -5 -5 -15 -15 0 -15 -5 0 -35 -5 -5 0 -5 5 -5 5 -5 5 -5 0 -5 5 -5 0 -20 -5 -15 0 -5 0 -15 5 -20 0 -15 0 0 -5 -15 -20 -20 -10 -20 -5 -5 0 -10 0 -10 5 -5 0 -10 0 -5 -5 -5 -5 -20 -5 -35 0 -10 -5 -5 -5 0 -5 5 -5 -5 -5 -25 0 -35 -5 -20 0 -20 0 -10 5 -15 10 -20 10 -15 0 -5 5 -5 5 -10 10 -10 20 0 5 5 5 5 5 0 5 5 10 5 10 10 5 5 0 10 0 20 0 10 0 15 5 10 5 5 0 0 5 5 0 10 5 5 0 0 5 0 10 5 5 20 10 5 0 0 5 10 0 5 5 5 5 10 0 5 0 5 0 5 0 10 0 0 -5 0 -5 20 0 10 10 5 5 10 0 5 5 5 0 5 -10 5 -5 5 -5 10 0 0 -5 5 -5 0 -5 -5 0 0 -5 5 0 5 0 5 0 15 0 5 5 5 5 10 5 5 0 5 5 5 0 10 0 5 0 5 0 15 -5 5 0 5 -5 10 0 5 5 10 5 5 0 5 5 15 0 30 -5 5 0 20 -5 5 -5 5 -5 0 -5 20 -5 25 -5 10 -5
;
1650 4650 -5 0 -15 5 0 -5 -5 0 0 -10 0 -5 -15 5 -5 -5 -5 -5 -5 0 -10 -5 -5 0 -10 -5 -5 0 -5 -5 0 -5 5 -5 5 -5 -5 -10 0 -5 -20 -5 -15 -5 -5 -5 10 -5 -5 -5 0 -5 5 -5 0 -5 -10 0 -15 0 -15 5 -5 0 -5 -5 -5 5 -5 0 -10 5 -5 5 0 5 -5 0 -5 -5 -5 -10 -10 0 -5 0 -15 0 -5 0 -10 0 -5 0 0 -5 -5 0 -30 5 5 5 5 5 10 0 5 0 5 0 -5 10 -15 5 -5 5 -5 0 -5 5 5 10 0 5 -10 -5 0 5 0 5 5 5 5 5 5 0 0 5 -10 0 -5 0 -5 0 -5 0 0 5 0 5 10 5 5 5 10 5 5 0 0 5 5 0 10 0 10 0 5 0 10 -5 15 0 15 0 5 -5 5 0 5 0 5 0 0 5 10 0 5 5 5 5 5 5 5 0 5 0 5 5 20 0 25 0 10 0 10 5 10 0 20 0 5 0 0 10 5 5 5 0 20 0 0 -5 5 -10 5 0 0 -5 0 -5 10 -10
;
2270 4425 -5 -5 -5 -5 0 -5 -15 -10 -5 0 0 -5 -5 -10 0 -5 5 -5 0 -5 5 -5 0 -5 5 -10 5 -5 15 -5 5 -5 5 -5 5 -5 15 -5 -5 -5 0 -5 -5 0 -5 -10 -5 0 -10 -10 -15 0 -5 -5 -5 0 0 -5 0 -5 0 -5 0 -5 0 -10 5 -5 5 0 -5 -5 -5 -10 -5 0 -5 -5 -5 0 0 5 -5 0 -10 -5 -10 0 -5 0 -10 0 -5 0 -5 0 -5 -5 -15 0 -5 0 0 5 -5 5 5 0 5 5 15 20 0 5 -5 5 -5 0 -25 5 0 10 -10 0 -5 5 -5 5 -5 10 -10 5 -10 0 -5 5 -5 0 -5 5 0 5 -5 0 -5 0 -10 -5 5 -5 0 -5 0 -5 -5 0 -10 -10 -5 0 5 -5 -5 -5 -10 0 0 5 -10 5 -10 0 -20 15 -10 0 -5 0 -15 5 -5 0 -5 5 -15 15 -10 5 -10 5 0 5 0 5 5 5 5 0 5 0 5 -5 5 0 5 5 0 5 0 5 -15 15 -10 10 0 5 5 0 5 0 10 0 10 0 5 0 0 5 -5 0 -10 10 -10 10 -10 5 -10 0 0 5 -5 0 5 5 0 10 0 5 5 5 10 10 5 10 0 5 0 5 -5 0 -5 0 -10 0 -10 -5 -5 0 0 5 5 0 5 5 -5 20 10 0 0 5 5 -5 10 0 10 0 0 5 0 5 -5 0 -10 5 -15 5 -10 5 0 5 5 5 0 5 -10 0 -5 5 5 5 -5 10 -5 10 5 0 0 5 0 5 5 0 5 0 5 5 5 0 5 0 5 0 10 0 5 5 5 0 5 5 10 5 5 0 10 0 15 0 10 0 20 0 5 0 5 -5 5 -5 5 -5 10 -5 10 -5 5 -5 5 -5 5 -5 5 0 0 -5 5 -5 -5 -5 5 -5 0 -5 -5 0 5 -5 5
0 10 -10 5 -5 10 0 5 0 10 -5 15 -5 5 0 0 -5 5 0 0 -5 -5 0 -5 -5 0 -5 -5 0 5 -5 5 0 10 -5 -5 0 -5 -5 -5 0 -5 0 15 -5 10 -5 5 -5 10 0 15 -5 15 -5 5 -5 10 0 15 15 15 0 15 -5 5 -5 5 -5 -5 0 -10 0 -5 0 -5 -5 0 -5 5 -5 5 -5 5 -5 5 0 0 -5
;
2095 5530 -10 -10 -25 -20 10 -5 5 0 15 -5 10 0 20 5 0 15 5 15 5 0 10 0 5 0 10 -5 15 -5 20 -5 15 -5 10 0 20 0 20 0 10 -10 10 0 10 -10 -15 -20 0 -10 0 -5 5 -10 0 -5 -60 0 -50 5 -50 0 -50 0 -45 0 -30 5 -25 0 -5 0 15 10 10 10 10 10 0 10 0 5 15 5 30 0 10 5 20 10 15 15 5 5 5 0
;
2820 4545 10 -10 15 -5 30 -5 5 0 -5 0 0 5 5 0 10 0 15 0 15 10 20 0 15 -5 10 -5 5 -5 0 -5 0 -5 -5 -15 -5 -10 -5 -5 -50 -10 5 5 -5 5 0 5 5 10 -10 0 -5 -5 -5 -5 0 -10 -5 -5 0 -5 0 -5 -5 -5 0 -5 10 0 -5 -5 -15 -15 -5 -5 0 -30 -5 -20 0 -5 -20 0 -5 0 -15 0 -15 5 -10 10 -5 10 -15 -5 -5 0 -5 5 -10 0 -10 0 -35 15 -25 0 -35 -5 -30 -10 -25 -15 -15 -10 -10 -5 -20 -5 -35 5 -35 5 -35 5 -20 -5 -30 5 -40 5 -30 0 -35 0 -5 0 0 5 0 5 5 5 10 0 0 5 5 5 -10 5 -15 5 -10 5 0 5 -5 0 -5 5 -5 5 -5 5 0 5 5 5 5 0 10 0 5 0 -5 5 -5 5 -15 5 -15 0 -15 -15 -10 0 -5 5 -15 5 -15 5 -10 0 -5 5 -10 5 -15 5 5 0 5 0 5 5 5 0 -10 5 -5 0 -5 5 5 0 0 5 5 5 5 0 0 5 -5 0 0 5 -5 0 -15 5 -10 5 -5 0 -10 0 -5 5 -10 10 -5 0 -5 5 5 0 0 5 -5 5 5 5 -5 5 0 5 -5 0 -5 5 -5 5 -5 5 -10 5 -10 5 -5 5 -5 5 5 5 20 0 10 0 5 0 5 0 5 5 0 5 10 0 20 0 5 5 5 0 0 5 5 5 5 0 0 5 0 5 5 5 0 5 5 0 5 5 10 5 0 5 0 5 10 10 5 5 0 5 0 5 5 5 10 5 5 15 5 5 5 0 5 5 0 10 5 5 5 0 10 10 5 5 5 5 5 0 5 0 10 0 5 0 5 0 10 5 15 10 5 5 15 5 5 5 5 5 5 0 20 -10 25 0 5 0 30 -5 5 0
15 -5 10 0 10 5 10 0 10 0 5 -5 20 -15 5 -5 10 0 5 5 10 5 30 10 25 5 20 0 25 5 10 5 5 5 0 10 15 5 10 0 5 0 10 0 10 0 10 -5 10 -5 0 -5 10 -5 5 -10 10 -10 0 -5 5 -10 5 -5 10 -10 5 -5 10 -15 10 -5 5 -5 5 -10 5 -5 10 -5 10 -5 10 -20 5 -10 5 -5 -5 -15 5 -5 -5 -10 -10 -20 0 -20 0 -5 0 -5 5 -5 0 -10 0 -5 -5 -5 -5 0 5 -5 5 -5 5 -5
;
-880 4195 10 5 10 5 5 0 25 5 5 5 5 0 0 -5 5 -5 0 -5 -5 -5 0 -5 0 -5 5 -5 5 0 10 5 10 5 0 -5 20 5 5 -5 5 0 10 0 10 0 15 0 5 5 0 5 5 5 5 -5 5 0 20 0 5 0 10 0 10 0 0 -5 5 -5 0 -5 0 -10 0 -5 5 0 10 0 10 0 5 -5 5 -5 -5 -5 -5 -5 -10 -10 -15 -5 -15 -10 -10 -10 -10 -5 -5 -5 10 -10 0 -10 5 -15 -5 -5 0 -10 0 -5 0 -5 5 0 0 -5 -5 -5 -10 -5 -5 -5 -5 -5 15 -10 0 -5 0 -5 -10 -15 -5 -10 -5 0 -35 0 -10 -5 10 -10 10 -5 0 -5 5 -10 15 -20 10 -5 5 -5 0 -5 -5 -10 -10 -5 -5 -10 -10 -5 0 -5 0 -10 -5 -5 0 -5 25 -25 10 0 5 0 -5 -10 0 -5 -5 0 -15 -5 -10 -10 -10 -10 -5 -5 -5 -15 0 -10 5 -5 5 -25 -10 -5 -35 -15 -10 0 -20 10 -35 0 -10 0 -15 -5 -10 5 -10 -10 -5 5 5 10 15 30 0 15 0 15 0 10 -10 10 10 25 0 10 -10 15 25 -5 -10 10 -5 0 -5 0 -5 0 -20 -5 -10 0 0 10 -5 10 5 5 10 0 10 5 0 5 0 10 5 10 15 10 -5 -5 -10 -5 -15 -15 -5 -10 -10 -5 -10 0 -5 0 -5 5 -5 5 5 5 0 10 5 15 5 15 0 5 -5 5 10 5 5 5 10 10 15 25 15 30 0 5 -5 5 5 5 10 35 0 5 5 10 5 15 0 15 0 5 0 5 -10 15 -5 25 0 10 5 5 -10 0 -5 5 0 10 10 10
;
2360 5150 5 -5 5 -5 -5 -5 0 -5 5 -5 15 -10 10 -15 5 -5 10 -10 -5 -5 -5 0 0 -5 5 -5 5 -10 0 -5 -5 -5 -5 -5 -5 -5 -25 0 -5 -5 -15 -10 -10 -10 -15 -10 -20 -15 -10 -5 -5 -10 -20 -15 -5 -5 0 -5 5 -15 5 -5 -5 -5 0 -5 0 -5 5 0 10 -5 0 -5 -5 -5 -10 5 -10 5 -5 -5 -10 5 -25 5 -20 5 0 5 -5 5 -5 5 -20 5 -5 0 -30 5 -15 0 -5 -5 -5 0 -10 -5 -5 -5 -10 0 -5 5 -5 0 -15 5 -5 0 -5 0 -10 0 -5 0 -5 -5 -5 0 -10 -5 -5 -5 -5 -5 -15 0 -5 0 -5 0 -5 0 0 5 5 0 0 5 -5 5 0 5 -10 0 -5 5 -5 5 -5 10 -5 0 -5 -5 -10 0 -5 -5 -10 -10 -20 0 0 5 0 5 -10 0 0 5 -5 5 -20 15 -5 5 5 5 -5 5 -5 0 -15 5 -5 -5 -5 5 -5 0 -10 5 -5 5 -5 -5 -10 -5 -5 5 -5 0 -5 5 -5 5 -5 0 -5 5 10 5 5 5 -5 5 -5 0 -10 -5 -10 0 -5 0 -25 15 -15 0 -10 5 -5 -5 5 -5 10 -10 -10 -5 -5 0 -5 -5 -10 -5 -5 0 -5 0 -10 15 -15 10 -5 0 -5 5 -5 0 5 5 5 5 5 0 5 0 0 5 0 5 -5 0 -5 5 -25 0 -5 -5 0 5 -5 0 -5 5 -10 0 -5 5 -10 0 -20 5 -5 0 -5 0 -5 5 0 5 -5 5 -10 5 -15 0 0 -5 0 -5 -10 -5 -10 0 10 15 5 10 5 15 -5 15 0 5 -5 0 -15 5 -5 5 5 10 -5 5 -5 5 -5 10 10 5 0 5 5 10 0 5 -5 0 0
5 0 5 0 5 -10 5 -5 0 0 5 0 10 5 10 -10 10 -25 15 -10 10 0 5 5 5 10 5 5 5 5 10 0 10 -10 25 0 5 -5 10 0 5 25 -10 10 0 -5 5 0 5 0 5 -20 5 -15 0 0 5 0 5 5 0 15 -5 30 10 60 15 60 10 15 0 15 5 5 5 5 0 5 10 20 10 35 5 10 5 25 10 60 5 25 5 20 0 25 -10 20 -5 5 -5 -10 0 -20 10 -5 0 15 -25 5 -5 20 -10 15 0 40 5 15 5 5 0 5 0 25 0 30 -5 45 0 50 0 50 0 50 -5 60 0 5 5 10 0 10 -5 5 0 0 -5 5 0 5 0 15 -5 5 -5 10 -5 5 -5 0 -10 0 -5 10 -35 20 -35 5 -15 5 -5 0 -15 0 -10 0 -5 0 -5 -5 -5 -35 -10 -10 -5 -10 -5 -10 -10 0 -5 0 -5 15 -5 10 -5 5 0 10 -5 5 -5 0 -10 -5 -5 5 -10 -5 -5 -5 -5 0 -10 5 -10
;
2060 6905 -10 0 -40 -5 20 -5 5 -5 0 -5 -5 -10 -5 -10 -10 -5 -20 -5 30 -5 -20 -10 -10 -5 -10 0 -15 5 -45 5 -20 5 -20 0 -10 0 -35 5 -10 0 -15 0 0 -10 0 -15 5 -10 -10 -5 -5 -5 -15 -15 -35 10 -20 5 -20 -5 -35 -15 -20 -25 -5 -5 -10 -5 -15 -5 -10 0 -5 -5 15 -15 5 -5 10 -10 -5 -5 0 -5 -15 -5 -35 -25 -35 -20 -15 -5 10 -20 -15 -5 -20 -5 -10 -5 -15 0 -35 0 5 -20 5 -10 0 -5 -5 -5 -5 -10 -5 -35 -5 -5 -10 -10 -25 -20 -20 -15 -25 -20 20 -10 25 -5 0 -5 5 -15 0 -10 -10 -5 -5 -5 -5 -5 -30 5 -35 0 -10 0 -20 0 -20 -5 -10 -5 -5 0 -10 -10 -25 -20 -15 -5 5 -10 -20 -20 15 -20 5 -10 -5 -5 -5 -5 0 -5 5 -15 -5 -5 0 -5 20 -30 0 -10 0 -5 -5 -15 -10 -30 15 -5 20 -10 10 0 15 -10 15 -10 -5 -5 0 -10 -10 -5 0 -5 -5 -5 -25 0 -10 -5 -5 0 0 -10 15 -20 10 -15 5 -10 -5 -10 -5 -5 0 -5 0 -15 -10 -5 -10 -10 -15 -5 -10 0 -5 0 -5 -5 -5 -5 -5 -10 -15 -10 0 -5 5 -10 5 -15 -5 -15 -5 -15 -5 -5 -10 -5 -10 0 -5 15 -5 5 -20 5 -5 0 -10 0 -5 0 -10 5 -10 10 -10 10 0 5 0 15 -5 10 0 5 -5 -5 0 -10 -5 -5 -10 -5 0 -5 5 0 0 -5 0 -10 -20 -25 -5
0 0 -5 -10 5 -15 -10 -10 0 -5 10 -15 5 -10 0 10 -5 5 -5 -5 -5 -5 0 -5 0 -25 -10 10 -5 -10 -5 -5 0 -5 -5 -25 -15 -45 -25 -20 -10 -15 -5 -10 0 -15 -5 -45 -10 -25 5 -20 -5 -10 5 0 5 0 5 -10 0 -5 0 0 -5 0 -5 -15 5 -5 0 5 10 10 0 0 5 -5 0 -5 0 -10 0 -10 0 -35 15 -5 5 -30 5 -10 10 -10 15 0 5 5 15 5 5 25 -5 25 -10 5 5 5 5 15 5 -5 0 -20 -5 -10 5 -10 5 0 5 5 5 0 5 0 5 0 5 10 5 15 10 10 5 10 5 -10 0 -15 -5 -15 -10 -15 -5 -15 0 -5 -5 -10 0 -10 -10 -10 -5 -20 0 0 10 5 20 5 10 5 10 10 0 5 5 10 0 5 0 15 -5 10 10 15 0 20 5 0 5 -15 -5 -10 0 -10 0 -10 0 0 5 5 5 20 15 5 5 5 5 5 10 20 10 15 5 5 -5 0 -15 0 -5 10 20 5 5 10 5 15 5 5 0 -20 0 -45 -10 -20 -5 -5 -5 -15 -10 -5 -5 0 -10 -10 0 -10 -5 -15 -10 -5 -5 -15 -10 -10 -5 -5 -5 -5 0 -5 0 0 10 0 10 10 5 0 10 0 5 0 5 5 0 15 -5 10 0 20 5 -5 5 -10 0 -15 0 -10 5 -10 10 -5 15 0 5 40 15 10 5 -5 0 -15 -10 -20 -5 -15 10 -5 5 -5 15 0 10 0 10 10 0 10 0 10 0 20 0 50 5 30 0 10 0 20 5 20 0 10 -5 5 -5 5 -5 5 -5 5 0 -5 5 0 10 50 10 5 0 -20 0 -5 10 10 10 0 5 -10 -10 -5 -5 0
-10 -15 -5 -20 0 -15 5 -15 0 -5 5 5 5 -5 0 -5 -5 -5 -10 -10 0 -30 0 -45 0 -20 -5 -10 0 -25 10 -10 5 0 15 0 5 15 0 10 0 10 5 -10 0 -10 5 -5 5 -10 5 -5 5 -5 10 5 10 5 0 10 0 35 0 35 -5 20 -5 45 0 30 5 -5 5 -30 -5 -25 0 -50 5 -20 5 -20 0 -10 0 -5 10 5 10 10 5 5 -5 5 0 5 5 10 5 5 5 15 10 10 0 10 0 10 0 10 -5 10 0 40 5 10 5 -25 0 -20 -5 -10 0 -5 5 5 5 10 0 0 10 10 0 10 0 15 0 15 5 20 0 35 -5 20 -5 5 0 10 0 5 5 -15 0 -5 5 5 0 25 5 30 5 -5 0 -65 -5 -15 5 -15 0 -5 0 -25 -5 -5 0 5 10 15 10 0 5 5 0 40 5 15 10 10 0 10 0 10 0 25 0 10 -10 10 -5 30 -10 0 5 -25 15 -10 5 -10 5 5 10 5 5 35 0 5 5 0 5 -5 5 -10 -5 -10 5 -5 5 5 5 20 5 5 0 20 5 30 -5 0 -5 -5 -5 0 -5 5 0 15 10 20 5 10 0 10 5 15 -15 5 0 5 0 5 -10 10 5 10 0 15 0 25 0 10 0 5 0 -5 10 -5 0 10 10 5 0 15 5 15 0 15 5 10 5 0 5 -5 5 -10 0 10 5 15 5 -15 5 -10 0 -10 -5 -20 -10 5 0 10 -5 -10 -10 -60 -20 -30 -5 -15 0 0 10 -5 0 -10 10 -10 0 -5 0 -5 0 5 10 10 5 15 5 10 10 5 10 25 10 30 20 30 10 10 10 15 0 15 10 10 0 20 5 10 5 -10 0 -15 -5 -10 0 0 10 5 5 15
10 65 20 10 -5 5 -5 20 0 25 10 15 15 -10 -5 -10 -5 -20 -5 -10 0 -5 0 0 5 -10 0 -5 0 -5 5 -5 5 10 15 5 5 10 10 30 15 5 10 10 5 20 0 5 0 -5 5 -20 5 0 5 60 10 25 0 10 0 15 5 15 5 -10 0 -25 -5 -20 0 -10 0 -5 0 -25 0 -5 20 5 10 10 0 0 10 10 5 15 0 5 5 10 5 20 0 15 0 -5 0 -20 5 -5 5 10 5 5 0 10 0 10 10 10 5 10 0 15 5 10 0 15 0 20 5 60 0 5 5 -15 0 -50 0 -20 0 -10 0 -5 0 0 5 10 5 5 5 15 10 20 5 15 0 20 -5 10 -5 5 0 10 -10 5 0 0 10 10 5 -5 5 -15 -5 -15 5 -10 5 -5 5 10 5 5 5 -5 0 -25 -5 -20 -5 -5 5 0 5 0 5 25 15 10 0 10 0 15 -5 10 5 10 0 0 5 -25 0 -5 5 20 5 15 5 20 5 15 5 5 -5 5 -15 15 -15 5 0 -5 10 5 5 5 0 5 5 -10 0 -5 5 -10 15 5 0 20 10 20 0 25 -5 10 0 15 0 25 5 15 5 5 0 -5 0 -5 5 -25 -5 -60 0 -5 5 -5 5 10 5 5 5 25 5 25 0 25 10 10 10 5 10 15 10 40 5 0 5 -5 5 5 5 10 15 5 0 5 5 10 -5 10 -10 15 -5 20 0 5 5 -15 5 -15 5 0 5 10 0 5 0 15 0 10 5 0 5 5 5 15 10 50 5 0 -20 -5 -10 0 -10 10 10 10 20 10 10 10 10 10 0 5 5 10 0 5 -5 5 -5 -5 -15 0 -10 -5 -5 -25 -20 5 0 10 0 30 20 25 -5 0 5 -10 5 -10 5 0 5 0 15
5 5 25 0 10 0 10 0 10 0 10 10 20 0 15 -5 20 -5 15 -10 5 5 -10 15 -10 5 -20 5 -20 10 -5 0 0 5 20 0 25 0 20 5 5 0 15 0 10 -5 10 5 0 5 30 0 15 0 10 -5 5 -5 5 -15 15 -5 5 -5 10 0 5 0 -10 5 0 5 5 10 5 5 25 15 25 10 15 0 25 15 5 5 5 0 0 5 -15 0 0 10 20 5 20 10 10 0 10 0 20 -5 10 -10 10 0 5 0 5 5 10 0 10 0 10 -5 5 0 5 0 5 -5 -15 0 -20 -15 -20 -10 -5 -5 -5 -20 -15 -10 0 -5 5 -5 15 5 20 10 5 10 55 25 25 20 25 10 15 5 10 -10 -10 -10 -10 -10 10 0 0 -10 -5 -5 0 -5 0 -5 5 0 35 10 5 10 10 10 5 5 10 5 25 0 0 5 -30 5 0 5 10 5 25 10 15 0 5 -5 35 0 25 -5 0 -15 -5 -5 -10 0 -30 -10 -5 0 10 -5 20 5 5 -5 -5 -5 0 -15 -5 -10 0 -5 5 -5 10 15 0 5 15 5 5 10 10 15 15 10 10 0 25 0 10 0 10 -10 10 0 25 -5 5 -5 5 0 5 0 15 5 10 0 20 -10 -5 -5 20 0 20 -5 35 -10 0 -5 0 -10 -50 -5 -20 -10 -30 0 -115 5 0 -5 80 -10 5 -5 -5 -10 0 -5 5 0 5 -5 10 0 20 0 10 -5 5 5 5 10 5 0 10 0 5 -10 5 -5 5 10 10 0 10 0 15 0 5 -15 0 -5 0 -5 -5 0 -5 0 -20 0 -20 5 -15 5 -5 0 -5 0 5 -5 0 -5 -5 -5 0 -5 -5 0 -10 -5 -15 -5 -45 -5 -5 -5 -15 -15 -5 -5
-5 0 -15 -5 -5 5 -5 5 0 10 20 10 15 5 5 5 10 5 -20 20 -35 10 -40 5 -15 5 -20 10 -15 10 -15 0 -15 0 -25 -10 -15 -5 -5 0 -5 0 -15 5 -20 0 -15 0 -5 -5 -25 -10 -15 -10 -10 0 -5 -5 -5 -5 -10 -25 -10 -5 0 -5 0 -15 0 -10 -10 -10 -5 0 -10 0 -15 -5 -10 -5 -10 -5 -5 -10 -15 -5 -15 0 -10 5 -20 5 -15 0 -20 5 -15 5 -15 0 -10 -5 -5 -5 -25 0 -15 -5 -15 0 -10 5 -25 0 -30 0 -10 0 0 10 -10 5 -20 15 -10 5 -20 10 -20 10 -15 5 -20 -5 -10 0 -10 -5 10 -10 -5 -5 -5 0 -15 0 -20 0 -10 0
;
600 5075 -10 0 -10 0 -5 0 -5 5 -5 0 0 5 10 10 0 5 5 10 5 5 -5 0 -5 0 -15 5 -5 5 -5 5 -5 -5 -15 0 -10 5 -10 5 -5 5 0 5 -5 0 -5 -5 -10 0 -5 0 0 5 0 5 -5 0 -10 -10 -5 0 -5 5 -5 0 -5 0 -5 0 0 -10 -5 0 -5 0 -10 5 -5 0 -15 5 -20 -5 -10 5 -10 0 -10 5 -5 5 5 5 5 0 20 0 15 -5 25 -10 5 0 10 0 -5 5 -10 0 -5 5 -10 5 20 0 -5 5 -20 15 5 5 5 10 5 5 5 0 5 5 20 15 10 10 5 15 15 35 0 5 5 10 10 0 5 -5 15 5 30 15 10 10 10 5 30 15 20 0 30 0 20 5 25 0 10 -5 5 -5 10 -5 15 0 0 -10 0 -20 0 -5 -10 -5 -5 -15 0 -10 -5 0 -25 0 -5 -5 0 -5 0 -5 5 -5 10 0 5 0 5 0 5 -5 5 0 0 -5 -5 -10 0 -5 -15 -5 -5 -5 -5 0 -5 0 0 -5 10 -5 0 -5 -5 0 0 -5 -25 -5 -10 0 -5 0 0 -5 -5 5 -15 5 -5 -5 -10 0 -5 -5 0 -5 10 -10 5 0 0 -5 5 -5 5 -5 0 -5 0 -5 -5 -5 -5 -15 0 -5 5 0 -20 -10 -10 0 0 -5 5 0 5 -5 5 0 5 -5 -5 -15
;
420 5140 0 -5 -5 -5 -10 -5 -15 -5 -5 0 -5 5 -5 0 -5 5 -10 0 -10 -5 -5 0 -5 0 0 5 -5 10 10 0 15 0 10 -5 20 0 10 5 10 -5 10 5
;
-220 3510 0 -5 5 -10 25 -10 10 -10 0 -5 -5 -5 0 -5 5 -5 5 -5 0 -5 -5 -10 10 -15 0 -20 0 -15 0 -5 0 -10 5 -15 -5 -25 5 -10 10 -15 5 -15 5 -10 10 -10 5 0 10 -10 10 -5 5 -10 -10 -5 -10 -5 0 -10 0 -10 0 -5 -5 0 -20 0 -15 0 -15 0 -25 0 -20 0 -20 5 -5 0 -20 -5 -15 0 -5 -5 -5 0 0 -10 -5 -10 -45 -15 -15 0 -10 0 -5 0 -10 -5 0 -5 0 -5 0 -5 5 -5 0 -10 0 -5 0 -5 -5 -5 5 -5 5 0 10 -5 5 -5 -5 -5 0 -5 -5 0 -15 0 -15 -5 -15 -10 -15 -10 -25 -5 -5 -5 -20 -5 -15 -10 -10 -10 -15 -20 -10 -10 -15 -10 -15 -5 -20 -5 -20 0 -15 -5 -5 0 -15 0 -10 0 -5 0 0 -5 0 -10 -5 -5 -5 0 -5 -5 -10 5 -10 0 -25 5 -5 -5 -10 0 -10 -10 -10 -10 -5 0 -10 0 -10 -5 -25 -20 -5 0 -25 -15 -10 -5 -5 -5 -15 -15 -10 -5 -5 0 0 -10 0 -15 0 -15 0 -20 0 -20 0 -25 -10 0 0 -5 0 -5 0 -10 0 -5 0 -5 0 -5 0 -5 5 -5 0 -5 -5 -5 -10 0 -10 0 -10 0 -10 0 -10 0 -5 0 -5 0 -10 -5 -5 -5 -15 -10 -5 -5 -5 0 -10 0 -10 5 -5 0 -5 0 -10 -5 -5 0 -10 5 -15 5 -5 5 -10 0 -10 0 -10 0 -5 0 -15 -5 -10 0 -10 -5 -15 0 5 -10 5 -5 0 -5 -5 -5 -5 -5 -5 -10 -5 -5 -5 -5 -5 -5 -5
-5 -5 -10 0 -5 0 -5 -5 0 -15 -5 -5 0 -10 0 0 -5 -5 -10 0 -5 -5 -10 0 -10 -5 -15 -5 -10 0 -15 -5 -15 -5 -15 -5 -5 -5 -5 -5 -10 -5 0 -10 -5 -5 -5 -10 -10 -10 -5 -5 0 -5 -5 -5 -5 -5 -10 -5 -10 -10 -10 -5 -10 -10 -5 -10 -5 -10 -5 -5 0 -10 -5 -10 -5 -5 -5 -5 -10 -5 -10 0 -10 -5 -5 -5 -25 0 -15 -5 -10 0 -10 -5 -15 0 -15 0 -10 0 -5 -5 -5 -5 -5 -10 -10 -5 0 0 -5 -5 -5 -10 -10 -5 -5 5 -5 0 -5 -5 -5 0 -10 -10 -10 -10 -5 -10 0 -20 0 -15 0 -15 0 -15 0 -15 5 -15 0 -15 0 -15 0 -40 0 -15 -5 -20 0 -5 -5 5 50 15 25 10 10 20 10 15 25 5 25 10 10 5 10 -5 5 10 15 10 20 5 10 15 20 0 5 0 5 -5 -5 -5 -5 -10 -10 5 10 5 10 10 10 20 10 40 45 15 5 15 15 5 15 0 35 5 20 10 15 10 25 10 15 5 20 5 10 10 5 15 10 20 10 25 15 10 10 10 10 10 30 15 30 5 20 5 0 10 10 10 15 15 10 35 0 45 15 45 15 10 10 15 15 20 15 45 25 15 10 30 35 20 25 15 15 10 15 10 15 5 25 -5 10 -10 15 -10 5 -5 5 5 15 0 20 5 35 10 30 35 40 5 15 5 25 0 5 40 35 25 30 10 5 20 10 75 30 40 20 25 10 15 20 40 65 40 90 5 10 15 0 15 5 10 0 10 10 10 -5 -5 -5 0 -10
10 -15 15 -15 25 -15 20 -10 30 -5 35 10 20 0 10 5 10 -5 20 -5 20 5 15 5 10 10 0 -5 0 -5 10 -15 10 0 10 -5 25 0 20 0
;
1920 4355 0 -5 0 -5 10 -5 10 -5 15 -15 5 -5 5 0 15 -5 5 0 10 0 20 -15 10 0 10 -5 0 -5 -15 -5 0 -5 -5 0 -10 0 0 -5 5 -5 -5 -10 -10 -5 -10 0 -5 0 -5 0 0 5 0 5 0 5 -5 0 -5 0 -5 -10 -5 -5 -10 -10 -5 -5 -5 -10 -5 -10 5 0 0 -10 0 -5 0 -10 0 -5 -15 10 -10 10 -20 20 -25 15 -5 0 5 0 0 5 -5 0 -5 0 -5 0 0 5 -5 0 0 5 5 5 5 0 0 5 -10 15 0 5 0 10 0 5 5 0 10 5 0 5 5 5 0 5 5 5 5 5 10 5 5 0 5 0 5 -5 5 0 0 5 -10 10 0 5 0 5 10 0 5 -5 0 5 5 0 5 0
;
2660 4825 5 5 20 10 5 -5 10 0 25 0 10 10 5 -5 5 5 10 5 0 -5 15 0 10 -5 10 -5 5 0 10 -5 5 0 0 -5 5 0 15 0 5 -5 0 -5 5 0 5 -5 10 5 5 0 15 -5 10 -10 5 -5 5 0 10 0 5 5 5 -5 5 -5 0 -10 0 -5 0 -10 -5 -5 -5 -5 5 -5 0 -5 5 0 15 -5 5 -5 5 -5 5 0 5 -5 0 -5 -5 -5 0 -5 5 -5 0 -5 0 -5 5 0 10 -5 20 -5 0 -5 5 -10 0 -10 0 -5 20 -15 -5 0 -20 -5 -5 0 -10 10 -5 0 -5 -5 -5 0 -5 0 -5 5 -5 0 -5 0 -5 0 -5 0 -5 -5 -5 0 0 10 -5 5 -10 -5 -10 -5 0 -5 0 -5 0 -5 5 -10 -5 -5 0 -10 -10 -5 -10 -5 0 -10 -10 -5 -10 -5 -5 -10 0 -5 0 -5 0 -5 -5 0 -15 0 -5 0 -5 -5 -5 5 -5 5 -5 5 5 0 5 5 0 5 0 10 -5 5 0 5 0 5 0 20 10 20 5 10 -5 5 5 15 -5 5 -5 10 -10 20 -10 5 -10 5 -5 5 -5 10 -5 5 -10 5 -10 15 -5 5 -10 10 -5 5 -5 10 0 5 -10 10 -5 10 -10 5 0 5 -10 5 -10 5 -10 0 -10 0
;
2155 4225 5 0 15 0 5 5 5 0 5 0 10 0 5 0 10 0 10 5 5 0 0 -5 5 0 15 -15 10 -5 10 -5 10 0 5 -5 5 -15 5 -5 5 -5 0 -5 -5 -10 0 -25 -5 0 -5 0 -5 0 -5 -5 0 -10 -15 -5 -10 -5 -10 0 -15 5 -5 0 -5 0 -15 0 -5 -5 -15 -15 -15 -5 -5 -5 -15 5 -5 0 -10 -5 -15 0 -5 0 -15 0 0 5 -10 0 -10 0 -5 5 -5 10 -5 5 -5 5 -5 10 0 10 0 5 -5 10 5 5 0 10 0 5 5 15 5 0 10 0 5 5 0 10 5 5 25 10 10 5 5 -5 5 -5 5 0 0 5 5 5 5 0 15 5
;
610 5010 0 -5 5 -10 5 -5 5 -5 5 0 15 -5 5 0 0 -5 0 -5 -5 0 -5 -5 0 -5 -5 -10 0 -5 -5 5 -5 0 -5 0 -10 0 0 -5 -10 0 -5 0 0 5 -5 0 -10 0 0 5 5 5 5 5 -10 10 -5 5 0 5 0 5 5 5 0 5 5 10 15 5 5 0 5 0 0 -5
;
2275 5435 0 5 -5 10 0 5 0 10 15 20 -10 10 -10 0 -10 10 -20 0 -20 0 -10 0 -15 5 -20 5 -15 5 -10 5 -5 0 -10 0 -5 0 -5 10 5 10 -10 15 -10 20 0 20 0 5 25 15 35 10 10 5 30 5 5 0 25 0 25 0 15 0 15 0 5 0 10 -10 5 5 10 0 40 0 10 0 10 0 20 -5 10 -5 25 5 10 0 10 0 15 10 5 0 10 0 5 0 5 -5 10 -15 15 0 40 -5 5 -5 25 -10 10 -5 10 -5 10 -10 10 -5 10 -5 15 -5 5 0 0 -5 -5 -5 -5 -10 -5 -10 5 -5 20 0 5 0 5 -5 -5 0 -10 -5 -5 -5 -30 0 -5 -5 -5 -5 -5 -5 -5 -5 -15 0 -10 -5 -5 -5 -10 -15 0 -5 5 -5 -5 -5 -10 -10 -5 -5 0 -5 0 -5 5 0 10 0 5 -5 0 -5 0 -5 -5 0 -15 0 -5 0 0 5 5 0 -5 5 -5 5 -10 -5 -5 0 -10 -5 -10 -5 -5 0 -20 0 -5 -5 0 -10 -5 -5 -15 5 -10 -5 -20 -5 -5 0 -5 5 -10 0 -10 0 -5 0 -10 0 -10 -5 -20 0 -5 5 0 5 0 10 -5 5 -10 5 -5 5 -15 5 -5 0 -5 0 0 5 -5 0 -10 5 -10 0 -5 -5
;
2660 5565 -5 0 -15 5 -10 5 -10 5 -10 10 -10 5 -10 5 -25 10 -5 5 -40 5 -15 0 -10 15 -5 5 -5 0 -10 0 -5 0 -15 -10 -10 0 -10 0 -25 -5 -10 5 -20 5 -10 0 -10 0 -40 0 -10 0 -5 -5 -10 10 -5 0 -15 0 -15 0 -25 0 -25 0 -5 0 -30 -5 -10 -5 -35 -10 -25 -15 -5 20 5 40 0 15 20 15 10 5 5 15 0 10 5 5 30 25 20 5 30 5 30 5 5 -5 5 -5 40 -20 10 -10 15 -20 35 -15 30 5 10 5 25 10 10 10 0 10 -5 30 -5 15 0 5 5 0 10 5 35 10 5 0 5 0 20 5 10 0 5 -5 0 5 5 0 5 0 20 -10 10 -5 5 0 10 -5 20 0 0 -5 5 0 15 -15 10 -5 15 -5 10 0 25 5 10 0 5 0 10 0 15 -5 15 -5 0 5 10 -5 5 0 5 -5 10 -10 15 -5 5 0 0 -5 0 -5 -5 -5 -5 0 -5 -10 0 -5 -5 -15 15 0 5 0 5 -5 0 -5 5 -5 5 -5 0 -5 10 -5 0 -5 5 -10 5 -10 0 -5 -5 -5 0 -5 -5 0 -5 0 -15 -5 -20 -15 -5 -5 -5 -10 -15 0 -15 0 -25 5 -10 -5 -15 -10 -5 0 -15 0 0 -5
;
2035 4285 10 0 5 5 -5 5 5 0 10 10 5 0 0 5 0 5 -5 5 10 5 5 0 5 0 0 -5 5 -5 5 0 5 -5 10 0 10 -5 5 -10 5 -5 5 -5 10 0 0 -10 25 -5 5 0 5 -5 0 -5 -15 -20 -5 -5 -5 0 5 -5 0 -5 -15 -5 -5 0 -5 -5 0 -5 -5 0 -5 5 -5 5 -10 -5 -25 -10 -5 -5 0 -10 -5 -5 -10 0 -5 0 5 5 0 10 -10 15 0 5 -10 10 -5 0 -10 5 -5 10 -10 5 -5 5 5 10 -5 5 0 5 10 0 5 0 0 5 15 5
;
700 4595 5 -5 10 0 20 0 10 5 10 5 5 -5 20 -5 5 5 15 5 0 5 10 10 5 5 -5 5 15 10 5 5 5 5 5 0 5 0 0 -5 0 -10 0 -5 10 -10 10 -5 15 0 5 -5 -5 -5 10 -10 0 -5 5 0 5 0 5 5 -5 5 0 5 0 5 5 5 15 10 5 10 0 10 0 10 5 0 10 0 5 0 0 -5 5 -10 5 -5 5 0 5 0 15 5 10 0 5 0 10 -10 5 0 5 0 0 5 -5 5 0 5 -5 5 0 5 0 5 5 5 5 0 5 0 5 -5 10 0 10 0 0 5 -5 5 0 10 5 10 5 0 10 0 10 0 5 -5 10 0 10 -5 5 5 5 0 0 5 10 10 10 5 20 0 10 0 10 0 5 0 5 0 20 5 20 5 5 0 0 -5 -5 0 0 -5 0 -5 10 -10 10 -10 5 -5 10 -5 10 0 10 0 10 0 35 -10 20 0 15 0 20 -5 0 -5 -5 0 -10 -5 -5 -5 -10 -5 0 -5 0 -5 5 0 5 0 5 0 10 0 0 -5 -5 0 -5 -5 -5 -5 0 -5 0 -5 10 5 0 -5 -5 -10 5 -5 5 0 5 -5 15 -5 5 -10 -5 0 -5 0 -10 0 10 5 -15 10 -10 0 -10 -5 -25 5 -5 0 -5 -5 -5 -5 -15 -5 -15 -5 -15 -5 -10 -5 -5 0 10 10 -5 0 -15 -5 -10 -5 0 -10 -5 -10 10 -5 10 -15 10 -10 0 -5 -5 -5 -5 -5 -10 5 -5 -15 5 -25 10 -25 10 -5 20 -15 20 -10 40 -20 20 -10 5 -5 15 -15 10 -20 10 -35 10 -15 20 -20 35 -25 30 -20 30 -10 25 -5 55 5 10 0 10 -5 5 -10 -5 -5 -10 -5 -15 -10 0 -10 10 -5
55 -20 55 -20 15 -5 20 -15 50 -20 10 -10 30 -20 10 -15 5 -10 -10 -10 0 -10 -5 -10 -15 5 -10 10 -25 35 -35 0 -10 5 -15 5 0 5 -5 5 -15 0 -10 -5 -15 -10 -15 -20 -10 -30 -5 -10 10 -10 20 -5 20 -10 10 -10 0 -25 5 -15 -5 -10 -15 5 -20 -5 -15 -10 -5 -10 0 -20 0 -10 -25 -15 -15 -15 -5 -10 -5 -5 -35 0 -5 10 0 15 5 5 10 5 10 20 0 10 5 5 0 5 10 5 15 0 0 20 -10 5 -5 15 -5 20 -15 30 -10 20 -5 15 -10 5 -20 0 -10 0 -35 20 0 5 5 10 -5 5 -5 10 -5 10 -10 0 -15 0 -5 0 -10 0 -5 -5 -5 0 10 15 -15 5 -15 0 -5 5 -5 -5 0 5 -20 30 -10 10 -10 0 -10 0 -20 5 -10 0 -5 0 -10 -5 -5 0 -5 5 -15 10 -20 5 -45 35 -10 15 -30 15 -15 20 -15 5 -20 5 -5 0 -5 0 -5 0 -5 0 5 5 5 0 -5 10 -20 20 -15 5 -5 5 0 5 -5 5 -5 0 -5 0 -10 0 0 10 5 10 -5 5 -5 15 -15 15 -5 35 -5 10 -15 5 -30 10 -45 20 -10 0 -25 10 -20 0 -20 -5 -25 -20 -20 -25 -10 0 -25 -10 -25 -5 0 5 0 5 0 5 10 5 5 10 5 5 -5 0 0 5 -5 0 -25 0 -5 0 -15 5 -20 10 -5 5 -5 5 5 5 -5 5 0 5 10 10 0 5 5 0 5 0 -5 15 -5 0 -5 0 -10 5 -5 0 -5 5 0 5 -5 5 0 5 5 5 10 0 5 0 15 5 5 0 5 5 0 10 5
5 -15 10 -5 10 -5 5 -10 5 0 5 0 5 15 5 5 10
;
1560 3820 -10 -10 -5 -5 -20 -25 -5 -10 0 -5 -5 -5 0 -5 -5 -10 0 -5 0 -5 5 -5 5 0 5 -5 -10 -5 10 -5 5 -5 0 -5 0 -5 -10 -5 -5 -5 -5 -5 0 -5 0 -5 0 -5 -10 0 -10 0 -10 0 -20 5 -5 5 -5 0 -15 15 -10 10 -10 5 -15 0 -10 0 -10 5 -20 10 -25 10 -10 5 -5 5 -5 5 -10 0 -15 5 -5 0 -10 0 -5 0 -5 5 -10 5 -10 10 0 5 5 15 5 10 5 5 5 0 5 5 5 5 10 -15 5 0 5 0 10 5 0 5 10 5 15 0 5 0 5 -5 5 -5 5 0 20 -10 5 0 5 0 15 0 10 5 25 -5 10 5 10 0 15 5 10 5 5 0 5 0 15 0 10 0 10 0 0 5 10 5 5 -5 15 10 5 0 10 -5 -5 -5
;
965 4090 5 -10 10 -25 0 -5 0 -5 -5 -5 -10 -15 0 -10 5 -5 0 -10 0 -10 -10 -55 0 -10 -5 -10 -5 0 -10 0 -15 5 -5 0 -5 0 -5 0 -5 5 -5 -20 -5 -10 -5 -5 -10 0 -10 5 -5 0 -5 0 -5 10 -5 5 -10 10 0 10 0 20 5 5 0 10 0 5 0 5 5 -5 5 5 0 10 -5 5 -10 0 0 10 0 5 5 5 0 5 0 15 -5 5 0 10 -5 5 -5 5 -5 5 -5 5 0 10 0 10 0 5 5 0 5 -5 5 0 10 0 10 0 15 5 10 5 20 15 10 5 5 5 5 5 5 0 5 -5 5 0 10 -5 5 -5 5 -5 5 -5 -5 -5 0 -5 10 0
;
-720 5510 -20 -5 0 -5 -5 -10 -5 -5 -5 -10 -5 0 -10 0 -5 -5 -5 0 -5 0 -5 0 0 -5 10 0 5 -5 -5 -5 -25 -5 -5 0 -5 -5 5 -5 20 -10 5 -10 15 0 10 -5 5 0 15 0 5 -5 5 5 10 5 5 5 -5 5 5 5 10 5 5 0 5 -5 5 0 5 -5 0 -5 5 -5 5 0 10 0 0 -5 0 -5 0 -5 10 0 10 0 5 0 5 5 5 0 10 0 0 -5 5 -5 -10 0 -5 0 -5 0 0 -5 5 -5 5 -5 0 -10 5 -10 5 -5 0 -10 0 -5 0 -5 0 -5 0 -5 10 -15 0 -5 0 -15 0 -10 -10 -5 0 -5 -5 -10 0 -10 -15 -15 -5 -5 -5 0 15 -10 -15 -5 -10 0 -15 0 -10 0 -5 0 -5 -5 -5 10 -5 -10 -10 0 -10 0 -25 -5 -10 0 0 -5 -5 -5 -5 0 -20 -5 -10 -10 -10 0 -10 -5 -5 5 -5 5 -5 0 -10 0 5 0 0 -5 0 -5 0 -5 -5 -5 -10 0 -10 -5 -15 0 -5 -5 -50 -10 -10 0 -5 5 -10 -5 -20 -5 -10 5 15 10 15 5 5 5 -10 0 -30 -5 -10 -5 -10 0 5 5 10 10 10 0 5 5 5 0 15 5 -50 -10 -10 5 -5 0 -10 0 -5 5 15 10 10 5 10 5 10 5 5 0 -5 5 -30 0 -15 0 5 5 15 5 5 5 10 0 5 -5 5 0 20 0 -10 5 0 10 -5 0 5 5 10 0 10 10 5 0 25 5 30 0 25 10 -10 0 -10 5 -10 -10 -5 0 -25 -5 -5 5 -10 0 -5 0 0 -5 -15 0 -15 -5 15 10 25 15 5 0 5 10 0 5 -5 0 15 15 5 0 10 5 10 0 5 0 5 5 -10
5 -10 0 -30 0 -5 0 -5 0 -5 0 0 5 0 5 -10 0 -5 -5 -10 0 -5 5 10 5 -10 0 -10 0 -10 0 0 5 5 5 -5 0 0 5 5 0 5 0 10 5 20 0 -15 5 -5 0 0 5 0 5 15 5 15 0 0 5 0 5 -15 0 -15 -5 0 10 5 5 0 5 0 5 -10 0 0 5 -5 5 -10 -5 0 5 5 5 5 5 5 -5 10 0 15 5 15 0 25 0 15 -10 5 0 5 10 5 0 25 -5 15 0 5 0 0 5 -5 5 5 5 10 5 5 0 10 5 5 0 5 10 5 5 -30 -5 -30 10 5 5 5 0 10 5 10 5 5 5 0 5 0 5 5 5 5 5 5 5 10 0 15 5 5 0 15 0 5 0 0 5 10 0 5 -5 5 -5 0 -5 -5 0 -5 -5 5 -5 -5 -5 5 5 10 5 0 5 0 5 -5 5 5 5 5 5 15 0 -5 5 5 0 5 0 10 -5 10 -5 10 0 -10 -5 -10 -5 -5 -5
;
2215 4840 10 0 0 -5 5 0 0 -5 5 -5 5 0 10 -5 10 -5 5 -5 5 0 5 0 5 0 5 -5 0 -5 0 -5 5 0 -5 -5 -15 -10 -10 -5 -5 0 -5 0 -10 0 -5 0 -5 0 -5 -5 -5 -5 -10 -10 -5 0 -5 -5 0 -10 -5 -5 -5 0 -5 -5 -5 -15 -10 -5 -5 -5 0 -5 0 -5 -5 -5 -10 -10 0 -5 0 -5 -10 -5 -5 -5 -5 0 0 -5 -5 -5 0 -5 0 -5 -5 0 -5 -5 0 -5 -5 0 -5 -5 -20 0 -10 0 0 -5 -5 -5 -5 0 -5 0 -10 0 -20 0 -5 -5 -5 5 -5 0 -20 0 -10 0 -15 0 -10 0 -5 0 -10 -5 -5 -5 -5 0 -5 -5 -10 0 -5 0 -5 0 -5 0 -5 -5 -5 0 -5 0 -5 -5 -15 0 -5 0 -10 -10 -10 -5 -10 0 -5 0 -5 0 -30 0 -15 5 -10 5 -5 0 -5 5 -5 5 -15 0 -10 5 -5 10 -10 5 -10 5 -10 5 -10 10 -10 5 -20 10 -5 0 -10 10 0 5 0 5 -5 0 -5 10 0 5 -20 0 15 10 10 5 10 0 5 5 0 5 0 5 -5 0 -5 5 5 5 0 10 0 5 5 0 5 0 5 5 5 5 5 5 -5 5 -20 5 -5 0 5 5 5 5 5 0 5 0 5 0 10 -5 5 0 5 0 10 0 10 0 0 5 0 5 0 5 5 5 0 5 5 5 15 0 20 -10 15 -10 10 -5 20 0 20 0 35 5 25 0 5 5 -5 5 0 5 5 5 10 5 35 0 20 5 5 5 5 5 10 0 5 0 10 -5 10 0 5 0 20 5 20 10 15 20 0 5 15 0 20 0 15 -5 5 0 15 0 20 5 5 0 5 -5 5 0 5 -5 5 -5 5 -5 5 0 35 5 5 0
;
2060 3840 5 -15 5 0 10 -10 0 -5 -5 -5 -15 5 -5 0 -5 0 0 5 0 5 -5 0 0 5 -5 -5 -5 0 5 15 5 0 5 -5 0 5 5 5 0 5 0 5 5 -10
;
2090 3780 10 -10 -10 5 -10 -10 -10 10 -5 5 -5 5 10 10 5 -10 10 0 5 -5
;
2010 3945 0 -5 -15 0 -5 5 -10 15 -15 15 5 5 15 0 5 0 0 -5 5 0 -10 -5 0 -5 5 -5 5 -10 0 -5 10 0 5 0
;
2340 3895 5 -10 5 -5 15 -5 5 0 20 -5 20 -5 5 0 0 -5 5 -5 0 -5 0 -5 0 -10 10 -15 5 -5 10 0 10 0 5 -5 0 -10 -5 0 -5 -5 -5 5 -5 0 -5 0 -5 5 -10 5 0 5 0 5 -5 5 -5 5 -5 5 0 5 -15 0 -15 0 -10 5 -5 10 -5 5 -5 0 -5 5 -10 10 -10 5 -10 5 -10 0 -10 0 -5 0 -5 0 15 5 15 10 10 5 5 0 10 -10
;
2610 3820 -10 -5 -10 10 5 5 5 5 -5 5 -10 10 0 5 15 5 10 -5 5 0 0 -5 0 -5 0 -15 -5 0 0 -5 0 -5
;
2640 3935 0 -10 15 -10 5 -5 0 -5 -5 0 -5 0 5 -5 -10 -5 -5 0 -25 10 -5 5 15 5 0 5 -5 0 -15 -10 -15 5 -5 5 5 10 15 0 5 0 5 5 20 5 5 -5
;
2785 3595 -10 -5 -5 5 5 10 -5 10 10 5 0 10 10 5 25 10 10 0 0 -10 -10 -15 -10 -5 5 -10 -15 0 -10 -10
;
2385 3555 5 0 10 0 5 0 5 5 5 0 5 -5 -5 -5 -5 0 10 -5 5 0 0 -5 5 -5 5 0 10 0 10 5 10 0 5 5 30 -5 10 -5 20 0 20 -5 5 5 20 0 0 -15 0 -5 5 -5 5 5 5 5 15 0 10 0 15 10 0 -5 0 -10 -5 -5 0 -5 -10 -5 -10 0 -20 0 -25 0 -40 -5 -40 0 -5 0 0 5 0 5 -5 5 -10 0 -15 5 -45 5 -10 5 -20 0 -5 0 -5 0 -5 5 0 10 0 15 5 0 5 0 0 -5 5 5 0 5 5 5 5 -10 5 0
;
2630 4170 10 0 5 -5 5 0 5 -5 5 0 0 -10 0 -10 0 -5 -5 0 -20 -10 0 -10 0 -5 0 -5 0 -5 0 -5 -10 -5 -5 -5 -10 -10 -5 0 -5 0 -15 10 -35 5 -20 5 -5 0 -15 5 -10 -5 -20 -10 -10 0 -15 10 -5 0 -10 -5 -15 -10 -15 -10 -15 5 -20 0 0 -5 5 -5 10 -10 -5 -5 0 -10 10 0 10 0 15 -5 10 -10 5 -10 -10 5 -10 10 -10 0 -15 5 -10 0 -5 0 -5 -5 10 -10 10 -5 5 -5 5 -10 -5 -5 -10 5 -20 20 -20 5 -5 -5 5 -10 0 -5 25 -10 -5 0 0 -5 -25 10 -5 10 -5 10 -20 10 -20 10 -5 10 5 0 0 10 -10 0 -5 -5 -10 -5 -5 -5 5 -10 -5 -5 -5 -20 5 -5 25 -25 5 -15 10 -10 10 -5 15 -15 5 -5 5 -10 -15 -10 -5 0 -5 5 5 5 0 5 -15 10 -10 -5 -5 -5 5 -10 5 -5 0 -5 10 0 -10 -10 -15 -5 -10 0 -10 0 -5 -5 10 0 5 0 10 -5 20 -5 15 -10 10 0 10 -10 20 -5 15 -15 15 -5 10 -5 5 0 0 -10 5 -20 0 -15 0 -5 0 -5 -5 0 -5 0 -5 10 -15 10 -15 10 -5 5 -5 0 -10 -5 -20 -5 -10 -5 -5 0 5 -5 5 -5 0 -10 5 -10 5 0 10 0 5 0 0 -5 5 -5 5 -5 -25 -5 -5 -5 -5 0 -5 0 0 10 -10 5 -5 0 -10 5 -5 5 -5 -5 0 -15 10 -10 15 -30 5 -15 0 -10 0 -10 5 -10 5 -10 -5 0 -5 5 -5 5 -15 15 -5 10 -10 0 -10 0
-10 -25 0 -10 -5 5 -5 0 0 15 0 5 -15 20 -10 0 0 5 -5 10 -10 -5 -5 0 0 -10 0 -10 -5 -5 -15 10 -15 25 0 10 10 10 0 10 -15 15 -15 10 -5 0 -5 10 -10 10 -5 0 -5 5 5 0 15 15 10 15 5 0 10 -5 10 5 10 5 10 10 10 -5 30 -10 30 -10 15 -5 10 -5 5 -5 5 0 0 5 0 5 5 0 15 0 5 5 5 5 -5 5 -5 0 -5 0 -5 0 -5 0 -10 5 -5 0 -5 5 -15 5 -20 10 0 -5 -10 -5 -5 0 -30 5 -15 -5 -10 0 -5 0 -10 0 -10 -5 -5 10 -5 10 0 -10 -5 -5 -10 0 -10 5 -5 10 -5 15 -15 15 -5 0 -5 5 5 10 10 0 15 -5 5 0 5 0 0 10 -5 5 -5 0 -15 0 -10 -5 -10 5 -15 10 -10 10 -15 10 -10 20 -10 10 -10 5 5 0 10 -5 5 0 5 5 5 5 0 5 5 0 5 0 0 5 -5 5 -5 5 0 5 5 0 5 0 0 5 5 0 10 0 5 5 5 0 0 5 5 10 0 5 5 5 0 5 5 5 10 0 5 5 5 5 5 5 0 5 -5 5 -5 10 0 5 15 0 5 0 15 0 10 5 5 0 15 -5 5 5 15 5 15 15 5 5 15 0 5 0 5 0 15 -5 10 0 10 5 15 5 0 10 5 5 5 0 5 0 10 0 15 -5 10 10 10 0 10 0 10 0 10 0 10 0 15 5 5 0 5 0 5 0 0 10 20 0 5 0 10 -5 10 5 5 -10 5 0 5 -5 10 -5 5 0 5 5 15 -5 15 -5 10 -5 15 0 15 5 5 0 10 0 10 5 10 -5 15 5 10 5 0 5 0 5 -5 10 0 5 -5 0 5 5 0 5 10 0 10 -5
;
950 4750 -15 10 -15 5 -5 0 -25 0 -5 0 0 5 -5 0 -5 0 -15 5 -5 5 -5 -5 -5 0 -5 -5 0 -5 5 0 10 0 0 -5 -5 0 -5 0 -5 0 -5 0 -15 0 -10 0 -15 -5 -25 0 -10 5 -5 0 0 5 0 10 5 15 0 10 0 5 0 10 10 15 5 10 5 15 5 10 5 5 20 15 5 5 0 5 -5 5 -10 0 -20 5 -20 0 -5 5 -10 5 -5 0 -10 0 -10 -5 -10 5 -5 -5 -5 0 0 10 -5 0 -5 0 -5 0 -5 -5 -5 0 -15 15 -5 5 0 5 -10 5 -5 0 -5 0 0 5 5 10 0 5 5 5 5 0 0 5 0 5 -5 0 -15 5 -5 0 -5 5 -5 5 -5 10 0 5 0 5 10 10 15 5 0 10 0 5 -5 5 -10 0 -5 5 10 5 -10 5 -5 5 -10 5 5 15 -5 5 -5 0 -5 5 -5 0 0 5 10 0 20 10 -5 0 0 5 5 15 5 5 0 5 0 5 -5 5 -5 5 0 5 -5 0 -10 10 0 5 5 5 10 0 5 5 15 -5 5 -5 0 5 5 0 10 0 25 5 0 5 5 0 0 5 -10 5 0 5 5 0 5 0 5 5 15 5 0 5 5 10 0 5 -5 0 -5 5 -5 0 -5 0 -10 0 -5 5 0 5 0 5 5 5 25 0 5 0 0 10 5 15 10 5 0 5 0 20 0 10 -5 5 -10 5 5 10 0 5 10 10 10 5 35 0 35 0 15 -15 -5 -10 10 0 5 0 5 5 0 10 5 0 10 -5 5 -5 0 -10 5 15 -5 10 5 15 5 5 0 5 30 -5 30 0 10 -5 30 -20 5 -5 15 0 -15 5 -35 25 -10 5 -15 0 -5 5 -10 0 0 5 0 25 -5 5 -5 0 -5 0 -10 0 0 5 0 5 20 5 10 0 0 10 -5 5
-10 10 -10 10 -5 10 20 0 5 0 30 -5 5 -5 10 0 15 5 10 0 5 0 10 0 0 -5 15 0 5 -5 5 -10 5 -5 -10 -10 -10 -5 30 5 0 -5 5 -5 15 5 40 -15 20 10 5 0 5 -10 -5 -10 -20 -10 5 -10 5 0 20 0 30 -5 5 0 25 15 10 5 30 0 5 10 15 5 10 5 20 10 20 0 10 -5 15 0 10 -10 30 -15 30 0 5 -15 5 -15 10 -5 5 -5 25 0 0 -5 5 -10 0 -5 10 -25 0 -10 -5 -10 -5 -5 -10 -5 -5 -5 0 -5 10 -10 25 -15 10 -10 -5 -10 0 -10 0 -5 5 0 10 -5 0 -5 0 -5 0 -5 5 0 0 -5 -5 -10 0 -5 -10 -5 5 -10 5 -5 5 -5 -5 -10 5 -5 15 -5 5 0 0 -5 5 -15 -5 -15 -5 -10 -10 -15 -5 -5 -5 0 -5 5 -5 0 5 5 -5 0 -5 5 0 5 -5 0 -15 5 -5 0 -5 -5 5 -5 10 -5 -5 0 -15 -5 -10 -5 -10 0 -10 -5 -20 -5 -15 0 -10 -10 -5 0 -5 0 -5 0 -5 0 -5 -10 -20 0 0 -5 -5 -5 -10 0 -10 5 -5 -5 -5 0 -10 0 -10 -5 -10 -10 -5 -5 -5 5 -10 5 -5 0 0 -5 5 -5 5 -5 0 -5 10 -5 10 -5 5 -5 5 -5 0 -5 -5 0 0 -5 -5 -5 0 -5 5 0 5 -5 5 -5 10 -15 5 -5 5 -5 5 0 10 0 10 -10 15 -10 10 -5 5 0 5 -5 5 -5 5 -5 10 0 15 -5 5 -10 5 -5 0 -5 0 -10 -5 -5 -5 0 -5 -5 -15 10 -5 -5 -5 -15 0 -5 -10 0 -10 -5 -5 0 -5 0 -20 -10
-10 -5 -5 -5 10 -10 10 -10 0 -10 -5 -5 0 -5 5 0 5 0 5 0 0 -5 0 -5 0 -10 -5 0 -5 0 -5 0 -10 5 0 5 -5 5 -5 0 -10 0 -5 0 -5 0 -5 0 -10 5 -10 0 -5 0 0 -5 0 -5 -50 0 -15 -5 -10 -5 -5 0 -5 -5 -5 -5 -10 0 -5 0 -10 0 -5 0 -5 5 -5 0 -5 5 -10 0 -10 5 -15 0 -5 0 -5 -15 -5 -5 -5 -5 -5 0 -5 0 0 5 -5 0 -5 5 -5 0 0 5 -10 5 -10 5 -10 5 -5 -5 -5 0 -10 0 -5 -5
;
1370 5440 5 -10 -5 0 -10 5 -10 0 -10 -10 -5 0 -15 10 -5 0 0 5 5 10 0 5 5 5 0 5 10 5 5 0 5 -5 5 -5 15 0 0 -5 -5 -5 0 -5 0 -5 10 0
;
1420 5395 0 -5 0 -5 -5 0 -10 0 -10 5 -5 5 0 5 -5 5 -5 5 5 5 20 -10 15 -10
;
950 4280 -5 -15 0 -5 5 0 5 -5 0 -40 -10 -20 -5 0 0 -20 -5 -5 0 -5 -10 -20 -5 -5 -20 10 -10 0 -5 5 -5 5 5 5 5 0 0 5 -15 5 -5 0 0 5 5 5 0 10 -10 -5 -5 5 5 5 5 5 0 5 -5 0 -5 5 -5 5 5 5 5 5 0 5 -5 0 -5 0 5 5 5 5 5 10 10 5 20 5 5 0 5 5 5 5 5 0 5 -5 5 0 5 5 -5 5 5 15 0 5 5 0 5 0 0 -5 5 -10 0 -5
;
760 4760 -10 -5 -5 -5 -5 -5 -5 0 -10 0 -5 0 -5 0 0 5 -10 0 -10 -5 -5 -5 0 -5 10 0 0 -5 -5 -5 -15 -10 -10 -10 -5 0 0 -5 -20 -5 0 -10 -5 -10 -10 -5 -15 -10 0 -5 -5 -5 -5 -5 5 -5 0 -5 0 -5 -5 -5 -10 -5 0 -5 5 0 10 0 10 5 5 5 0 5 -5 0 5 5 5 5 15 5 15 0 15 -5 5 0 -5 -5 5 -5 -5 -15 5 0 5 -5 5 -5 5 -5 5 -5 -5 -10 -15 -5 0 -5 0 -5 10 -5 5 -5 5 -10 15 -10 -5 -5 0 -10 -5 -5 -5 0 -15 -5 -5 0 -10 0 -5 -5 0 -5 5 -5 0 -5 5 -5 5 0 10 -5 5 0 5 0 5 -15 -5 0 -5 0 0 -5 -10 -10 0 -5 5 -5 -5 -5 5 -5 5 -5 20 -10 15 -5 5 0 25 0 5 0 0 -5 5 0 -5 -5 -5 -10 -10 -5 0 -5 0 -5 0 -5 -5 0 -5 0 -15 -5 -5 -5 -35 -20 -15 -10 -5 -10 -10 -5 -5 -5 -20 0 -20 -10 -5 5 -25 0 -15 10 -25 5 -10 10 -10 0 -10 0 -5 0 0 5 0 5 -5 0 -10 0 -5 -5 -5 0 -10 -5 -5 5 -25 5 -20 5 -5 0 -5 5 -5 5 -15 -5 -5 -5 -5 -5 -55 -25 -10 -10 -10 -20 0 -5 5 -25 10 -15 -5 0 -10 0 -10 0 -5 0 -10 0 -5 -5 -5 0 -5 0 0 -5 -10 0 -20 5 -15 0 -10 0 -5 -5 -5 0 -5 5 0 5 -10 0 -15 5 0 5 5 0 0 5 -5 0 -15 5 -5 0 -5 -5 -10 10 -5 0 -10 0 -10 5 -10 5 -25 5 -5 0 -5 0 0 -5
0 -10 -15 0 -10 0 -10 0 -5 0 -5 0 -25 0 -5 0 -5 5 -5 5 -5 0 -5 5 -5 0 -5 -5 -10 0 -5 0 -5 0 -15 10 0 5 -10 0 -10 0 -25 5 -10 5 0 5 -5 -5 -5 0 -5 0 -5 0 5 5 5 5 0 5 0 5 -5 0 -10 5 -10 0 -5 0 -5 0 -5 5 0 5 15 5 15 10 15 45 10 55 10 10 5 5 -5 5 -5 0 0 -5 -5 -5 5 50 5 20 5 20 15 -10 10 -5 10 -10 5 -20 5 -5 10 -5 -5 5 -5 5 -10 30 -5 5 -10 10 -25 15 -5 0 0 5 10 0 5 0 0 5 -5 10 -5 30 0 5 0 5 -10 0 -5 5 -10 0 -40 15 -10 20 -15 10 -5 5 0 5 10 15 -10 5 -5 5 -5 0 5 5 5 5 5 0 15 0 10 0 5 -5 -20 10 -40 0 -10 0 -5 0 -5 10 5 0 5 5 -5 5 -5 5 -10 0 -10 -5 -5 5 5 5 -5 5 -5 -5 -10 0 -10 0 -10 10 -5 0 -5 0 -10 0 -5 0 -5 0 -5 5 -40 10 -15 0 -15 -5 -10 0 -10 10 -5 5 -25 10 5 5 15 0 10 5 5 0 -10 5 -5 5 -5 0 -5 5 5 0 5 0 10 0 15 0 -5 5 -5 0 -5 0 -10 0 -10 0 -10 0 -5 5 0 5 5 10 15 5 50 10 20 0 15 0 15 5 10 5 20 5 25 -5 20 -20 10 -5 25 10 35 0 10 -5 5 5 5 5 5 -5 5 0 35 0 5 0 -10 5 -5 10 -5 40 -10 10 -10 20 -5 10 0 5 0 5 15 0 10 -5 25 5 10 0 0 -10 0 -10 5 -5 5 -5 20 0 20 -5 25 0 35 -5 15 5 15 5 25 5 5 0 -15 0
-15 5 -5 5 5 5 5 10 40 15 30 5 35 10 15 10 10 10 5 5 5 0 -5 5 5 45 0 5 5 10 10 5 15 5 55 5 10 5 0 -5 5 -5 0 -5 0 -5 5 -10 10 -5 10 -5 5 5 10 0 10 5 5 -5 5 0 5 -10 0 -5 0 -5 5 -5 20 0 10 0 5 -5 0 -10 5 -5 5 5 5 0 5 0 10 0 10 -5 10 -5 0 -5 0 -5 5 -5 0 -5 -5 -5 0 -5 5 0 15 0 20 0 10 5 0 5 5 5 5 5 5 0 5 0 -5 -20 5 -5 0 -5 0 -5 10 0 5 0 5 -5 5 -5 10 0 10 0 0 -5 5 -5 10 -5 5 -5 5 0 5 5 10 0 10 0 0 -5 10 0 5 0 0 -5 5 0 10 0 0 5 10 0 5 0 5 0 5 -5 5 0 5 0 10 -5 0 -5 5 -5 15 -15 5 0 5 5 5 0 5 0 5 0 0 -10 5 0 5 5 10 -5 10 5 10 0 5 0 10 -5 5 -5 20 0 20 -5 10 0 5 -5 0 -5 -5 -5 -20 -15 -5 -5 -5 -10 -5 -15 -5 -10 -10 -15 0 -10 0 -5 0 -10 -5 -15 0 -10 0 -5 5 0
;
2000 6035 5 0 5 0 5 -5 5 0 5 0 0 -5 -5 -5 -5 0 -10 0 0 -5 0 -5 -25 0 -5 0 -10 15 5 0 5 5 5 0 0 -10 5 0 0 5 0 5 -5 5 0 5 10 0 5 -5 5 0
;
2415 6580 -10 20 -5 5 -10 10 -15 5 -5 0 0 5 0 5 -5 10 5 5 0 5 5 0 10 10 5 5 0 5 5 10 5 0 -5 5 0 5 -10 5 -10 5 -5 5 -5 10 -5 5 5 5 10 5 5 5 -5 5 -10 5 -10 0 -10 0 0 5 5 5 5 5 -5 10 0 10 0 5 15 10 -20 5 -10 10 -5 5 -10 0 -10 10 -15 5 -10 5 -5 5 -45 5 -15 5 -20 0 -15 5 -15 5 -10 5 -15 5 -5 0 -15 10 -5 5 -30 5 0 5 0 5 -30 5 10 0 20 0 15 0 5 0 5 5 -10 10 10 5 10 0 20 5 15 -5 20 -10 20 -10 10 -5 20 -15 10 -5 0 -10 10 0 30 0 25 0 10 -5 15 0 15 5 25 0 5 5 10 5 15 0 15 -5 20 -5 15 0 20 -5 10 -5 15 0 15 5 5 10 10 5 10 5 15 5 10 0 5 0 10 10 0 10 0 15 0 5 10 5 10 25 5 5 5 5 10 0 15 10 25 10 5 5 15 0 20 0 15 -5 5 0 5 0 15 5 25 10 15 0 15 0 15 -10 20 -10 15 -5 40 -5 35 -10 20 -20 -10 -5 -5 -5 -15 -5 -20 -10 0 -10 5 -5 5 -5 -5 0 -20 -5 -15 0 -15 -5 5 -5 25 0 5 0 5 -5 -5 -5 -25 -20 -5 -5 10 -15 15 -15 35 -10 30 -5 20 -10 25 -20 20 -5 0 -5 -5 -10 -20 -10 -20 -15 -15 -10 -15 -10 -15 -15 -5 0 0 -5 5 -5 20 -15 5 -10 10 -5 10 -10 5 -10 5 -5 5 -5 10 -5 10 -10 5 -10 15 -20 0 -5 0 -5 -5 -5 -15 0 -20 0 10 -10
-5 -10 -5 -10 -10 -10 5 -5 15 0 5 -5 -5 -5 -10 0 -10 -5 0 -5 0 -5 5 -5 5 -5 10 -5 25 -5 5 0 5 -5 -5 -5 -10 -10 0 -5 5 -5 5 -10 30 -5 10 -5 0 -5 5 -5 0 -5 -5 -10 -10 -5 -20 -15 -20 -5 5 -5 35 -20 25 -10 35 -10 20 -10 5 -5 10 -10 10 -5 5 -5 5 -5 -10 -10 -5 -10 -10 -15 -10 -5 -25 -20 -40 -15 -5 -10 -20 -10 -30 -20 -5 -5 -25 -15 -10 -5 -10 -5 -25 -15 -25 -15 -25 -10 -10 -5 -10 -5 -10 -5 -5 0 -25 -15 -35 -20 -5 0 -10 -5 -15 0 -5 -5 -20 10 -5 0 -15 -5 -10 -5 -25 0 -10 0 -5 -5 -5 5 5 10 5 5 0 5 -5 0 -5 -10 -5 -10 -5 -5 -20 0 -15 5 -10 0 5 0 5 -10 -10 0 -10 -5 -10 -5 -5 0 -5 10 -10 -5 -10 -5 -20 0 -10 -5 -20 -5 -10 0 -25 -5 -10 -5 -5 -5 -10 5 -35 -5 -30 -5 -10 0 -15 5 -10 -5 -15 -10 -20 -5 -5 5 5 0 10 5 10 5 0 5 -5 5 -5 0 -10 5 -10 10 -5 0 -5 -10 -5 -5 -5 0 -5 0 -20 0 0 5 0 5 0 5 5 0 5 0 5 5 -10 0 0 5 10 5 0 5 -5 0 -5 0 -25 0 -30 10 -10 0 -5 10 -5 0 -15 -5 -5 0 -10 5 -5 5 0 5 0 5 0 10 -5 10 5 10 5 10 5 0 0 15 0 10 0 5 0 5 5 0 -5 5 10 0 0 5 -5 5 0 5 -10 10 -5 10 -15 10 5 10 5 10 0 10 -5 5 -15 5
0 10 -5 10 0 10 5 5 5 5 25 15 0 10 20 0 -10 5 0 5 0 5 25 5 10 -5 20 5 20 5 0 5 0 5 -5 5 10 0 -5 0 0 5 10 0 15 10 0 5 20 5 25 10 15 5 10 5 25 15 10 0 5 10 20 10 5 0 10 15 30 10 15 20 10 5 0 5 10 0 10 5 20 5 20 0 5 -5 10 0 0 5 -5 5 0 5 10 0 0 5 0 5 -10 5 5 10 0 10 5 15 -10 5 -40 10 -10 0 -5 0 -10 10 0 10 5 0 -5 0 -5 -5 -15 0 -15 0 -10 0
;
2735 5755 0 -5 -15 5 -15 5 -10 0 -5 0 -10 0 -25 -5 -10 0 -15 5 -10 5 -15 15 -5 0 0 5 -20 0 -10 5 -5 0 -10 5 -20 10 -5 0 -5 0 0 -5 -5 5 -10 0 -20 -5 -5 0 -5 0 -35 -10 -10 -5 -5 0 5 5 10 20 5 15 5 5 0 5 -15 5 -5 0 -5 -5 -5 -5 -15 -5 -10 5 -25 5 -5 10 0 5 -15 10 -5 5 5 5 10 5 5 5 -15 0 -5 0 -5 10 5 5 0 5 -5 5 5 0 0 5 0 10 15 5 15 0 30 5 -5 5 15 5 20 5 20 0 30 5 55 0 5 5 0 5 0 5 10 0 20 0 65 -10 15 0 25 -10 10 0 40 0 55 -5 10 5 0 5 5 -5 10 -5 0 -5 -10 0 -5 -5 -5 0 -5 0 -5 -10 -10 -15 -15 -10 -10 -5 -5 -5 0 -5 0 -5 10 -30 0 -5 -5 -5 0 -10 0 -5 5 -5 10 -15 0 -5 5 -5 5 0 5 -5 -5 0 -20 -5 -5 -5 0 -5 -10 -5 -5 -5 0 -5
;
2260 5860 10 0 5 0 5 0 15 0 35 -10 0 -5 -15 0 -5 -5 -5 -5 -5 0 -10 -5 -15 -5 -25 0 -15 -5 -10 -5 0 -10 -10 -10 -5 0 -10 0 0 5 15 10 5 5 -10 0 -5 5 -15 5 -5 5 5 0 5 0 0 5 5 5 -15 10 10 0 5 0 10 0 5 0 5 0 5 0 10 10 10 0 10 5 5 -5
;
2290 5885 -5 -5 -5 0 -5 0 -10 -10 -10 0 -10 0 5 5 -10 10 -10 5 -15 0 -10 5 40 0 5 10 10 5 5 0 5 0 0 -5 5 -5 15 0 10 -10 0 -5 -10 0
;
1255 5580 0 -10 0 -5 -5 0 -10 -5 -10 0 -5 -5 -5 -10 5 -5 15 0 0 -10 -10 -5 -20 -5 -5 -15 0 -5 0 -10 0 -10 -20 -5 -10 15 0 5 -5 10 0 5 -5 10 -15 0 -10 0 -10 0 -15 15 5 10 -5 10 -5 0 0 5 -5 5 -5 0 0 5 5 5 15 0 10 0 15 15 5 5 15 0 5 -5 0 -5 0 -10 10 -5 5 5 5 5 0 5 5 5 -5 5 -5 0 20 10 15 5 10 0 15 0 10 0 5 -5 -5 -10 0 -5 0 -10
;
975 5485 -10 0 -5 0 -10 0 -15 -5 -10 0 -5 5 -30 5 -5 0 -20 0 0 10 0 5 -10 10 10 0 0 20 -5 5 -25 10 -20 10 5 30 0 10 -10 15 5 15 0 30 10 0 5 0 15 -5 10 0 5 -5 5 0 5 5 5 10 15 10 10 0 5 5 10 -5 5 -5 0 10 5 20 -15 5 -10 -5 -10 -10 -15 -20 -15 0 -15 -5 -10 5 -10 5 0 5 5 5 15 15 15 10 20 0 15 5 10 0 25 0 15 0 10 10 25 25 15 10 30 0 30 15 5 0 -10 -10 -5 -5 0 -5 10 -10 -5 -5 0 -15 -5 -10 -10 -15 -5 0 0 -20 0 -20 10 -5 10 -5 35 0 5 0 5 -5 -5 -10 -5 -5 -10 -5 -15 -5 -5 0 -10 10 -10 -5 -5 -5 -5 -20 -5 -15 -5 0 -5 0 -10 5 -10 -5 5 -5 5 -5 -10 -5 -10 -5 -5 -5 -10 -5 -5 -5 0 -10 5 -5 0 -10 0 -5 -15 -10 -5 -5 10 0 10 -5 5 0 5 -5 -5 0 5 -10
;
1065 5560 5 -5 5 -10 5 -15 0 -5 0 -5 0 -5 -15 -10 -20 0 -20 5 -25 5 -5 5 0 5 -10 10 0 15 15 5 30 5 5 0 5 -5 10 0 10 5 5 0
;
1135 5490 20 -5 10 0 10 -5 0 -5 0 -5 -5 -5 -10 0 -15 0 -40 10 0 15 0 5 20 0 10 -5
;
1075 5475 -5 0 -5 10 -5 0 10 5 5 5 10 10 5 10 5 0 -5 -10 -15 -25 0 -5
;
1510 5500 -5 0 -15 5 -20 5 0 15 5 5 40 -15 0 -5 -5 -10
;
1885 4950 -5 0 -5 0 -5 0 -10 0 -5 -5 -5 -5 -10 0 0 -5 -5 0 -20 -10 -5 -5 0 -10 0 -5 -5 0 -10 -5 -5 0 0 -5 -5 0 -10 -5 -15 -5 -10 0 -20 0 -10 0 -5 0 -10 -5 -5 -10 -5 -10 -5 10 -5 0 -10 0 -5 5 -10 5 -5 0 -5 0 -10 -5 -5 0 -15 0 -15 0 -25 10 -5 0 -5 0 -10 5 -20 5 -10 0 -5 0 -5 0 -5 0 -10 5 -5 0 -5 0 0 -15 -5 -10 -10 0 -10 -10 0 -5 -15 0 -5 5 -5 -5 -10 0 -15 0 -15 0 -5 10 -10 5 -5 0 -5 0 -5 5 -5 10 -15 5 -10 0 -5 5 -5 5 -5 5 -5 0 -10 5 -15 10 -10 10 -10 0 -5 0 -5 5 -5 5 -10 15 -5 5 -5 5 -5 0 0 5 5 5 0 5 5 0 0 5 -5 5 -5 5 -10 5 -10 5 0 5 -5 5 -5 5 0 5 5 0 10 -5 5 -5 5 5 10 10 10 5 10 0 5 0 5 5 10 -5 10 0 5 5 0 5 20 0 5 10 5 0 5 0 5 0 5 0 10 10 15 0 20 5 10 5 10 0 10 5 15 5 5 0 -10 5 -5 5 5 5 5 0 15 -5 5 0 0 -5 5 -5 5 0 -5 -5 5 0 5 -5 5 0 5 5 10 0 10 5 0 5 0 5 15 0 10 -5 5 -5 0 -5 5 -5 5 0 5 0 20 -5 10 0 5 -5 10 0 5 -5 5 0 0 -5 5 5 25 0 5 -5 5 0 0 -5 0 -5 -5 0 -5 0 -5 -5 -5 -5 5 0 5 -5 5 0 15 -10 10 -15 5 0 5 0 10 5 5 5 5 0 10 5 -10 10 -5 5 5 5 10 -5 15 0 25 -15 5 0 10 0 10 5 5 0 5 -5 -5 -5
-10 -5 5 -5 5 0 5 -5 5 -5 5 0 5 -5 10 5 5 5 5 -5 10 -5 5 0 5 -5 5 5 15 -5 5 0 5 -5 -5 -5 5 -5 20 -15 5 -5 0 -5
;
1360 4550 30 -5 5 0 0 5 5 0 10 0 5 0 15 0 5 0 10 0 5 10 5 5 5 0 0 -5 5 -5 10 -5 5 0 5 -5 5 5 5 0 15 -5 15 0 10 0 0 5 -5 5 0 5 5 5 -10 5 5 5 15 5 20 5 0 5 5 10 -5 5 -5 5 0 5 5 5 5 0 10 5 5 0 10 5 5 0 5 5 5 5 15 -5 0 5 0 10 5 0 0 5 15 -5 5 0 5 0 20 -10 10 -5 10 -10 10 -5 10 -5 10 -5 5 -10 10 -5 15 0 5 -5 5 -5 5 0 10 -5 15 -5 30 0 5 0 5 0 10 0 10 5 10 10 5 0 15 0 5 5 0 -5 0 -5 -5 0 5 -10 5 -10 -5 -5 5 -5 10 0 0 -5 -5 -5 0 -5 10 -5 15 -5 10 -5 5 0 0 -5 0 -5 -10 0 -10 0 -5 5 0 -5 -10 0 5 -20 -5 -5 -5 0 0 -5 -5 0 -10 5 -5 0 0 5 0 5 -5 5 -10 5 -15 0 -10 0 -5 0 -5 5 -10 0 -5 -5 -15 5 -5 -5 -5 0 -10 0 -10 5 -5 0 -10 -5 -5 0 -5 5 -10 0 -10 0 -5 0 -5 0 -25 15 -10 -10 -25 0 -10 -5 -10 -10 -5 -5 -5 5 -10 0 -10 15 -10 0 -5 0 -10 0 -5 -20 0 -15 0 -10 15 -5 15 -15 5 -5 5 -5 0 -10 5 -15 10 -10 10 -5 5 -5 15 -10 10 -10 20 -15 20 -15 15 -5 0 -10 5 -5 10 -10 20 -15 5 -5 0 -5 -5 0 -5 0 -20 15 -20 10 -25 20 -30 5 -20 10 -15 0 -10 -5 -10 0 -5 0 -5 5 0 5 0 5 -15 10 -15 5 -15 10 -30 25 -10 10 10 0 5 0 5 5 5 0
10 -5 -5 10 -15 5 -25 20 -10 10 0 10 0 15 -5 15 -20 10 -10 10 -15 5 -10 0 -5 -5 0 -15 -15 -15 -5 -5 -10 -10 -5 0 -5 0 -10 15 -10 10 -5 5 0 10 -10 25 10 0
;
1720 4315 -10 -5 -40 0 -15 5 -15 5 -5 0 15 5 15 -5 5 0 35 -5 15 0
;
1520 4435 -5 -5 -5 5 -5 5 -5 5 -10 5 0 5 -15 10 0 5 5 -5 5 -5 5 0 10 -5 10 -10 15 -10 -5 0
;
1845 4255 0 -5 5 0 0 -5 -15 10 -20 10 -30 15 -25 5 -35 10 -20 5 10 5 5 0 50 -20 -5 5 10 0 5 0 5 -5 5 -5 15 -5 5 -5 20 -10 5 0 10 -5
;
2800 4195 -10 5 -5 0 -5 -5 -5 0 -10 0 -5 0 -5 -5 -10 5 -10 10 -5 5 -5 0 -5 0 -20 -5 -5 0 -5 -5 -10 0 -10 -5 -10 0 -5 -5 0 -5 -5 0 -15 -5 0 -5 -5 0 0 -5 -10 5 -10 0 0 -5 -5 -5 5 0 0 -5 5 -10 0 -5 0 -5 -10 -5 -15 -5 -10 5 -10 -5 -10 0 -5 0 -15 -5 -15 0 -10 5 -15 5 -15 5 -5 -5 -5 0 -10 5 -5 5 -5 0 -5 10 -10 -5 -10 5 -5 0 -20 0 0 -10 -5 0 -5 0 -5 0 -15 -5 -10 0 -10 0 -10 0 -10 0 -10 0 -10 -10 -15 5 -10 0 5 0 0 25 5 10 0 5 -5 5 -5 5 -5 15 -5 5 -10 0 -10 5 -10 5 -15 15 5 5 5 0 5 10 5 5 -5 0 -5 5 0 10 0 5 0 5 0 5 0 5 5 0 5 5 15 0 10 10 5 0 5 10 5 0 0 5 5 5 -15 5 -5 5 -5 5 -5 5 -15 5 -5 5 -5 10 0 5 -5 5 0 5 -5 5 0 5 5 10 0 5 5 0 15 10 0 5 5 5 5 5 10 -5 15 -5 10 -5 -5 -5 0 -5 -10 0 -5 -5 0 -5 0 -5 5 0 35 0 30 0 40 -5 30 -5 20 5 35 -5 35 -5 35 -5 20 5 10 5 15 10 25 15 30 10 35 5 25 0 35 -15 10 0 10 0 5 -5 5 0 15 5 5 -10 10 -10 15 -5 15 0 5 0 20 0 -5 -25 -10 -10 -15 5 -15 -5 -10 -15 -5 0 -5 -5 -5 -20 0 -25 -10 -5 -5 0 -25 -25 15 -5 5 -5 10 -15 20 -15 0 -10
;
1920 4355 -5 0 -5 0 0 -5 -5 5 -10 0 0 -5 0 -5 10 -10 0 -5 -5 0 -5 5 -5 0 -5 0 -10 -5 -5 -5 -5 -5 0 -5 -5 -5 0 -5 -10 -5 -5 0 0 -5 0 -10 0 -5 10 -15 0 -5 -5 0 -5 -5 -10 5 -5 0 -20 10 -5 5 -15 5 -5 5 -5 5 -5 0 -10 0 -5 5 5 0 0 5 -5 5 -20 15 -10 10 -5 5 0 10 -15 5 -20 15 -20 15 -10 10 -15 10 -5 5 -10 5 -10 10 -5 15 0 10 -5 5 -5 5 -15 15 -15 5 0 10 0 15 5 20 10 0 5 0 10 0 10 -15 10 0 5 -5 5 5 10 10 10 5 25 0 10 10 25 -15 5 0 5 0 10 0 10 0 5 -5 5 0 10 5 5 0 10 -5 10 0 5 0 5 5 15 -5 5 5 10 0 5 -5 5 0 10 0 15 0 10 -5 5 -5 0 -5 0 -5 5 0 10 -5 5 0 5 0 10 5 10 0 5 0 5 0 0 -5 0 -5 -5 -10 -10 -10 -5 -5 0 -5 0 -10 -5 -5 5 0 0 -5 10 0 10 -5 10 -10 10 -10 5 0 0 -5 -5 0 -10 0 -10 0 -5 0 -5 0 0 -5 10 -10 15 -15 0 -5 0 -5 -5 -5 -5 0 -5 5 -5 0 -5 0 -5 -5
;
420 5140 10 -5 5 0 5 0 0 10 5 0 5 0 5 0 5 -5 5 0 10 10 5 0 0 -5 0 -5 5 0 10 0 5 5 5 0 0 -5 5 -5 10 -5 10 -5 15 0 5 5 5 -5 5 -5 15 -5 5 0 5 0 -5 -5 -5 -10 0 -5 -10 -10 0 -5 5 0 5 -5 5 0 10 0 10 0 10 -5 5 -5 10 -5 -10 -5 5 -5 10 0 5 -5 0 -5 0 -10 -15 -5 -10 -10 0 -5 0 5 -5 0 -5 0 -15 -5 -5 -10 0 -5 -5 -5 0 -5 0 -5 5 -5 10 -10 -5 -5 -5 -5 -10 0 -10 0 -5 -5 -5 0 -5 5 -10 5 -5 5 0 5 -10 0 -10 0 -5 5 -5 5 -5 0 -10 0 0 5 0 5 -5 5 5 20 -5 0 -5 0 -5 -5 -5 -5 0 -5 -10 -5 -20 0 -15 0 -5 0 0 5 5 5 0 5 -5 5 0 5 0 5 -10 5 -10 5 -10 0 -5 0 -5 0 -5 -5 -5 5 0 10 -5 5 -10 0 -20 0 -5 5 0 5 0 5 -5 10 -5 0 -5 5 -10 -5 -10 0 -5 -5 -10 5 -10 5 -5 10 0 5 0 5 -5 5 0 5 40 15 25 10 15 5 5 -10 0 -5 5 0 5 0 10 5 10 0 5 -5 5 0 5 -5 5 0 15 5 10 5 5 5 0 5
;
3175 5210 -20 0 -20 0 -15 -5 -5 0 -5 5 -10 -5 -15 -10 -10 -5 -10 -10 0 -5 -5 -5 -5 -10 0 -5 5 -10 0 -5 5 -5 -5 -5 -5 -5 -10 0 -10 10 -5 5 -10 5 -5 5 -10 0 -15 -5 -20 0 -15 0 -10 -5 -10 0 -5 0 -5 10 -10 10 -5 5 -5 0 -5 -5 0 -5 -5 0 -10 0 -5 -5 -5 -5 -5 0 -5 0 -5 10 -5 0 -15 0 -10 5 -10 0 -5 0 -5 -5 -10 0 -15 5 -5 -5 -5 -5 -5 0 0 5 -10 5 -15 0 -10 0 -5 0 -5 0 -10 15 -10 0 -10 0 -20 0 -20 5 -10 0 -5 5 -15 0 -30 5 -15 0 -20 0 -35 5 -20 0 -5 -5 -15 0 -15 0 -10 0 -10 0 -15 -5 -5 0 0 -5 -15 -15 -15 -5 -5 0 -10 0 -5 5 -10 0 -5 0 -5 -5 0 -5 0 -5 -5 10 0 10 5 5 5 5 -5 10 5 5 0 10 -5 5 -10 5 -5 0 -10 5 -15 5 0 5 0 5 10 10 10 5 10 5 35 10 5 5 0 5 0 5 0 10 0 15 -5 5 -5 15 -20 35 -10 35 5 -5 20 0 10 5 10 0 5 0 10 0 10 0 5 -5 5 0 20 5 10 5 15 -5 5 5 0 10 5 5 20 0 5 0 10 5 10 5 5 0 10 5 5 -5 5 -5 -5 0 0 -5 5 0 15 0 5 0 0 5 0 5 -5 5 -10 0 -5 0 0 5 0 5 5 5 10 10 5 5 -5 5 0 5 10 15 5 5 10 5 15 0 5 5 5 5 5 5 5 5 30 0 5 5 10 5 5 0 -5 5 -5 0 -20 0 -5 5 5 10 5 10 5 5 0 5 0 5 15 0 5 0 15 10 10 5 25 -5 15 0 15
0 5 10 5 5 20 15 15 5 5 0 5 0 15 -10 10 5 15 0 10 -5 5 -5 5 -5 5 0 15 5 10 0 5 0 20 -5 5 0 5 -5 -5 -5 0 -5 5 -10 10 0 15 5 5 0 5 0 5 5 10 5 5 0 10 0 20 0 20 -5 5 -5 10 -5 5 -5 5 -5 10 0 5 0 5 0 0 -5 0 -5 0 -10 -5 -5 -5 0 0 -5 10 -10 5 -5 5 -5 0 -5 -15 -10 0 -5 -5 -5 0 -5 20 -10 10 -5 5 0 0 -5 -5 -10 -5 0 15 -5 5 -5 5 -10 10 -10 25 -10 15 -5 5 0 0 -5 0 -5 -5 -10 -5 -5 5 0 20 0 20 0 25 -10 0 -5 -5 -5 5 0 0 -5 25 -10 0 -5 0 -5 -5 0 -5 -5 -15 -5 0 -5 -20 -5 -10 -5 -10 0 -20 0 -5 5 -5 5 -10 0 -10 0 -15 0 -5 -5 -5 -10 -5 -5 5 0 5 -5 10 -10 10 -5 0 -5 -5 -5 5 -5 5 -10 0 -10 0 -15 5 -5 5 -5 5 -5 0 -5
;
955 4725 5 15 0 5 -5 5 -5 0 5 5 10 0 5 0 5 5 10 -5 10 -5 10 -5 0 -5 5 0 5 -5 5 0 0 -5 5 0 5 0 5 5 5 5 5 15 5 0 15 0 10 -5 10 0 5 -5 5 0 5 -5 5 0 10 0 5 0 10 0 5 5 5 5 5 0 10 5 15 5 50 0 0 5 0 5 5 0 10 0 10 -5 5 0 5 0 5 0 10 0 5 0 5 -5 0 -5 10 -5 5 0 5 0 5 0 0 10 0 5 0 5 -5 0 -5 0 -5 0 0 5 5 5 0 10 -10 10 -10 10 5 5 10 5 20 10 5 0 5 0 10 5 10 0 0 5 5 15 5 5 15 -10 5 5 5 0 5 5 0 10 0 5 5 0 5 0 10 -5 5 -10 15 0 15 0 10 0 5 5 5 -5 15 0 0 5 10 10 10 0 5 10 0 15 5 0 5 0 10 -5 5 0 5 0 5 0 10 0 20 -5 10 -5 5 0 5 0 25 -10 15 0 15 0 5 0 10 5 5 0 5 0 10 -5 5 -5 10 0 5 0 5 -10 0 -5 -5 -5 -5 -5 0 -5 10 -20 10 -10 5 -5 5 -5 -5 -5 0 -5 -5 -5 0 -5 0 -5 0 -5 -10 0 -10 0 -5 0 -5 0 -10 5 -5 0 -5 0 -5 0 -5 -5 -5 -5 5 0 20 -5 5 -5 -5 -5 -5 -5 -5 -5 -5 0 -5 0 0 -5 0 -10 -5 -5 5 -5 5 0 0 -5 0 -5 -5 -5 -10 0 -10 -5 -15 -10 -5 0 -5 -5 0 -10 -5 0 -20 0 -10 0 -10 -5 -10 0 -25 0 -20 0 -5 -5 -5 0 -5 0 -5 -5 -5 -5 -5 -5 -10 0 0 -5 -5 0 -5 0 -5 0 -5 5 -15 0 -15 0 -10 5 -5 0 -10 0 -10 0 -5 0 -20 5 -15 0 -20 0 -35 10
-10 0 -10 0 -10 0 -10 5 -5 5 -10 10 -10 10 0 5 0 5 5 0 0 5 -5 0 -20 -5 -20 -5 -5 0 -5 0 -10 0 -10 0 -20 0 -10 -5 -10 -10 0 -5 -5 0 -5 -5 -10 5 -10 0 -5 5 -10 0 -10 0 -5 0 0 5 -5 5 -5 5 -15 -15 -5 0 -15 5 -10 5 -5 5 -10 5 -15 0 0 5 0 5 -5 0 0 5 0 5
;
860 3695 0 -5 0 -5 -10 -5 -5 -5 -10 -10 -10 -10 -5 -5 10 -5 5 -5 0 -5 -5 -15 0 -15 -5 -20 0 -5 5 -10 0 -5 5 -5 -5 -20 5 -10 5 -10 -10 -10 0 -10 -5 -15 0 -10 -5 -10 -10 -10 -5 -5 -10 -5 -10 -5 -10 -15 -20 -10 -5 -5 0 -10 0 -15 5 -15 10 -15 5 -20 5 -10 15 -10 20 -5 0 -5 10 -10 10 -25 5 -15 15 -15 20 -10 15 -10 15 -10 5 -5 5 -20 5 -25 10 -25 5 -20 5 -30 5 -20 5 -20 5 -20 -10 -5 -10 -10 10 -10 15 -20 10 -15 0 -10 10 -20 5 -15 0 -10 5 -15 -5 -40 5 -50 5 -25 -5 -25 -10 -20 0 -15 5 -15 5 -15 5 -5 0 -20 -5 -10 -15 -10 -20 -10 -5 -10 -5 -10 5 -10 15 -15 20 -30 20 -25 0 -10 5 -20 5 -25 10 -10 5 -10 10 -5 5 -5 5 0 25 5 40 -10 40 -15 5 0 5 -15 15 -25 10 -20 10 -20 -50 -30 -50 -30 -55 -30 -50 -30 -50 -30 -55 -30 -50 -30 -55 -30 -30 -25 -25 -15 -25 -25 -25 -20 -20 -20 -30 -20 -10 -10 -30 -25 -10 -5 -40 -10 -35 -5 -35 -5 -20 -5 -20 -5 -35 -5 -20 -5 -25 -5 -5 0 -5 0 -5 0 -5 0 -10 5 -5 5 0 5 5 5 5 5 0 5 0 5 5 0 0 5 0 5 -5 10 0 15 0 5 0 5 -5 5 -15 5 -15 5 -5 0 -15 5 -15 5 -10 0 -10 15 -10 5 -25 0 -10 5
-10 5 -5 5 -5 5 0 5 -5 5 -30 15 -10 5 -5 5 0 10 0 10 0 5 0 5 -15 10 -35 20 -30 25 -35 20 -30 20 -35 20 -30 25 -35 20 -30 20 -35 20 -35 25 -30 20 -35 20 -30 25 -35 20 -30 20 -35 20 -25 20 -30 20 -25 15 -25 15 -20 10 -20 10 -15 15 -20 10 -20 10 -20 10 -15 10 -20 15 -20 10 -20 10 -15 10 -20 10 -20 15 -20 10 -15 10 -20 10 -20 15 -20 10 0 20 0 15 0 25 0 20 0 20 0 15 0 15 0 10 5 0 10 5 15 15 5 5 10 5 25 15 5 0 25 20 10 5 10 0 5 0 10 10 10 10 10 0 5 5 25 -5 10 0 10 -5 5 5 5 0 5 5 0 10 0 5 5 0 10 0 15 0 5 0 15 5 20 0 20 5 15 5 15 10 10 10 15 20 10 10 15 10 20 5 5 5 25 5 15 10 15 10 15 5 15 0 5 0 0 5 5 5 -5 5 -10 5 -5 0 -5 5 5 5 0 5 0 5 0 10 -5 5 0 5 0 5 0 5 10 5 5 0 10 0 15 0 45 15 5 10 0 10 5 0 5 5 15 0 20 5 5 0 20 -5 20 0 25 0 15 0 15 0 20 0 5 0 0 5 0 10 0 10 10 5 10 5 -5 10 -10 5 -10 10 -5 0 -10 10 -5 10 -5 15 -10 15 -5 10 5 25 -5 15 0 10 0 5 0 15 0 20 -10 15 5 10 0 5 -5 5 -5 5 0 5 5 5 0 5 -10 10 -25 10 -5 10 0 5 20 0 10 0 25 10 15 10 15 5 15 15 10 10 20 5 45 20 10 0 15 -5 15 5 10 5 10 15
15 10 20 10 30 10 15 10 30 5 70 5 40 5 25 0 25 15 10 5 55 0 30 10 95 0 15 -5 10 -5 20 -10 10 -5 10 5 35 10 30 5 20 10 10 10 15 5 10 -10 35 -10 20 5 10 0 -5 15 25 -5 15 -5 20 -10 10 -5 25 5 45 5
;
1935 4185 0 5 0 10 0 5 0 10 -5 0 5 10 5 10 5 5 10 10 5 5 5 10 5 0 5 0 0 -5 0 -5 0 -5 5 0 5 0 10 0 10 5 5 -5 10 -5 5 -10 10 -5 5 0 10 -10 0 -5 10 -15 0 -10 -5 -5 -5 -15 0 -5 0 -10 -5 -5 5 -10 0 -5 0 -10 5 -10 5 -5 5 -5 5 -10 5 -5 10 0 10 0 0 -5 0 -5 5 -10 5 -5 0 -5 -5 -5 -5 -5 -5 -5 -10 0 -5 -5 0 -5 -5 -5 0 -5 -5 -10 0 -5 -5 0 -5 -5 -10 0 -5 0 0 -5 -5 0 -5 0 0 -5 5 -5 5 -5 0 -5 -5 0 -5 0 0 -5 -5 -5 -5 -5 -5 0 -10 5 -5 0 0 10 -5 5 -10 20 -35 15 -10 10 -5 5 -5 5 5 0 5 0 5 -5 0 5 0 5 -10 15 0 5 5 15 5 15 0 15 5 15 -5 5 0 15 5 10 5 5 5 5 0 15 -15 5 -10 0
;
17820 -1760 20 20 40 -20 -20 -60 -60 0 -60 0 -20 40 40 40 60 -20
;
-18000 -1600 20 0 -20 -60 35940 -20 -60 -20 -20 40 40 20 40 0 60 40 -36000 0
;
3400 -100 360 -200 20 -60 140 -100 -40 -140 0 -40 60 -40 0 -20 -20 -80 0 -20 0 -40 40 -80 40 -80 40 -40 -80 -40 -120 -40 -60 0 -40 -40 -60 0 -20 -20 -120 40 -80 -20 -40 140 -20 60 -20 20 -100 20 -60 20 -60 20 -40 20 -40 20 -60 140 -60 40 -20 60 20 60 -20 100 40 0 40 40 40 40 20 20 0 40 -20 20 -20 40 40 20 0 60 -40 40 40 20 100 0 220 0
;
-860 2760 0 -20 0 -160 -340 20 0 -260 -80 -20 -40 -40 20 -140 -380 0 -20 -40 0 40 220 20 20 20 40 60 40 120 120 120 60 120 20 20 40 60 80 20 40 -20 40 0 40 20 60 20 0 40 20 0
;
-12280 4900 -20 0 -200 100 -60 40 -180 40 -60 100 20 60 -140 40 -20 80 -120 60 0 60 60 40 0 80 -180 60 -100 100 -60 80 -80 40 -80 40 -40 60 -100 -40 -100 -40 -100 60 -60 40 -100 20 -100 20 0 560 0 380 180 -40 160 -40 100 -20 100 60 120 20 140 0 160 40 160 20 60 -40 80 20 20 40 80 0 160 -100 140 80 20 -80 120 20 40 20 120 0 140 -40 240 -40 140 -20 100 20 140 -60 -160 -40 200 -40 260 20 80 20 120 -60 100 40 -100 60 60 20 120 0 80 20 80 -20 100 -60 120 0 180 -40 140 20 160 0 -20 60 100 20 140 -40 0 -100 80 80 80 0 40 100 -120 60 -100 40 0 120 120 80 140 -20 100 -40 120 -120 -80 -40 180 -40 0 -100 140 80 120 -60 -40 -80 100 -60 100 80 80 80 0 100 140 0 160 -20 140 -40 0 -60 -80 -40 80 -60 -20 -40 -200 -80 -140 -20 -100 40 -20 -60 -100 -80 -40 -40 -100 -80 -160 0 -80 -40 0 -60 -120 -20 -120 -80 -100 -120 -40 -60 0 -120 140 -20 40 -100 60 -80 140 20 180 -40 100 -40 60 -40 140 -20 100 -40 160 -20 120 0 -20 -100 20 -100 80 -100 140 -100 80 40 60 100 -60 160 -60 40 160 60 120 60 40 80 0 60 -80
80 -120 80 120 100 -40 100 -40 160 80 20 180 -40 100 0 80 20 80 -20 140 -60 20 -40 180 -20 0 -80 40 -120 80 -20 80 -60 140 60 100 100 60 60 80 -100 120 -120 120 -120 -40 -60 140 -60 80 -60 160 -20 60 -40 40 -80 80 -20 40 -40 20 -100 -80 -40 -80 -40 -160 -40 -120 -80 -180 -20 -200 20 -160 0 -100 0 -80 -60 -140 -60 -140 -120 -120 -100 100 20 160 120 200 100 160 0 80 -40 -100 -80 40 -100 40 -80 120 -40 160 0 100 120 20 -80 60 -20 -120 -80 -220 -60 -100 -40 -120 -60 -80 0 0 80 180 80 -160 0 -120 0 -60 60 0 120 -40 40 -80 -20 -20 20 -80 -80 -40 -60 -20 -60 -40 0 -40 -20 -20 -20 -180 0 -140 0 -60 -20 -100 -80 -40 -40 -100 0 -100 0 -40 -20 20 -20 0 -20 0 -20 -120 -40 -100 -20 -120 -60 -20 0 -40 20 -20 20 40 40 40 60 20 60 -20 80 -20 100 -100 40 20 20 -20 20 -20 0 -20 0 -20 40 -20 -20 -20 0 0 20 -20 0 0 20 -80 40 -80 40 -100 40 -100 40 -80 -40 -40 0 -120 20 -80 0 -100 20 -100 20 -80 0 -20 20 -20 60 -40 0 0 -40 -200 0 -340 0 -340 0 -300 0 -300 0 -300 0 -300 0 -100 0 -300 0 -280 0
;
-8400 6240 80 60 140 0 0 -20 -120 -60 -80 0 -20 20
;
-7980 7280 -100 60 0 20 40 20 240 -20 160 -40 20 -40 -120 0 -100 0 -100 0 -40 0
;
-8040 6200 40 40 40 0 40 -20 -40 -60 -40 20 -40 20
;
-9360 7500 -60 -40 -140 0 -120 40 60 40 140 20 80 -40 40 -20
;
-9380 7760 -40 -20 -200 20 -20 20 200 0 60 -20
;
-9680 7880 120 -40 -20 -40 -160 -20 -80 20 -40 40 0 40 120 0 60 0
;
-8820 7440 -160 20 -260 20 -40 60 0 40 -100 60 -220 0 -120 40 40 40 220 -20 100 -20 200 0 80 -40 -20 -40 120 -20 60 -20 140 0 140 -20 160 20 200 20 160 0 120 -40 20 -40 -60 -40 -160 -20 -120 20 -280 -20 -220 0
;
-11120 7820 140 -20 -40 -40 -180 -20 -160 40 80 20 160 20
;
-11100 7880 140 -20 -120 -20 -180 0 0 20 120 20 40 0
;
-5560 5140 -60 -80 -60 -80 60 40 80 -20 -40 -40 80 -20 60 20 100 -40 -40 -60 80 0 0 -40 40 -60 -40 -100 -60 0 -60 20 20 80 -20 20 -120 -100 -60 20 80 40 -100 20 -120 0 -180 0 -20 20 60 40 -40 40 80 60 100 160 60 40 100 40 40 0 -20 -20
;
-8380 6520 100 -40 120 -40 0 -40 80 0 60 -20 -80 -40 -160 20 -60 60 -80 -60 -160 -60 -20 60 -140 0 80 40 20 80 40 100 60 -20 20 -40 60 20 60 -20
;
-7880 7240 100 40 220 -60 140 -40 20 -40 180 20 100 -60 240 -40 80 -40 100 -100 -180 -40 240 -80 160 -20 140 -80 160 -20 -40 -60 -180 -120 -120 40 -160 100 -120 -20 -20 -60 120 -40 120 -60 40 -20 80 -100 -40 -80 -120 40 -260 80 140 -100 100 -60 20 -20 -260 40 -220 60 -120 40 40 20 -160 60 -140 40 0 -20 -300 -20 -80 40 80 80 180 0 200 0 -20 40 20 60 140 80 -40 60 -40 20 -140 60 -200 20 60 40 -100 60 -100 0 -80 40 -40 -40 -200 0 -360 20 -200 20 -160 20 -100 40 120 40 -140 0 -40 100 80 100 100 40 260 20 -80 -60 80 -60 100 80 240 40 180 -100 -20 -80 200 40
;
-9460 7420 220 0 180 -40 -140 -80 -120 -20 -100 -80 -120 0 -60 100 0 40 60 40 80 40
;
-12280 7620 160 60 200 80 160 -20 140 20 -20 -80 -80 -20 -80 -20 -200 -40 -140 -20 -140 40
;
-13280 5400 100 20 -20 -120 80 -80 -40 0 -60 40 -40 40 -40 40 -20 40 0 40 40 -20
;
-10540 7940 180 -20 280 -40 80 -40 40 -40 -180 0 -160 40 -220 0 100 20 -120 40 0 40
;
-12360 4860 -40 -20 -160 40 -40 40 -80 40 -20 20 -100 20 -40 60 0 20 100 -20 80 -20 80 -20 40 -20 40 -60 100 -40 40 -40
;
-12160 7440 140 -20 260 0 100 -40 100 -40 -120 -20 -240 -60 -120 -80 0 -40 -260 -40 -60 40 -240 40 60 40 60 80 80 60 -100 60 340 20
;
-10780 7580 80 20 120 0 0 -60 -60 -40 -320 -20 -260 -40 -160 0 0 40 200 40 -460 -20 -140 20 140 100 100 20 280 -20 180 -60 180 -20 -140 100 80 40 100 -20 40 -40 40 -40
;
-10660 7300 120 -40 60 -100 40 -60 160 -60 180 -40 0 -40 -180 0 80 -40 -40 -40 -180 20 -180 20 -120 0 -180 -40 -260 -20 -180 0 -40 40 -140 20 -100 0 -120 80 80 0 140 20 140 0 140 20 -200 20 -200 0 -160 0 -40 40 220 40 -140 -20 -180 40 80 80 80 40 260 60 100 -20 -40 -60 220 40 140 -60 100 60 100 -40 80 -100 60 40 -80 100 80 20 100 -20
;
-10040 7280 -120 60 120 40 120 -20 180 20 20 -40 -80 -40 140 -40 -20 -100 -160 -40 -100 20 -60 40 -240 80 0 20 200 0
;
-10660 7360 140 0 60 -20 -80 -60 -160 60 40 20
;
-9840 7680 60 -60 0 -40 -40 -80 -160 -20 -100 20 0 60 -180 0 0 80 120 0 140 20 140 0 20 20
;
-9600 8060 60 40 120 0 -60 20 240 0 120 -40 180 -20 160 -20 80 -80 120 -20 -140 -40 -180 -80 -180 0 -200 20 -120 40 0 40 80 20 -180 0 -100 40 -80 40 80 40
;
-9160 8180 160 20 100 20 200 0 160 40 120 0 100 -20 80 40 140 20 160 20 320 0 40 -20 300 20 220 0 220 0 260 -20 220 0 180 -40 0 -20 -260 -40 -240 -20 -80 -20 220 0 -240 -80 -160 -20 -180 -80 -200 -20 -60 -20 -320 0 140 -20 -60 -20 80 -40 -100 -40 -140 -20 -60 -40 -140 -40 20 -20 160 0 20 -20 -280 -60 -260 20 -300 -20 -140 20 -180 0 -20 60 180 20 -40 80 60 0 260 -40 -140 60 -160 20 80 40 180 20 40 40 -160 40 -40 40 280 0 80 -20 160 40 -220 20 -360 0 -180 20 -80 40 -120 40 -20 20
;
-7520 6740 -60 -20 -120 -20 -20 60 40 60 100 0 60 -20 0 -40 0 -20
;
-9620 6940 60 -20 -60 -40 -140 20 -80 0 -140 40 80 40 80 40 100 -40 60 -20 40 -20
;
-6460 4980 40 20 140 -20 100 -60 -40 -20 -140 40 -100 40
;
-6400 4700 40 -40 60 -20 100 0 -60 -40 -20 0 -140 40 -20 40 40 20
;
-12280 4900 280 0 300 0 100 0 300 0 300 0 300 0 300 0 340 0 340 0 200 0 0 40 40 0 20 -60 20 -20 80 0 100 -20 100 -20 80 0 120 -20 40 0 80 40 100 -40 100 -40 80 -40 80 -40 0 -20 20 0 0 -20 20 0 20 20 20 -40 20 0 20 0 20 -20 -20 -20 100 -40 20 -100 20 -80 -20 -60 -40 -60 -40 -40 20 -20 40 -20 20 0 120 60 100 20 120 40 0 20 0 20 -20 20 40 20 100 0 100 0 40 40 100 80 60 20 140 0 180 0 20 20 40 20 40 0 20 60 40 60 80 80 20 -20 80 20 40 -40 0 -120 60 -60 20 -40 -100 -40 -100 -40 -120 -40 -40 -60 -20 -20 0 -40 40 -60 40 0 -20 40 40 -20 -20 -40 -60 -20 -60 0 -60 0 -40 -20 -60 0 -100 -20 160 20 20 -20 -140 -40 -60 0 0 20 -20 -40 20 0 -20 -60 -80 -80 0 20 -20 0 -40 20 20 -40 40 -20 0 -40 -40 -40 -60 -80 20 80 -40 40 -20 80 -20 -40 20 -80 -60 20 60 -20 20 -100 20 -20 20 -20 0 -100 -60 -80 -100 -20 -60 -60 -60 -20 -40 -40 -20 -20 -120 -60 -40 -60 -60 -60 0 -60 0 -80 40 -80 40 -80 0 -40 60 -120 0 -60 -20 -40 -20 -60 -20 -20 -60 20 -20 40 -40 20 -40 100 -60 60 0 40 20 80 -40 60 -80 80 -20 0 -120 -40
-60 60 -60 20 -120 -20 -80 20 -80 0 -40 -20 20 -40 0 -40 20 -20 -20 0 -40 20 -40 -20 -60 0 -80 40 -80 0 -80 20 -60 0 -80 -40 -100 -60 -100 -40 -60 -60 -20 -40 0 -80 0 -40 20 -40 -40 0 -60 20 -80 40 -40 40 -20 80 -60 60 -20 40 -60 80 -60 40 -80 0 -80 -80 -80 20 -40 40 -40 60 -20 40 -60 40 -60 40 -40 40 -160 0 0 -40 -80 0 -200 0 -240 60 -140 60 0 20 -120 -20 -120 0 0 40 -80 60 -40 20 -20 20 -40 0 -40 40 -100 0 -20 20 -20 60 -100 100 -80 140 0 20 -40 40 -80 80 0 80 -60 60 20 80 0 80 -40 80 40 100 20 80 0 100 0 120 -40 100 -20 40 0 20 140 -40 60 -100 20 40 -20 80 -20 80
;
-15540 2000 20 0 20 -20 20 -20 0 -20 -40 -20 -40 -20 -40 0 0 40 0 40 20 20 -20 20 20 0 40 -20
;
-16640 6040 80 -20 0 -20 -60 -20 -60 20 -60 20 100 20
;
-15320 5800 60 0 40 -40 -80 -40 -100 -40 -60 20 0 40 80 40 60 20
;
-14100 6980 0 -380 0 -560 100 -20 100 -20 60 -40 100 -60 100 40 100 40 40 -60 80 -40 80 -40 60 -80 100 -100 180 -60 0 -80 -60 -40 -40 40 -100 20 -20 100 -140 80 -40 100 -100 0 -160 0 -120 40 -200 100 -100 20 -180 20 -140 0 -200 40 -120 40 -100 -20 20 -60 -60 0 -120 -20 -80 -40 -120 -20 0 60 40 100 100 20 -20 20 -120 -40 -80 -80 -140 -60 80 -60 -100 -60 -120 -40 -100 -40 -20 -40 -160 -60 -20 -40 -120 -40 -60 0 -100 -20 -100 -40 -80 -40 -180 -20 -20 20 120 40 100 40 100 40 120 20 60 40 140 60 20 20 60 40 20 80 60 60 -120 -40 -40 20 -40 -40 -80 60 -20 -40 -40 40 -100 -40 -60 0 0 60 20 40 -80 40 -120 -20 -80 40 -80 40 0 40 -80 40 40 60 80 60 40 60 80 0 80 -20 80 60 60 -20 80 40 -20 40 -60 20 80 40 -60 0 -100 -20 -40 -20 -80 20 -140 -20 -140 20 -40 40 -140 60 140 40 240 60 80 0 -20 -60 220 20 -80 60 -140 40 -60 40 -100 40 -140 40 60 40 180 20 120 40 20 40 100 60 100 0 200 40 80 0 160 60 160 -20 60 -60 60 20 160 0 0 -20 140 -20 100 20 220 -40 200 0 60 -20 140 20 160 -40 100 0
;
-17180 6380 60 -20 80 0 80 -20 100 -20 -20 0 -80 -20 -60 20 -40 20 -100 0 -20 0 0 40
;
8740 4920 -80 -60 -80 -20 0 -100 -60 -40 -200 40 -80 -180 -40 -20 -200 -40 80 -180 -60 -20 0 -60 -60 0 -40 40 -160 20 -160 0 -40 -20 -140 40 -60 -20 -20 -40 -160 20 -60 0 -20 -60 -60 -20 -140 -60 -40 -80 -40 0 -20 60 -120 0 -20 80 -60 0 0 100 -120 80 -160 -20 -120 0 -100 80 -80 40 -160 60 0 20 -260 -60 0 -360 -60 -20 -60 80 -80 40 -100 -20 -40 -40 -20 20 20 40 0 40 -120 40 -60 80 -40 20 0 40 80 0 20 60 80 20 80 -20 20 100 -20 60 -100 0 -80 20 -120 -40 -80 -20 -60 20 0 40 -60 80 -60 0 -100 60 60 80 -20 20 80 100 100 -60 20 80 200 100 160 20 220 -80 120 -40 100 40 160 0 120 -40 40 20 140 0 20 40 -160 80 100 40 -20 40 80 20 -60 60 40 40 380 40 40 20 260 40 80 40 180 -20 40 -100 100 20 140 -40 -20 -60 100 20 240 80 -20 -20 120 -80 220 -260 60 60 140 -60 140 20 60 -20 40 -40 80 -20 40 -60 120 20 60 -60
;
5600 4140 0 360 260 60 0 -20 160 -60 80 -40 100 -80 120 0 160 20 120 -80 0 -100 60 0 20 -80 120 0 20 -60 40 0 40 80 140 60 60 20 20 0 -80 -60 80 -40 60 20 120 -60 -120 -60 -80 0 -40 0 -20 20 20 60 -120 -20 -40 -80 -40 -40 -80 0 -40 -40 80 -20 20 -80 -60 -100 -80 20 -40 0 0 60 -140 40 -100 40 -60 60 -120 60 -60 100 -20 20 -120 0 -40 20 0 80 -140 60 -80 -60 -80 -40 0 -40 -100 0
;
14100 -260 180 -60 180 -60 60 -60 60 -40 20 -60 160 -60 20 -60 -80 -20 20 -60 80 -60 80 -120 60 20 -20 -60 80 0 -20 -20 100 -40 -20 -40 -60 0 -20 20 -80 20 -100 0 -80 80 -60 40 -60 100 -120 40 -100 -40 -60 -20 20 -80 -80 -40 -60 20 -100 0 0 340 0 320
;
15260 -360 40 -40 20 -40 -40 -40 -20 60 -20 40 -40 40 -60 40 -80 20 40 40 40 -40 40 -20 40 -20 40 -40
;
15140 -580 -60 -20 -60 -40 -40 0 -100 40 -40 20 0 40 80 -20 60 0 20 60 20 0 0 -60 60 20 20 20 60 40 0 60 60 0 20 -20 0 -40 -40 -60 -60 -20 0 -20
;
15480 -540 20 -20 60 -60 40 -40 -20 -20 -20 -20 -40 40 -40 60 -20 80 0 20 20 -40
;
14100 -260 0 -320 0 -340 -80 100 -100 20 -40 -40 -120 0 40 80 60 20 -20 120 -40 80 -200 80 -80 20 -160 80 -20 -40 -40 -20 -20 40 0 40 -80 60 100 40 80 0 -20 20 -140 0 -40 60 -80 20 -40 40 120 40 60 20 160 -40 20 -40 20 -160 100 -60 80 100 120 60 100 0 80 -20 80 -40 100 -20
;
12500 -880 0 -20 0 -40 -60 -80 -80 -20 -20 20 20 40 40 60 100 40
;
13420 -680 0 60 0 40 20 40 40 -40 0 -40 -60 -60
;
11780 420 -40 -100 60 -100 -20 -40 120 -80 -120 -20 -40 -60 20 -100 -100 -60 0 -100 -40 -160 -20 40 -120 -60 -40 80 -60 0 -60 20 -120 -20 -20 40 -80 0 -80 0 -20 140 -40 20 -60 100 0 80 0 100 60 60 20 -60 80 -60 60 20 60 0 60 40 40 0 100 -20 80 20 60 140 40 40 20 120 120 0 80 -20
;
12940 -280 100 -20 40 -80 -80 40 -80 0 -60 0 -60 0 20 60 120 0
;
12680 -380 -60 20 -20 40 100 0 20 -20 -40 -40
;
12800 220 0 -60 60 0 0 -40 0 -100 -40 20 -20 -60 40 -60 -40 0 -40 60 -20 120 20 80 40 40
;
12300 80 100 20 100 60 20 -20 -80 -100 -80 -20 -80 20 -180 0 -80 -20 -20 -80 100 -80 40 40 200 40 -20 -40 -40 0 -40 -60 -80 -40 80 -120 -20 -40 100 -100 0 -80 -60 -20 -40 40 60 80 -100 -40 -40 20 20 40 -80 60 20 100 -60 -40 0 -100 0 -160 -60 0 -40 20 20 100 -20 100 -40 0 -20 60 40 60 20 80 40 160 20 40 80 80 80 -40 140 -20
;
12020 -1020 -120 60 100 20 40 -20 40 -40 0 -20 -60 0
;
12140 -860 60 20 100 40 -20 -60 -160 -40 -120 20 0 40 80 20 60 -40
;
11820 -840 60 20 40 -60 -120 -20 -80 0 -40 0 20 60 60 0 20 40 40 -40
;
10840 -640 20 -40 200 0 20 40 180 -60 40 -60 140 -20 140 -60 -120 -40 -120 40 -80 0 -100 0 -100 20 -120 40 -80 20 -40 -20 -180 40 -20 40 -80 20 60 100 120 -20 80 -40 40 0
;
10440 -100 20 -80 20 -60 80 0 60 -60 -40 -140 0 -140 -100 0 -100 80 -120 80 -40 60 -80 80 -40 80 -80 140 -100 80 -20 80 -40 80 -100 60 -40 100 -80 40 -100 120 -20 40 80 0 140 -20 100 -100 80 -60 40 -40 100 -120 100 0 80 -60 60 -80 80 -40 -40 -100 60 -20 40 0
;
-6860 -5260 40 -60 40 -60 140 -60 140 -20 -60 -60 -80 0 -60 40 -60 0 -100 0 0 220
;
-5760 -3020 -20 -80 -40 -100 0 -100 -20 -20 0 -80 0 -40 120 -80 -20 -80 60 -40 0 -60 -100 -120 -140 -60 -200 -20 -120 20 20 -60 -20 -80 20 -40 -60 -40 -100 -20 -100 40 -40 -20 20 -100 60 -40 60 40 40 -60 -100 -20 -80 -60 -20 -120 -20 -40 -100 0 -60 -60 -40 -80 100 -60 100 -20 -40 -100 -120 -40 -60 -120 -100 -40 -40 -60 40 -100 60 -60 -40 20 -80 0 -260 20 -40 60 0 80 -60 -20 -40 40 0 100 80 60 20 60 0 40 40 100 40 120 0 60 40 20 -20 40 -40 20 40 40 -60 40 -20 120 40 20 -20 120 40 100 20 80 60 40 -40 100 0 100 80 60 0 80 60 100 0 100 -20 20 -60 160 60 100 0 100 40 100 60 80 80 80 -40 20 20 40 0 160 100 60 40 100 -20 20 100 100 120 -20 60 -80 40 80 120 0 20 -20 180 -160 80 -20 120 -80 100 -40 20 -40 -100 -160 100 -20 120 -20 80 20 80 80 20 80 40 20 60 -60 0 -80 -80 -40 -80 -40 -100 -100 -140 -140
;
-6860 -5260 0 -220 100 0 60 0 -20 -60 -100 -20 -40 0 -60 20 -80 20 -100 20 -120 60 -100 40 -140 120 80 -20 140 -80 120 -20 60 40 40 60 80 40 80 0
;
-6960 -1760 40 -60 20 -80 60 -40 -40 -100 60 -100 40 -140 60 0 20 -20 -40 -100 -100 -60 0 -160 -20 -40 40 -20 -80 -80 -60 -80 -40 -100 0 -100 -60 -100 60 -160 20 -20 0 -100 -60 -100 0 -80 -80 -60 0 -100 40 -100 -60 -40 -20 -80 -40 -100 20 -120 -40 -20 20 -120 60 -40 -40 -40 40 -20 20 -40 -40 -20 0 -60 -40 -120 -40 -100 0 -40 -20 -60 -80 -60 0 -100 40 -40 60 20 0 -80 40 -60 260 -20 80 0 -80 0 -60 -40 -80 -20 -20 -100 -40 0 -120 20 -120 80 -120 60 -20 60 20 60 -40 60 -20 180 40 80 100 80 -140 40 100 80 20 160 120 -20 40 200 -60 20 -40 -120 -60 20 40 140 40 180 40 80 -40 100 0 100 40 0 60 160 80 160 40 160 -20 140 20 100 0 120 40 120 20 180 40 220 40 220 -20 160 -20 140 60 40 20 40
;
2940 -440 20 -100 -20 -60 20 -60 60 -40 60 -140 -40 20 -140 -20 -20 -20 -40 -60 20 -40 -20 -120 0 -100 20 -20 80 -40 20 20 0 -100 -60 0 -40 60 -40 40 -80 0 -20 60 -60 -40 -80 20 -40 40 -60 20 -40 0 -20 20 -20 0 -60 20 -60 -20 -40 0 -20 0 0 120 -40 20 0 60 20 60 -20 40 0 80 -120 0 0 20 -60 0 0 -20 -60 0 -20 -60 -20 -20 -60 20 -20 -20 -80 0 -40 40 -20 40 -20 60 -20 80 -300 0 -40 -20 -20 0 -40 0 -20 20 20 20 0 40 20 20 40 20 20 0 40 40 60 -20 0 -20 40 -20 60 60 60 60 20 20 0 80 40 100 40 60 80 40 0 40 0 40 20 20 0 60 0 100 20 60 40 40 0 80 20 60 40 60 40 20 80 -40 80 -20 60 -20 80 -20 40 60 0 20 40 -20 120 60 40 -40 40 20 0 20 40 0 80 0 60 0 40 0 60 -80 40 -20 20 20 60 0 60 20 20 -40 80 -60 0 -120 40 -20 -40 -40 -40 -20 -40 -60 -20 -40 0 -80 -20 -40 0 -80 -40 -20 0 -60 -20 -60 20 -40 20 -120
;
4160 -160 -60 80 0 360 80 120 40 20 60 0 80 80 140 0 280 300 60 80 60 60 0 60 0 100 0 40 20 0 60 20 40 0 60 40 40 0 0 -20 -20 -60 0 -60 -20 -40 -20 -100 -60 -120 -60 -120 -80 -140 -80 -120 -120 -140 -100 -80 -160 -100 -80 -80 -120 -120 -20 -40 -20 -20
;
3920 -460 -140 100 -20 60 -360 200 -20 120 40 40 40 60 40 80 -40 100 -20 60 -40 60 60 60 60 80 60 -20 0 -60 40 -40 60 0 140 -80 20 0 20 0 20 0 80 -20 20 40 100 40 40 -20 60 0 -80 -120 0 -360 60 -80 -80 -40 -20 -40 -40 -20 0 -60 -40 -40 -20 -80 -40 -20
;
2460 820 -80 40 -40 40 0 20 20 40 0 40 -60 80 -20 40 0 20 -20 20 -20 60 -20 40 -20 0 0 40 20 40 0 40 40 20 -20 40 20 60 40 60 80 0 0 400 0 40 120 0 0 200 400 0 380 0 400 0 40 -100 -20 -20 20 -100 20 -120 40 -20 60 -40 -40 -60 -80 -20 -40 -20 0 -80 -40 -140 0 -40 -20 -80 -40 -100 -60 -60 -40 -60 0 -40 -60 -40 -20 -100 0 -100 0 80 -20 0 0 60 0 40 -60 40 -20 60 20 80 -40 0 -20 -20 -60 0 40 -40 0 -60 -60 -40 -40 -80 -60 0 -80 40 -40 -20 0 -20 -60 -20 0 -20 -100 0 -20 20 -60 0 -40 -20 -40 20 -40 60 -20 20 -80 -20 -20 -40 -20 -80 -40 -20 -40 -20 80 -40
;
2380 1960 0 -400 -80 0 -40 -60 -20 -60 20 -40 -40 -20 0 -40 -20 -40 0 -40 20 0 20 -40 20 -60 20 -20 0 -20 -60 -20 -40 -40 -80 -120 -100 -40 -100 0 -20 0 20 -40 -60 -40 -40 -40 -120 -20 -40 20 -20 0 0 -40 -100 0 20 20 -20 80 -20 40 -40 20 -60 60 20 40 40 0 40 0 40 0 -40 80 0 80 -20 60 -40 60 20 60 -60 0 0 60 -40 40 40 120 120 100 20 140 20 200 40 40 -60 40 0 20 -40 40 -20 140 100 60 400 -200 400 -180
;
-7180 1980 20 -60 -20 -40 -20 -20 40 -20 -20 -40 -60 20 -40 0 -60 0 -60 -20 -40 40 0 20 100 0 80 -20 20 20 -40 60 0 20 -60 20 20 40 60 -20 80 0
;
-7180 1800 20 40 -40 20 20 20 20 40 -20 60 20 0 80 0 60 -20 20 0 20 -40 60 20 0 -40 40 0 40 -40 -20 -40 -60 20 -40 0 -40 0 -20 -20 -40 0 0 20 -40 -20 -40 -60 -20 20 -20 20
;
-7780 2700 80 -40 -20 -80 -20 20 0 60 -40 40
;
-7820 2520 40 0 20 -80 0 -60 -20 0 -20 40 -40 40 20 60
;
-6120 -5180 120 60 80 -40 60 60 80 -60 -20 -40 -140 -20 -40 40 -80 -40 -60 40
;
-4680 8260 340 60 360 0 120 40 360 0 800 0 620 -80 -180 -40 -400 -20 -540 0 60 -20 360 20 300 -40 180 20 100 -20 -120 -60 260 40 480 40 300 -20 60 -60 -400 -60 -60 -20 -320 -20 220 0 -100 -80 -100 -60 20 -120 120 -60 -160 0 -160 -40 180 -60 20 -80 -100 0 120 -100 -220 0 120 -40 -40 -40 -140 0 -140 0 120 -80 0 -40 -180 40 -60 -20 140 -40 120 -60 40 -80 -180 -20 -80 40 -120 60 40 -60 -120 -60 260 0 140 0 -260 -100 -280 -80 -280 -20 -120 0 -100 -40 -140 -120 -220 -60 -60 0 -140 -40 -140 -20 -80 -60 0 -60 -60 -80 -160 -80 40 -60 -40 -100 -60 -100 -140 0 -140 80 -200 0 -100 60 -80 100 -160 120 -60 60 0 100 -140 100 20 60 -60 40 100 120 160 40 40 40 20 80 -120 -40 -60 -20 -80 -20 -120 40 -20 60 40 60 100 0 200 -20 -180 60 -80 40 -100 -20 -80 20 100 100 -60 40 -80 60 -120 120 -120 20 0 60 -260 60 -220 0 -260 0 -260 -20 -100 40 -180 60 260 40 200 0 -420 20 -220 40 0 40 380 60 360 40 40 40 -260 40 80 40 360 60 140 20 -40 40 240 20 300 20 300 0 120 -40 260 60 240 -40 140 0 200 -40 -220 60 0 40
;
6900 -4860 60 -40 100 0 0 -20 -40 -60 -140 0 0 60 0 40 20 20
;
12500 -880 0 20 100 20 60 0 40 20 40 -20 -40 -20 -100 -60 -100 -20 0 40 0 20
;
1640 -2860 40 60 40 -40 20 -40 40 0 60 -20 60 0 80 60 0 360 40 -20 60 -80 -20 -60 20 -40 80 0 60 60 40 20 20 40 60 40 40 -20 40 -20 80 -20 60 40 20 20 20 60 40 0 40 40 40 60 80 80 140 80 40 -20 60 0 20 0 60 0 40 -140 40 -80 -20 -100 0 -40 -40 20 -40 -20 0 -20 -40 -40 0 -40 60 -40 60 0 20 40 80 0 -20 -60 -20 -100 -20 -40 -60 -40 -20 -20 -40 -60 -40 -40 -60 -80 -100 -100 -80 -60 -80 -40 -100 -40 -40 0 -20 -40 -60 20 -60 -20 -100 20 -60 -20 -40 20 -100 -40 -100 -20 -60 -40 -40 0 -40 40 -40 0 -40 40 0 -20 -20 40 0 60 -20 60 20 20 0 80 -60 80 -60 100 -60 120
;
2900 -2900 40 -20 -40 -60 -20 -20 -60 -20 0 -40 -40 0 -80 80 60 60 40 40 60 20 40 -40
;
-11720 3260 120 0 120 20 0 -20 140 -60 240 -60 200 0 80 0 0 40 160 0 40 -40 60 -40 60 -40 20 -40 40 -60 40 -40 80 -20 80 80 80 0 60 -40 60 -80 20 -40 60 -60 20 -80 40 -40 80 -40 60 -20 40 0 -40 -80 -20 -80 0 -120 0 -60 20 -60 20 -40 20 -80 60 -80 40 -40 40 -60 100 -20 40 -40 80 20 80 20 80 20 60 0 60 40 20 60 20 100 20 20 60 20 100 20 100 0 60 20 20 -20 0 -60 -60 -60 -20 -60 20 -20 -20 -40 -20 -80 -20 40 -20 0 -20 -20 -40 -60 -20 20 -20 0 0 -20 -80 0 -100 0 0 -60 -40 0 40 -20 20 -40 20 -20 20 0 0 -40 -140 0 -40 -80 20 -20 -20 -20 0 -20 -120 100 -40 40 -80 20 -60 0 -80 -40 -60 -20 -60 40 -80 20 -100 40 -60 20 -120 40 -80 40 -40 40 -40 0 -100 20 -60 60 -100 60 -40 60 -40 40 40 20 -20 20 40 20 0 40 -40 40 0 40 -40 60 -100 100 -100 80 -40 60 -80 40 -20 20 20 60 -60 20 -60 60 -20 60 -60 20 -60 40 -40 60 0 20 -60 80 -40 80 0 40 -60 40 -40 0 -60 20 -20 -40 20 -40 20 -80 20 -40 80 -80 20 -20 20 0 0 -40 20 0 20 -60 40 -20 20 -40 60 -60 40 -80 20 -60 20 -40 20 -60 40 0 40 -40 40 -40 0 -20 -40
-40 -20 0 -20 60 -80 60 -60 40 -60 40 0 60 -20 60 -40 40 -60 40 -20 -20 -20 40 -60 20 -60 60 40 0 40 40 0 40 -80 60 -60 40 -20 60 -40 60 -60 80 -40 100
;
-5760 -3020 60 0 100 -60 40 0 100 -60 80 -60 60 -80 -40 -40 20 -60 -40 -60 -120 -60 -60 20 -60 0 -100 40 -60 0 -60 40 0 80 20 20 0 100 40 100 20 80
;
-5340 -3380 -20 60 40 40 -60 80 -80 60 -100 60 -40 0 -100 60 -60 0 140 140 100 100 80 40 80 40 0 80 -60 60 -40 -20 20 60 20 60 0 60 -40 20 -40 -20 -40 0 -20 40 0 100 -20 20 -60 40 -40 -20 -120 20 20 120 -40 60 40 20 -20 60 40 40 20 80 -40 60 -40 40 -20 40 20 60 -200 0 -40 120 40 0 0 40 -20 20 -20 60 -40 40 -80 0 -40 20 -60 20 -40 40 -120 20 -100 80 0 80 0 20 0 80 -120 -20 -60 -40 -80 -40 -20 -20 -60 0 -80 0 -40 -20 -60 20 20 160 -100 -60 -80 0 -40 40 -60 20 20 40 -60 60 -40 80 20 20 0 40 60 40 0 60 20 20 20 60 100 60 80 20 20 20 100 0 40 260 0 40 -20 60 -40 40 0 80 60 20 20 -20 0 40 -60 0 0 80 200 -20 20 40 40 -20 20 -60 20 0 40 -40 80 0 20 20 80 40 40 0 20 60 60 20 0 20 -80 0 -20 80 0 60 -40 20 20 20 80 -20 80 -20 20 20 80 20 100 40 40 40 -20 20 60 0 20 -20 -20 -40 40 -20 20 -40 -20 -40 -20 -80 20 -60 20 -40 60 -40 40 -20 20 20 20 20 60 0 20 40 60 -20 20 0 60 0 0 20 0 20 0 40 40 -20 60 20 40 -20 60 -20 20 20 20 0 20 -40 40 20 40 40 40 60 60 100 20 0 40 -60 40 -160 60 -20 0 -80 -60 -80
20 -20 180 -20 0 -100 80 60 120 -40 160 -60 60 -60 -20 -40 120 20 200 -60 140 20 140 -100 140 -100 80 -40 80 0 40 -20 40 -140 0 -60 -40 -160 -40 -60 -140 -140 -60 -120 -80 -80 -20 0 -40 -80 20 -180 -40 -160 0 -60 -40 -40 -20 -140 -100 -140 -20 -100 -80 -40 -20 -60 -100 0 -160 -40 -80 -40 -100 -20 -120 -80 -80 -100 -20 -80 20 -60 -20 -100 -20 -40 -80 -60 -100 -180 -100 -80 -60 -40 -60 -100 -60 -60
;
-6960 -1100 80 0 60 0 20 20 80 40 60 40 120 20 0 -80 0 -20 0 -80 100 -80 120 -20 40 -40 60 -20 40 -20 80 0 40 -40 20 -60 20 -20 0 -40 -40 0 40 -120 200 0 -20 -60 20 -40 40 -40 40 -60 -20 -80 -40 -40 20 -60 -40 -20 0 40 -100 40 -80 0 -180 -20 -40 -100 0 -40 -40 -120 -20 20 -120 0 -40 -80 -60 80 -120 20 -100 -100 -60 0 -40 140 -60 100 40 100 -60 40 -20 80 -40 60 60 100 -40 100 20 20 -20 40 40 60 0 80 20 60 20 40 -100 160
;
-6980 -420 -100 0 -20 -20 -80 -20 -100 -60 -20 -60 -20 -20 0 -60 -60 -40 0 -40 -20 -20 40 -80 60 -60 -20 -40 60 -20 40 -40 80 0 100 60 -20 -160 60 -20 40 20 100 -160 -20 -40 -20 -60 0 -80 -40 -60 20 -40 -20 -20 40 -100 -60 -100 -20 -40 -60 -40 -100 60 0 40 -200 100 -180 120 -80 60 -40 80 20 20 -100 140 -80 180 -100 200 -40 40 -40 80 -80 60 -60 40 20 60 -40 80 40 80 60 60 20 -40 -20 -20 0 -40 40 0 40 0 40 -60 60 40 20 80 60 80 120 40 100 100 40 60 -20 80 20 20 80 -60 20 -40 60 -20 60 -120 60 0 60 20 40 -20 60 20 80 -60 -60 -100 20 0 60 -40
;
-6680 120 -20 0 -20 60 -40 20 -20 -40 -200 20 0 -80 60 0 0 -40 -20 20 -60 -20 0 -80 40 -40 20 -60 0 -40 -40 -260 -60 40 -20 0 60 100 -80 60 -60 -20 -40 20 -60 -20 -60 0 -60 120 -60 20 -20 40 -80 60 -20 -20 -40 20 -40 40 -40 -20 -80 20 -20 40 -20 0 -100 60 -20 20 40 20 0 40 20 40 40 0 40 80 40 40 -20 20 0 60 -20 100 20 20 0 80 -40 60 0 60 40 -20 20 40 -20 60 60 0 80 80 40 0 0 40 20 80 40 40 80 20 0 20 80 -20 80 60 40 20 40 40 40 0 20 -20 -20 -40 -60 -20 -20 -40 -40 -40 -40 -40 0 -60 -40 -60 60 -20 20 -40 20 -20 0 -40 0 -40 0 -20 20 0 20 -40 140 0 60 0 60 -80 40 0 80 0 60 0 20 -20 -20 -40 -20 -40 0 -60 20 -80 20 -20 0 -20 -40 -60 40 -20 20 -40 40 -100
;
-7740 860 20 -60 -20 -40 -40 20 0 -60 -40 40 -20 40 20 40 -20 0 -20 40 -60 20 -40 0 -20 -40 -40 -20 -20 -20 0 -20 40 -40 -20 -20 -20 -20 -40 0 -20 60 -20 -20 -40 20 -20 40 -40 0 -20 0 -40 0 0 -20 -20 20 0 20 20 20 0 20 0 20 -20 0 0 40 40 20 40 -40 0 -20 40 0 40 -20 40 0 40 40 60 20 40 20 60 0 0 -20 40 0 60 -20 20 -20 40 -40
;
-8260 960 -40 -20 0 -40 20 0 0 -20 0 -20 -20 -20 0 -20 -60 20 -20 20 20 20 0 20 -40 20 -40 20 -20 20 -20 40 -20 0 0 -20 -20 -20 -20 20 -20 20 -20 20 0 20 20 40 -40 0 20 20 20 20 60 -20 40 0 20 0 20 -20 40 0 20 20 20 -60 40 -40 40 -40
;
-8360 1100 -20 -20 -40 0 -20 20 -20 0 -40 0 -60 20 -20 -20 -20 40 -60 40 -20 40 -40 20 -40 60 20 0 40 0 20 20 0 60 20 0 20 0 40 20 20 -20 20 20 40 40 0 20 20 0 0 20 20 0 20 -20 20 0 20 20 20 0 40 0 20 20 20 0 0 -40 0 -20 -20 -40 -20 -40 0 -40 20 -40 0 -40 -20 0 -20 -60 20 -20 -20 -20 0 -20 20 -20
;
-8320 1500 -20 0 -20 -20 -40 0 -20 0 -20 -20 -20 0 -20 20 -20 0 0 -20 -20 0 0 -20 -40 -40 -20 -20 -20 20 -40 -20 -20 0 -20 0 0 -60 -20 -20 -40 0 0 20 -40 20 0 40 -20 20 -60 -20 0 20 -20 20 -20 20 -40 0 20 20 0 20 0 20 60 40 40 40 0 -20 20 20 40 0 20 0 40 0 60 0 20 0 20 20 40 0 20 -20 20 20 20 0 40 -20 20 0 40 -20 20 -20 40 -20 20 -20
;
-8940 1440 40 0 20 -20 20 -20 0 -20 60 20 20 -20 0 -40 -20 -20 -40 0 -40 0 -40 20 -60 20 -20 20 20 40 20 0 0 20 20 0
;
-9220 1460 0 20 20 20 -20 20 40 80 140 0 0 40 -20 0 -20 20 -20 40 -40 20 40 0 0 60 100 0 80 0 0 -80 0 -120 20 0 40 0 40 0 -40 -40 -60 -40 0 -20 0 -20 -20 -20 -20 0 0 -20 -20 0 -20 -40 -60 20 -60 0 -40 20 -60 40
;
-8920 1780 0 20 20 0 20 -20 40 60 20 20 0 -20 0 -40 0 -40 0 -20 -20 -20 20 -20 -20 -40 -20 -40 -20 0 -20 -40 -20 0 0 120 0 80
;
-6080 520 20 -20 -40 -40 -100 -40 -80 -20 -20 -20 -80 20 -80 20 -20 -20 40 -20 0 -60 20 -80 80 0 0 -20 -60 -20 -20 -60 -40 0 -80 -40 -20 -20 -80 0 -40 40 -40 100 -20 40 -40 20 40 60 0 20 -20 20 -20 80 0 60 20 40 20 40 -20 20 -60 0 -80 0 -40 0 -60 80 -60 0 -140 0 -20 40 -20 0 0 20 0 40 0 40 -20 20 -20 40 -60 20 40 60 0 60 40 40 40 40 20 40 60 20 0 -20 -60 -20 40 -40 0 -60 -40 -60 40 -80 40 20 20 60 -40 40 0 80 120 40 0 40 20 40 40 -80 80 0 60 -60 0 -20 100 0 100 0 60 -40 80 -20 40 40 0 20 140 20 120 0 -100 -40 40 -40 80 -20 80 -40 20 -80 40 0 40 -20 -80 -60 0 -40 40 -40 -40 -20 -60 -20 0 -40 -20 -20 60 -80
;
-5660 180 -20 0 -60 20 -20 -40 -60 0 -20 -20 -20 -20 -40 20 -60 40 -20 40 -20 60 20 80 20 40 -20 40 -40 20 20 40 -20 20 -60 0 -60 80 20 20 0 40 60 20 40 20 -40 40 0 40 80 60 80 -40 60 -60 0 -60 40 0 40 -40 40 -40 -20 -100 -60 -20 20 -20 -20 -60 40 -60 40 0 0 -60 60 -100
;
-5460 240 -40 20 -60 -20 -40 20 0 -40 0 -20 0 -20 -60 0 -60 100 0 60 -40 0 -40 60 20 60 -20 20 60 20 20 100 120 -20 20 20 80 0 100 -20 -40 -100 0 -60 40 -60 -20 -40 0 -40 -40 -40
;
-7540 -20 20 -80 -40 -60 -100 -100 -120 -40 -60 -80 -20 -80 -60 -40 -40 60 -40 0 -40 0 0 40 20 20 -20 40 60 80 -20 40 -40 -40 -60 40 20 20 -20 100 40 0 20 80 40 60 0 40 40 20 80 40 100 -60 20 0 20 -40 80 -20 40 20 40 -40 40 -20
;
-6620 1860 40 -20 20 -20 -20 -20 -80 0 -60 0 0 40 20 20 80 0
;
-7760 1840 80 0 40 -20 20 -40 -80 0 -20 0 -60 0 -60 40 20 20 40 20 20 -20
;
-8220 2320 80 0 80 0 100 -40 40 -40 80 20 40 -40 80 -60 60 -40 40 0 60 -20 0 -20 60 -20 80 -40 0 -20 -80 0 -60 -20 -80 20 -140 -20 80 60 -40 20 -80 20 -20 20 -40 60 -40 0 -100 20 -40 20 -120 20 -40 20 40 20 -100 0 -60 -40 -60 0 0 -20 -60 -20 -40 0 60 40 20 40 40 20 60 20 60 0 40 20
;
3120 -2220 -60 0 -20 0 -60 0 -40 20 -60 40 -80 20 -20 60 0 40 -60 0 -100 120 -40 40 -20 20 -40 80 120 0 40 -20 20 0 60 80 80 80 40 0 20 40 60 40 60 0 20 -20 80 0 40 -20 20 -40 60 0 40 -40 0 -120 -20 -60 0 -80 20 -40 -20 -60 -40 -80 -100 -100
;
2940 -2200 -140 -80 -80 -80 -40 -60 -40 -40 -40 0 -20 -60 -20 -20 -60 -40 -80 20 -40 20 -40 20 -60 -40 -20 -40 -40 -20 -60 -60 -80 0 -20 40 20 60 -60 80 -40 20 0 300 100 0 20 360 60 0 160 40 40 -40 60 40 40 0 40 20 20 -20 40 -80 20 -20 40 -40 100 -120 60 0 0 -40 20 -60 80 -20 60 -40
;
1980 -2480 0 -360 -80 -60 -60 0 -60 20 -40 0 -20 40 -40 40 -40 -60 -80 80 -40 80 -20 80 -20 80 -40 160 0 120 -20 40 -40 60 -40 80 -60 120 -20 60 -80 100 0 60 40 20 60 20 60 0 60 -40 20 0 400 0 80 -40 240 -20 180 40 80 40 60 -20 40 -20 -40 -20 -40 0 -60 -40 -40 40 -160 -40 -60 0 -20 -360 -100 0 0 -300
;
-1680 1360 -40 80 -40 40 40 20 40 60 40 60 20 20 60 0 40 20 60 0 60 -20 60 -40 60 -60 60 -80 0 -60 20 -60 40 -20 20 -40 -20 -40 -60 0 -20 0 -80 20 -40 0 -200 0 -20 0 -40 0 -40 -20 -20 80 80 0 40 0 40 40 40 -40 60 0 40 40 -20 20 -40 -20 -20 0 -40 20 -40 0 -20 -20 -120 0
;
-1160 1240 20 40 -20 40 -40 20 -20 60 0 60 40 20 20 60 20 0 80 -20 60 20 20 -20 20 20 400 20 20 60 0 20 -60 420 -40 440 140 0 340 -220 340 -220 20 -40 60 -40 60 -20 0 -60 100 20 0 -240 -40 -60 -20 -60 -80 -20 -140 0 -40 -40 -60 0 -60 0 -40 20 -40 -20 -100 -40 -20 -40 -80 -40 -20 -20 -40 -20 -40 0 -20 -20 -20 -60 -80 -80 0 -40 -20 -40 0 -60 -40 -20 -20 -20 -20 60 -20 -20 -20 0 -20 -20 -80 0 -40 0 -40 20 20 40 -20 20 -20 -20 0 40 20 20 -40 40 -20 20 -20 40 -20 0 -20 -20 -20 -20 -40 -20 -40 20 -20 20 -20 0 -20 -20 -20 0 -20 40
;
-1700 2100 20 40 380 0 -20 140 40 40 80 20 0 260 340 -20 0 160 360 -240 -140 0 40 -440 60 -420 0 -20 -20 -60 -400 -20 -20 -20 -20 20 -60 -20 -80 20 -20 0 -20 -60 -40 -20 -60 80 -60 60 -60 40 -60 20 -60 0 -40 -20 -60 0 -20 -20 -20 40 40 60 0 100 0 80 -20 60 20 40 -40 60 -40 40
;
260 620 -80 0 -20 60 0 240 -20 20 0 40 -40 40 -20 20 0 60 40 20 20 40 60 0 20 40 20 20 40 0 80 -60 0 -20 20 -60 -20 -40 20 -40 -60 -60 -20 -20 -20 -60 0 -80 -20 -160
;
1480 2280 20 -140 40 -40 0 -20 60 -40 -40 -40 -20 -200 -20 -140 -120 -100 -40 -120 40 -40 0 -60 60 0 -20 -60 -20 0 0 -40 -20 0 -60 120 -40 0 -60 -60 -80 40 -60 0 -20 -20 -60 0 -60 -40 -60 0 -120 60 -40 -40 -60 20 -40 20 -100 40 -100 0 -20 -20 -20 -60 -40 -40 0 -100 -80 60 -40 0 -20 -20 0 60 -120 20 0 60 -60 60 -20 40 20 60 60 0 40 40 140 0 80 20 20 60 40 60 0 240 140 40 300 200 340 180 160 -40 60 -60 60 40
;
260 620 20 160 0 80 20 60 20 20 60 60 -20 40 20 40 -20 60 0 20 0 100 40 40 20 60 20 20 100 0 100 -40 40 -20 60 -20 40 40 120 -60 60 0 60 40 60 0 20 20 60 0 80 -40 60 60 40 0 60 -120 20 0 40 -40 -20 0 0 -40 -80 -80 -20 -60 -20 -60 -20 -20 -20 -60 -60 -40 -20 -60 -20 -40 0 -40 -80 -40 -60 40 -20 0 -60 -60 -40 0 -40 -100 -20 -60 -120 -40 -40 0 -40 -20 -80 0 -40 60 -40 80 -60 60 -80 0 -100 0
;
1440 1280 40 -60 20 -60 0 -80 40 -80 -40 0 -40 0 -40 0 -20 -40 60 -60 40 -20 20 -40 20 -80 -20 -20 -40 -100 -20 -20 -20 -80 20 -40 -20 -20 60 -60 0 -40 40 -40 40 -40 20 -40 0 -40 0 -40 -80 20 -80 20 -140 0 0 20 -60 -20 -60 20 -60 -20 -160 0 20 80 -40 80 -40 20 -20 40 -40 0 20 40 20 60 40 100 40 0 60 60 20 0 60 -40 80 40 0 40 20 40 20 60 60 40 20 60 20 20 20 60 20 60 80 80 0 40 20 0 -40 40 0 40 20 0
;
80 1100 0 -60 20 -20 40 -40 0 -40 20 -20 0 -240 20 -60 -80 -20 -20 20 -20 80 -20 40 40 100 -40 20 0 80 0 80 -40 60 0 20 80 0
;
0 1100 0 -20 40 -60 0 -80 0 -80 40 -20 -40 -100 20 -40 20 -80 20 -20 -160 -60 -40 -40 -100 -20 -80 20 0 40 -40 80 20 120 40 80 -20 140 -20 80 0 60 180 0 40 0 40 0 40 0
;
-800 1020 40 0 80 0 20 20 20 0 20 20 20 -60 20 20 40 20 40 -20 20 -40 40 -20 40 20 40 20 80 -40 20 -140 -40 -80 -20 -120 40 -80 0 -40 -60 0 -60 20 -60 0 -120 -20 -80 -20 -100 -40 -20 0 20 80 0 20 0 40 -40 40 -40 0 -20 20 20 60 0 40 0 20 20 0 0 60 0 20 40 20 -20 80 -40 40 20 40 20 0
;
-1360 1260 40 0 80 -20 20 0 60 0 20 -40 20 0 20 20 20 0 20 -20 40 -20 40 20 20 20 20 20 20 0 20 -40 20 -20 40 -40 -20 -20 0 -40 20 20 20 -20 -20 -40 40 -20 -20 0 -20 -40 40 -40 20 -80 -40 -20 0 -20 0 -60 -20 0 -40 20 -20 -40 -20 0 -20 20 0 40 -40 60 -20 -20 -20 0 -40 0 20 40 -20 20 0 20 -20 40 -40 40 -80 0 -20 -20 -20 0 -20 -20 -20 -20 -40 -40 -40 40 -40 40 -40 20 -20 20 0 40 -20 20 -40 20 60 60 20 0 20 0 20 0 20 20 0 40 20 40
;
-1660 1240 40 20 40 0 20 0 200 0 -20 -40 0 -40 -20 -20 -20 0 -20 0 -20 0 -60 -60 -40 40 -40 20 -40 20 0 20 -20 20 0 20
;
-840 760 0 -20 0 -40 -20 -60 20 -20 40 0 40 -40 0 -40 0 -20 -20 -80 -20 0 -100 40 -100 80 -80 60 -60 60 20 40 0 20 60 60 40 40 20 0 20 20 40 -60 0 -40 20 -20 20 0 20 40 40 -20
;
-1320 900 40 40 20 20 20 20 20 0 20 20 80 0 40 -40 20 -40 0 -20 20 -20 -20 -40 40 0 -40 -40 -60 -60 0 -20 -20 -40 -40 0 -60 40 -60 60 -20 40 0 80
;
-540 1040 0 60 20 40 0 40 80 80 20 60 20 20 40 0 40 20 20 20 80 40 20 40 100 40 40 20 40 -20 60 0 -20 -60 20 -40 60 -60 0 -60 120 -20 0 -60 -20 -40 -60 0 -20 -40 -40 -20 -80 0 -40 0 -40 0 -40 0 -180 0 0 -60 20 -80 -80 40 -40 -20 -40 -20 -40 20 -20 40 -40 20
;
2740 520 -40 0 -60 0 -80 0 -40 0 0 -20 -40 -20 -40 40 -120 -60 -40 20 0 -20 -40 -60 -80 20 -60 20 -80 20 -80 40 -40 -20 -40 -60 -20 -60 -60 0 -60 20 -60 -60 -60 -100 0 40 -20 40 -40 40 -40 40 0 40 -60 60 20 20 -20 40 20 80 20 20 40 100 100 0 0 40 20 0 40 -20 120 20 40 40 60 40 -20 40 20 0 100 0 100 40 80 120 40 40 60 20 20 -40 60 -80 0 -40 -20 -40 0 -20 40 -40 80 -40 60 -40 0 -20 60 -60 40 -40 20 -60 80 -40 20 -40
;
1840 360 0 -80 -40 -40 -20 -60 0 -100 0 -60 -20 -20 0 -40 0 -40 -80 -40 -40 -60 -40 -100 0 -80 -20 -20 -60 -60 -60 -60 -40 20 0 20 -60 20 -40 -40 -20 0 -40 40 -20 -20 -40 -40 -100 100 80 60 -40 60 40 20 60 20 20 40 60 -40 80 0 20 40 20 60 0 80 -60 60 40 120 -20 20 -80 0 -20 40 0 40 140 0 80 -20 80 -20 0 40 60 100 60 60 60 -20 60 0
;
1120 220 60 20 60 -20 60 20 0 -20 0 -40 20 -40 80 0 20 -20 -40 -120 60 -60 0 -80 -20 -60 -20 -40 -80 0 -60 40 -20 -40 -60 -20 -40 -20 40 -60 -80 -60 -100 100 -60 80 -60 100 0 40 20 40 20 60 20 80 40 0 140 0 0 120
;
960 220 160 0 0 -120 -140 0 -40 0 0 20 20 100
;
3080 -840 40 -20 40 -20 60 -20 60 -20 40 -40 20 -100 0 -20 -20 -80 20 -80 -40 -40 -40 -100 60 -20 -300 -80 0 -80 -60 0 -60 -40 -20 -40 -40 0 -80 -80 -60 -80 -20 0 -40 20 -120 0 -20 20 -40 20 -60 20 -80 -40 -60 80 -80 80 20 320 200 -20 0 40 0 40 0 40 0 60 0 20 20 0 20 -20 40 0 60 -20 40 -40 80 -20 60 40 20 -60 80 0 40 -40 40 -60 60 0 0 100 -20 -20 -80 40 -20 20 0 100 20 120 -20 40 40 60 20 20 140 20 40 -20
;
3280 -920 100 -20 20 -20 20 -60 40 -140 -40 -60 40 -140 40 0 20 -20 40 -80 20 -120 -40 -40 -40 -60 -60 60 0 80 20 40 -20 40 -40 20 -20 0 -60 40 -60 20 40 100 40 40 -20 80 20 80 0 20 -20 100 -40 40
;
3460 -1160 80 20 120 -40 20 20 60 0 40 40 60 0 120 40 80 40 0 -40 0 -100 20 -80 0 -160 20 -40 -40 -80 -40 -80 -60 -60 -80 -40 -120 -40 -120 -100 -40 -20 -60 -80 -40 -20 0 -60 40 -80 20 -60 0 -40 20 20 0 -100 -20 -60 20 -20 -20 -40 -40 -20 -80 -40 -120 -60 -40 -40 0 -40 40 0 -20 -60 -80 0 0 60 -20 40 0 40 20 100 -40 80 -40 140 100 100 40 80 20 60 -20 40 0 80 20 60 0 120 -40 40 -60 0 -20 40 -40 20 -80 0 -20 20 0 80 300 80 60 -40 20 0 40 -20 20 -40 -20 -40 0 -80 60 -60 40 60 40 40 -20 120 -40 80 -20 20 -40 0 -40 140 40 60
;
3200 -2680 -20 -40 -60 0 -60 40 0 40 40 40 0 20 40 20 40 -20 20 -40 0 -60
;
1300 -480 -40 -20 -20 -20 0 -40 -20 -20 -20 80 40 40 20 20 40 -40
;
1240 -600 40 0 20 0 40 20 300 0 20 -80 20 -60 20 -40 40 -40 80 0 20 20 60 -20 20 20 20 60 60 0 0 20 60 0 0 -20 120 0 0 -80 20 -40 -20 -60 0 -60 40 -20 0 -120 20 0 40 0 60 20 60 -20 0 -20 0 -60 0 -40 0 -40 0 -40 -200 20 -20 -320 80 -80 60 -80 -180 -40 -240 20 -80 40 -400 0 -20 0 -60 40 -60 0 -60 -20 -40 -20 -20 80 20 80 40 100 0 40 40 80 20 40 60 80 20 40 20 80 -20 40 -20 40 -20 60 -40 60 20 20 20 40 -20 100 -20 60 -60 80 20 20
;
3040 -240 20 -40 20 -20 0 -40 -20 -20 -40 -40 -40 -40 -40 0 -20 120 -20 40 60 -20 40 60 40 0
;
3580 3280 -20 -40 -40 20 -20 -80 20 0 -20 -20 0 -20 40 0 0 -40 -40 -140 -20 20 -60 140 40 40 -20 0 40 40 20 80 0 20 20 0 20 0 20 20 20 0 0 -40 -20 0 20 0
;
3580 3320 -20 0 -20 -20 -20 0 20 100 60 60 40 0 20 -40 -60 -40 -20 -60
;
4960 -1240 20 -40 20 -80 20 -120 20 -40 0 -60 -20 -20 -40 60 -20 -40 20 -60 0 -40 -40 -40 0 -80 -40 -120 -40 -120 -60 -200 -40 -140 -60 -120 -80 -20 -80 -40 -60 20 -80 40 -20 60 -20 80 -20 80 -20 80 20 60 40 20 0 40 60 80 0 60 -20 40 -20 60 0 100 40 60 0 60 60 0 60 20 20 20 60 0 40 60 100 60 20 60 -20 40 40 -20 60 80 0 60 40 40 40 -40
;
3540 3140 -40 0 0 20 20 20 -20 0 20 80 40 -20 0 -60 -20 -40
;
-1680 1360 120 0 20 20 40 0 40 -20 20 0 40 20 20 -20 -40 -40 -60 0 -40 40 -40 -40 -40 0 -80 0 0 40
;
3560 3240 20 40 100 -40 200 100 40 -120 -20 -20 -200 -40 100 -100 -40 -20 0 -40 -80 -20 -20 -20 -60 -40 -100 20 0 20 40 140 0 40 20 40 0 60
;
5160 2420 20 0 0 -20 80 20 80 0 60 0 60 60 80 60 60 60 20 -20 20 -80 -60 0 0 -80 20 0 -40 -20 0 -40 -40 -40 0 -40 -20 -40 -300 60 -40 100 0 20
;
5080 2480 0 60 20 60 20 20 40 -40 0 -60 -20 -60 -20 0 -40 20
;
4800 3000 20 -40 -20 -20 40 -80 -60 0 -40 40 -80 0 80 100 60 0
;
3920 3220 -40 120 220 100 40 120 -20 80 60 20 60 60 40 20 120 -20 20 -20 60 20 60 -120 60 -40 20 -60 -60 -20 -20 -80 80 -100 120 -60 40 -60 -20 -80 40 0 0 -60 60 -40 -60 0 -60 0 -80 -100 -180 20 -300 200 -140 60 -120 40
;
5520 2280 0 40 40 40 0 40 40 20 -20 0 0 80 60 0 40 -80 60 -40 80 0 60 -20 40 -60 20 -40 40 0 0 -20 -40 -60 -20 -40 -40 -20 -40 -80 -40 0 -20 -20 -20 -40 20 -80 -20 0 -40 0 -60 -40 0 -60 -40 -20 -60 0 -40 -20 0 -40 -40 -20 -60 0 -60 -20 -40 -20 -40 80 -80 160 300 100 60 200 -40 80
;
16680 -1560 -20 20 0 80 60 -40 0 -80 -20 20 -20 0
;
10260 1220 -20 120 60 80 120 20 100 -20 80 -40 40 80 100 -40 20 -60 -20 -120 -160 -80 40 -60 -100 -20 -80 -40 -100 20 -40 60 -40 100
;
10520 1420 -100 20 -120 -20 -60 -80 20 -120 -100 40 -80 0 20 80 -100 0 0 -100 -60 -160 -20 -80 0 -80 60 0 40 -100 20 -80 60 -60 60 0 60 -60 -40 -40 -60 -20 -20 60 -80 40 -20 -20 -40 40 0 60 -60 60 -40 40 -20 -60 -20 60 0 60 40 100 40 100 60 80 -40 100 0 40 -20 60 -60 80 -20 60 40 20 40 80 -60 60 -60 80 -40 80 40 20 40 120 80 0 60 40 60 20 40 -20 0 -60 60 -20 -20 -100 0 -80 120 60 20 -20 60 0 20 40 80 -20 80 -80 0 -100 80 -80 0 -80 -40 -60
;
10740 1420 -100 40 -40 -80 -80 40 40 60 0 80 -80 80 0 100 -80 80 -80 20 -20 -40 -60 0 -20 20 -120 -60 0 80 20 100 -60 20 0 60 -40 20 20 40 80 60 0 -20 60 0 -20 120 60 0 60 -80 40 -80 120 0 40 -100 -60 -20 -40 -40 120 -60 100 -120 60 -80 80 -60 20 -80 -20 -100
;
10020 2040 -60 -20 -60 -40 -80 0 -40 -120 -40 -20 40 -80 60 -80 60 -60 -40 -80 -40 -20 20 -60 60 -80 20 -60 0 -40 40 -100 -60 -80 -40 -100 -20 60 40 80 -40 60 20 120 -40 40 -40 120 -20 140 -40 80 -60 -60 -120 -60 -60 0 -60 20 40 120 -20 100 -80 120 0 40 -60 0 -60 80 0 80 20 0 0 60 60 20 -20 60 20 20 20 100 80 -20 40 80 0 60 60 80 0 60 120 60 80 -20 -20 60 40 20 0 40 60 20 20 -60 40 -20 20 -80 -20 -80 -80 -100 -20 -120 100 20 20 -80 80 -20 -40 -80 80 -40 40 -20 80 20 0 -40 -80 -60 -20 -40
;
10440 1040 80 40 100 20 -40 60 160 80 20 120 -20 60 20 100 -20 80 -80 60 -60 80 -100 120 -120 60 40 40 60 20 -40 100 -120 0 -40 80 -60 80 60 40 80 0 80 0 100 60 40 -40 100 -20 -20 -60 40 -40 100 -20 -120 -100 -100 -80 -20 -80 80 -100 100 -140 80 -60 60 -80 60 -180 -20 -180 -80 -60 -120 -60 -80 -80 -120 -100 -40 60 20 80 -60 40
;
13060 4240 20 -20 -40 0 -40 -20 -40 -40 20 -80 -60 -20 -20 -20 -40 -20 -60 -20 -40 -20 0 -40 -20 -20 40 -20 60 -40 -20 -20 -40 0 -80 -20 -40 -40 -40 0 -60 20 0 -20 -40 -20 0 20 -20 20 -20 20 20 40 20 0 0 20 20 60 0 20 -60 0 -60 40 80 60 120 60 60 60 60 -20 80 -20 -20 60 160 40 40 60 60 -60
;
12620 3780 40 0 40 40 80 20 40 0 20 20 80 -120 20 -60 0 -120 -40 -60 -80 -20 -80 -40 -100 0 0 60 20 60 -40 120 60 0 -60 100
;
8780 4920 100 20 200 100 140 40 100 -40 100 0 60 -40 100 0 140 -20 100 60 -40 60 100 100 120 -40 80 0 120 -40 20 -60 140 -60 100 20 120 20 100 -20 100 -40 60 -60 100 0 120 0 100 20 120 20 160 60 60 0 40 -40 120 0 -40 -60 -80 -100 40 -40 60 0 80 -20 80 40 80 -20 100 -80 -20 -40 -80 20 -140 -20 -60 -20 -80 -60 -160 -40 -100 -60 -100 20 -60 20 -40 -80 20 -40 20 -20 -60 -40 -80 -60 -120 -20 -140 -20 -160 -20 -120 -60 -40 40 -120 0 -160 60 -100 0 -120 0 -220 20 -100 0 -60 60 -40 80 -80 20 -120 60 -120 20 -120 0 -40 60 40 100 -80 80 -140 40 -80 60 -20 60
;
9740 2820 0 -40 -40 -20 20 -60 -80 20 -120 -60 0 -60 -60 -80 0 -60 -40 -80 -80 20 -20 -100 -20 -20 20 -60 -60 -20 -40 160 -40 0 0 -60 -60 60 20 40 60 20 40 80 -60 20 -100 0 -80 0 -20 80 -40 0 -80 40 -40 -60 80 -60 -60 -40 -40 -20 60 -40 0 -60 20 -80 20 -80 -20 -40 -60 20 -120 -40 0 -60 -60 -60 -140 -80 -100 -100 -80 -80 -100 -60 0 -40 -60 -20 -80 -40 -40 -20 -40 -60 20 -140 0 -80 -40 -100 0 -160 -40 0 -60 -80 40 -40 -100 -20 -20 -80 -40 -20 -100 100 -40 120 -40 120 -40 40 -60 100 -20 120 -20 60 -80 140 -40 200 -40 120 0 120 -20 100 -140 -60 -80 0 -120 120 40 40 -20 40 -120 80 60 80 220 0 -20 80 -60 60 0 60 -60 60 100 100 120 0 100 100 60 100 100 100 0 60 80 60 -80 60 -20 60 -40 100 40 40 160 -20 100 0 100 80 120 -100 -20 -80 40 -60 0 -60 -80 20 40 -100 100 -80 140 -60 -80 -40 -40 -100 100 -40 100 -40 140 -60 120 -20 60 -40 80 -20 120 -20 80 0 20 40 -20 60 20 40 60 20 0 -80 0 -20 100 -20 60 0 80 0 80 0 20 60 -60 40 100 0 80 80 120 60 80 -20 80 40 40 -60 -40 -40 120 -20
;
9260 2200 0 -60 -20 0 0 -80 -40 60 0 60 -20 40 -40 60 -100 0 20 -40 -40 -60 -40 20 0 -20 -40 20 -40 0 -20 80 -20 80 0 60 -60 40 40 20 60 40 -80 60 40 60 80 -40 40 0 20 -80 80 0 100 0 60 -20 -40 -80 -60 -20 -20 -40 60 -60 0 60 40 0 40 -160
;
9160 2780 60 -40 -20 -60 -80 0 -80 0 -60 0 -100 20 0 20 60 80 60 20 80 -20 40 0 40 -20
;
8820 2780 -20 -40 20 -60 -20 -40 -80 0 -120 20 -80 20 -60 40 -120 20 -140 60 -100 40 -100 40 40 100 80 40 40 20 80 -20 100 -80 60 0 20 -60 80 -20 80 -40 120 -20 120 -20
;
7780 3540 -100 -80 -100 0 -160 20 -40 -40 40 -100 20 -60 80 -60 -80 -60 0 -60 -100 -100 -60 -100 -100 -100 -120 0 -100 -100 60 -60 0 -60 60 -60 20 -80 -220 0 -60 -80 -80 40 -20 60 -80 80 -180 -20 -160 0 -160 -20 40 120 160 60 -20 40 -40 20 0 80 -100 40 -40 80 -60 40 180 -40 100 0 60 0 20 20 60 -20 140 40 0 100 60 60 60 0 20 20 80 20 40 -20 40 40 -20 60 40 60 80 20 -40 60 80 0 40 40 0 40 40 40 -20 40 -20 40 60 60 120 20 100 0 60 20 60 20 60 -60 40 -80 160 -40
;
6660 3740 40 0 80 -20 40 -20 60 40 40 -20 40 40 60 0 0 20 20 40 40 20 60 -20 -20 -20 40 0 -20 -100 40 -20 40 20 40 0 60 40 80 0 100 0 20 -20 -60 -20 -60 -20 -100 0 -120 -20 -60 -60 20 -40 20 -40 -40 -40 0 -40 -40 -40 -80 0 40 -60 -80 -20 -40 -60 20 -60 -40 -40 -40 20 -80 -20 -20 -20 -60 0 -60 -60 0 -100 -140 -40 -60 20 -20 -20 -60 0 -100 0 -180 40 100 100 -20 60 -60 20 -20 60 -20 80 40 60 -40 0 20 80 40 120 100 -40 80 20 20 40 80 20 60 40 20 80 80 20 20 20 40 -20 40 0
;
6780 3720 60 100 -20 80 -80 20 40 40 80 0 40 40 40 80 120 20 -20 -60 20 -20 40 0 -40 -20 -100 20 -20 -60 120 0 120 -40 180 20 40 -80 20 0 60 -20 0 -40 20 -60 -100 0 -80 0 -60 -40 -40 0 -40 -20 -40 20 20 100 -40 0 20 20 -60 20 -40 -20 -20 -40 0 -20 -60 0 -40 -40 -40 20 -60 -40 -40 20
;
7100 4220 20 60 60 0 160 -20 20 40 60 20 140 -40 40 20 160 0 160 -20 40 -40 60 0 0 -20 -160 -60 -40 -40 -120 -20 -40 -60 -120 20 -60 -20 -100 -60 20 -20 -40 -20 -180 -20 -120 40 -120 0 20 60 100 -20 40 20 80 0 120 60 -120 60 -60 -20 -80 40 80 60 -20 0
;
5260 4180 40 40 100 20 80 -40 60 -80 60 20 100 0 0 40 80 40 80 60 140 -60 0 -80 40 -20 120 0 20 -20 60 -100 120 -60 60 -60 100 -40 140 -40 0 -60 -40 0 -40 20 -20 -20 -80 -20 -20 -80 -60 -40 -80 -20 -20 -40 -80 -20 -100 40 0 80 -80 20 -120 80 -80 20 -100 40 -80 20 -40 -20 -60 0 -80 -60 -80 -20 -20 80 0 100 -60 20 20 80 -80 0 40 80 80 -20 100 40 -80 60 -20 60 -80 -40 -20 -60 -20 60
;
4860 3000 -60 40 0 60 -40 0 20 80 -40 60 -120 60 -80 100 20 80 60 20 -20 60 -60 40 -60 120 -60 80 20 20 -20 120 60 40 20 -40 40 -60 80 0 40 0 100 80 40 0 40 -40 -40 -40 60 -60 20 20 40 -80 100 -20 60 -60 140 0 160 20 20 20 80 20 80 60 60 0 40 20 80 -20 100 -40 80 -20 120 -80 80 -20 0 -80 -40 -120 -20 -80 40 0 -40 -60 20 -80 20 -60 60 -20 20 -60 -100 -100 60 -40 40 -80 100 -40 0 -80 40 -20 20 -40 -160 -60 -40 -120 -180 40 -100 20 -120 20 -40 120 -60 20 -60 -20 -100 -60 -140 40 -100 80 -80 20 -80 100 -60 140 -60 -20 -60 40 -40 -40
;
3580 3280 -20 0 20 0 0 40 20 60 60 40 -20 40 -40 0 0 80 20 40 20 20 20 20 20 60 20 -20 120 40 40 -20 100 0 100 20 60 0 120 20 -60 -60 -60 -20 20 -80 -40 -120 -220 -100 -200 -100 -100 40
;
4660 3880 -40 0 -40 60 -60 0 -20 40 -20 0 -40 20 -80 20 20 60 -20 20 140 20 20 -20 40 -20 -20 -20 40 -40 -20 -40 40 -20 40 -20 20 -60
;
16580 -2100 80 -60 60 -60 -40 -20 -60 20 -80 60 -60 40 -60 80 -20 20 40 0 60 -20 40 -40 40 -20
;
16220 -1040 20 -40 -60 0 -40 60 60 -20 20 0
;
16160 -960 0 -20 -80 80 -20 60 40 0 20 -80 40 -40
;
16080 -980 -40 0 -60 0 -20 20 20 40 60 -20 20 -20 20 -20
;
15960 -800 20 -40 20 -20 -80 40 -60 40 -40 40 20 0 40 -20 80 -40
;
15720 -700 40 -40 -20 0 -40 20 -60 40 20 20 60 -40
;
17680 -4000 -20 -60 -60 -60 -80 -40 -20 20 -40 20 60 80 -40 40 -100 40 0 40 80 40 20 80 -20 60 -40 60 20 20 -60 40 -80 100 -40 60 40 20 60 -60 80 -20 20 -100 80 -100 0 60 40 -20 20 -80 80 -20 60 -20 60 40 60 0 -40 -100 -20 -60 -80 0 -20 -20 0 -40 -20 -20
;
16960 -4360 100 60 60 40 40 80 40 20 0 60 80 60 20 -60 20 -40 80 40 20 -40 0 -40 -40 -40 -60 -80 -40 -40 20 -40 -60 0 -100 -40 -20 -60 -60 -120 -80 -40 -40 -20 -100 0 -60 40 -120 0 0 40 40 60 140 100 60 20 60 40
;
14760 -4080 60 0 20 -120 -40 -40 0 -80 -40 20 -80 -60 -20 0 -60 0 -60 100 -20 60 -40 80 0 40 60 0 100 -40 60 20 60 20
;
12620 -3220 -120 -60 -80 -20 -20 -40 -40 -40 -80 -20 -60 0 -100 20 -60 -20 -80 0 -60 -60 -20 20 -40 -40 -60 -20 -80 0 -60 0 -100 60 -60 20 0 60 60 20 20 20 -20 20 20 80 -20 60 -40 100 -20 60 0 60 -40 60 0 20 -40 40 -20 80 -60 80 0 40 40 -40 -40 100 60 -40 20 -20 0 40 -40 80 -20 40 -20 20 20 60 20 20 0 60 0 60 40 60 0 -80 40 80 80 40 60 40 80 20 40 20 20 -20 80 40 60 20 20 20 20 0 60 0 100 40 60 40 20 40 60 60 0 40 20 60 60 80 40 -80 40 20 -20 40 20 40 40 -20 20 80 60 60 20 40 40 0 0 40 60 -20 0 40 40 0 40 20 80 -40 60 -60 60 0 60 -20 -20 60 40 80 60 20 -20 20 40 60 60 40 60 -20 80 20 0 60 -80 40 60 0 60 -20 60 -40 80 -20 20 0 60 -20 60 20 40 0 20 20 60 -60 -40 -40 -20 -40 -40 -20 0 -40 -20 -40 -40 -60 0 -20 80 -60 80 -20 60 -40 80 -60 20 0 60 -20 0 -40 100 -40 60 40 20 60 20 40 20 60 40 80 -20 40 0 40 0 60 0 60 20 20 -20 40 40 60 20 40 0 40 40 40 20 -60 0 -60 40 -20 0 -40 40 -40 0 -60 0 -40 40 -80 60 40 20 -40 60 -40 -20 -40 20 -80 20 -60 20 -20 40 -80 -20 -40 40 -80 100 -40 80 -60 60
-40 0 -20 40 -60 40 -120 40 20 40 -40 40 20 20 -100 60 -60 40 -40 80 -80 40 -80 0 -60 -20 -60 60 -100 0 -80 -20 -40 -40 -100 0 -60 -20 -60 -40 -100 -60 -40 -40 -80 -40 -60 -20 -80 -40 -40 -40 -80 0 -80 0 -20 -60 -40 -100 0 -100 -40 -40 -40 -60 -40 -100 40 -60 20 20 60 -60 -20 -80 -80 -80 20 -60 20 -60 0 -100 40 -60 60 -20 80 -20 40 -60 40 -80 20 20 40 -20 80 -40 -60 -100 -20 60 40 20 60 20 60 0 80 -80 -100 -60 -20 -40 -80 -80 40 0 40 -60 80 -60 40 20 20 -120 60 -80 0 -80 60 -180 -20 -140 -40 -100 -20 -100 0
;
8180 760 -20 -120 -40 -20 -80 -20 -60 80 -20 140 60 160 60 -60 60 -60 40 -100
;
10940 1820 -80 40 0 80 60 40 100 40 60 -20 20 -40 -40 -40 -20 -60 -100 -40
;
8020 4240 0 60 60 20 -80 180 200 40 40 20 80 180 200 -40 60 40 0 100 80 20 80 60 40 0 20 -60 80 -60 140 -40 80 -80 -40 -100 40 -60 120 0 120 -20 120 -60 80 -20 40 -80 60 -60 100 0 220 -20 120 0 100 0 160 -60 120 0 40 -40 120 60 160 20 140 20 120 20 80 60 60 40 -20 20 -20 40 40 80 60 -20 100 -20 100 60 160 40 80 60 60 20 140 20 80 -20 20 40 -100 80 -80 20 -80 -40 -80 20 -60 0 -40 40 80 100 40 60 120 -20 140 60 0 40 100 100 60 40 0 60 -60 20 80 40 120 20 140 0 140 -20 100 -40 60 -100 40 -40 20 -60 40 -100 180 -40 120 -60 40 -100 160 0 80 40 160 20 -60 -80 -20 -40 -40 -100 -80 -100 -120 20 -80 -40 20 -80 0 -120 -60 0 0 -60 -60 60 -40 -60 -160 -40 20 -60 -80 20 -60 20 -60 -60 -120 -60 -80 -60 -140 -40 -60 -40 -120 -40 60 60 -20 40 80 60 -60 60 -80 -40 -120 -80 -60 -60 -100 0 -40 -40 40 -80 80 -20 20 -40 80 -20 100 60 100 -40 60 0 20 -40 -140 -40 -60 -40 -100 -60 -40 -60 100 -60 40 -100 60 -100 80 -80 -20 -60 -60 -40 40 -40 40 -40 0 -80 -40 -80 -40 0 -80 -120 -80 -120 -100 -120 -140 -100
-140 -80 -100 -20 -60 -40 -40 40 -60 -60 -140 -40 -100 -20 -40 -100 -60 -20 -20 80 20 40 -120 40 -60 -20 -100 20 -40 40 20 60 -100 20 -40 40 -100 -60 -80 0 -80 0 -60 -40 -60 0 20 -120 -60 0 0 20 0 40 -80 -20 -40 20 -80 40 40 80 -80 20 -20 80 -100 -20 20 120 80 100 20 80 -20 80 -40 20 -20 60 -60 -20 -120 20 40 40 -40 60 -80 -40 -80 20 -120 -60 -80 -80 -100 0 -40 20 -40 0 -80 20 -60 -20 -60 -80 0 80 -60 -20 -120 20 -120 20 -80 40 -80 20 -20 60 -60 0 -100 80 -80 20 -40 -20 -140 60 -100 80 -40 100 80 -20 0 60 -40 60 20 80 -120 100 -160 40 -40 80 -60 60 -20 20 -20 60 0 40 -60 20 -20 0 -40 80 40 20 -20 20 100 60 60 20 120 -20 40 60 120 20 40 40 160 60 0 20
;
12180 2440 -60 -160 -40 -80 -60 80 0 80 40 100 80 60 60 -20 -20 -60
;
-1460 6640 -20 -60 120 -60 -140 -80 -280 -80 -80 -20 -140 20 -280 40 100 40 -220 40 180 20 0 40 -220 20 80 60 140 20 160 -60 160 40 120 -20 160 60 160 -20
;
4640 4180 20 0 80 -60 40 0 20 20 60 40 60 -60 40 -60 40 0 40 -40 -80 0 -20 -80 -20 -40 -40 -20 0 -40 -20 -20 -60 60 40 40 -40 40 -40 0 -100 -80 -20 60 -40 20 -40 20 20 40 -40 40 20 20 -40 20 -20 20 20 20 80 -20 40 -20 20 20 -40 60 20 0
;
4620 3880 -80 0 -40 60 -20 40 20 0 20 -40 60 0 40 -60
;
4000 4340 0 20 100 -20 140 -20 140 -40 20 -20 60 20 80 -20 40 -60 60 -20 -20 0 40 -60 -20 -20 -40 20 -80 20 -20 -20 -140 -20 -100 60 -100 0 20 40 -40 60 -60 40 -40 20 -40 20
;
12080 1280 -40 60 80 0 40 -40 -40 -80 -40 60
;
12260 1000 20 20 20 60 40 20 0 -80 60 100 0 -100 -40 -20 -20 -60 -40 -40 -60 80 20 20
;
12640 840 0 -60 20 -60 -40 -100 -40 100 -40 -40 20 -80 -20 -40 -120 60 -20 60 20 60 -60 40 -40 -40 -40 0 -80 -60 0 40 40 80 60 40 40 20 40 -40 80 40 20 40 60 0 0 80 80 -60 20 -40 0 -40
;
11860 940 -140 -100 40 60 80 60 60 80 60 100 0 -80 -60 -60 -40 -60
;
12240 1820 -20 -40 40 -80 -40 -80 -60 -20 0 -80 20 -80 40 -20 60 20 120 -60 -20 -60 40 -20 -20 -40 -80 40 -20 60 -40 -40 -60 60 -80 -20 -60 20 0 40 40 40 -40 20 0 -40 -60 60 0 40 -20 100 40 -40 20 160 40 100 60 0 60 -40 20 20 20 -20
;
12200 1140 -20 40 60 -20 80 0 0 -40 -60 -40 -60 -40 0 60 0 40
;
12560 1220 20 -120 -80 40 0 -40 20 -60 -40 -20 0 60 -40 0 0 60 40 0 0 40 -60 80 100 0 40 -40
;
10000 640 20 20 80 -40 20 -60 60 20 40 40 20 0 60 -60 40 -80 0 -60 0 -40 0 -40 20 -60 20 -20 40 -100 0 -40 -60 0 -100 80 -120 80 -20 40 -60 80 0 80 -40 60 20 60 -40 40
;
11780 420 -80 20 -120 0 -20 -120 -40 -40 -60 -140 -80 -20 -100 20 -40 0 -60 -40 -60 0 -60 -20 -80 60 -20 60 80 -40 80 20 20 80 40 20 120 40 80 60 40 80 40 -60 20 40 60 0 0 60 0 40 80 80 60 80 40 0 40 -60 0 -40 80 -20 80 -40 0 -40 -80 0 20 -60 -80 -20
;
11540 540 0 -40 0 -60 -60 0 -20 -40 -40 60 40 40 80 40
;
3640 1440 0 40 40 140 0 80 40 20 80 20 40 60 60 -120 20 -80 60 -60 140 -100 60 -40 40 -60 40 -40 40 -40 -20 -20 -40 20 -40 20 -40 60 -40 40 -40 40 -80 40 -60 0 -40 20 -40 -20 -60 40 -40 -80 -120 20
;
14180 3920 -80 -100 0 -100 -40 -80 20 -60 -60 -60 -120 -60 -180 0 -140 -120 -60 40 -20 80 -160 -20 -120 -40 -120 -20 100 -60 -60 -180 -80 -40 -40 40 20 100 -60 20 -40 60 100 40 40 60 100 60 80 60 200 40 100 -20 120 180 60 -60 140 100 60 40 60 120 -20 120 60 60 100 20 60 -140 -20 -80
;
14460 4400 80 40 20 -120 -160 -20 -80 -100 -160 60 -60 -100 -100 0 -20 100 60 80 100 0 20 140 40 80 120 -100 80 -40 60 -20
;
13240 3340 60 60 40 0 60 40 60 -20 20 -40 -60 -60 -40 40 -60 -40 -20 -40 -60 20 0 40
;
-5820 -2020 40 -60 -20 -120 120 -20 40 20 60 -40 20 -20 0 -100 20 -40 40 0 40 20 40 -20 0 -60 -20 -60 -20 -60 -20 -80 -80 -80 -80 -20 -120 20 -100 20 100 160 -20 40 -100 40 -120 80 -80 20 -180 160 40 120 0 40 40 100 180 20 80 0 100 -40 0 -40
;
5200 1900 80 -160 40 -80 -80 -20 -20 -40 0 -40 -100 -40 -160 -40 -100 -80 -40 0 -20 0 -60 -40 -60 -20 -100 0 -20 -20 -20 -20 -20 0 -20 -40 -60 20 -20 -20 -80 0 -20 60 0 60 -20 20 -20 80 -20 40 20 0 0 60 0 20 0 40 40 20 0 40 20 60 40 -20 20 0 120 0 20 0 100 -20 40 0 20 -20 40 20 80 100 100 40 280 40
;
3500 2940 100 -20 60 40 20 20 80 20 0 40 40 20 -100 100 200 40 20 20 120 -40 140 -60 300 -200 180 -20 80 0 40 -40 60 0 40 -100 60 -20 0 -20 80 -60 0 -40 0 -20 0 -40 40 -20 0 -40 20 -20 40 -20 20 0 20 -40 0 -20 40 -100 300 -60 20 40 40 -80 -60 -200 -300 -100 -280 -40 -100 -40 -80 -100 -40 -20 -20 20 -40 0 -100 20 -20 0 -120 0 -20 0 -40 20 -20 -60 0 -40 -40 -20 -20 40 -20 20 -20 40 -40 40 -60 80 -20 80 -80 80 -40 20 -60 80 -20 80 0 60 -60 100 -40 40 -60 20 -20 60 0 20 -20 60 -40 20 -40 80 -60 80 -40 60 -60 0 20 60 0 40 20 40
;
3280 3520 20 -20 20 20 20 0 0 -20 20 0 20 0 20 0 -100 -40 -60 20 -20 40 60 0
;
3680 2200 -400 0 -380 0 -400 0 0 360 0 360 -20 80 20 60 -20 40 40 60 120 0 100 -20 100 -40 60 -20 60 40 40 20 100 20 60 -20 40 -40 20 20 80 -20 80 0 40 20 60 -140 20 -20 -40 -60 -20 -60 -20 -60 -20 -20 -40 40 -40 40 -80 140 40 -100 60 -120 80 -140 20 -60 40 -60 80 -100 -20 -20 20 -60 100 -100 20 -20
;
2500 2200 0 -200 -120 0 0 -40 -400 180 -400 200 -100 -60 -60 -40 -60 60 -160 40 -40 60 -80 60 -40 -20 -40 60 0 40 -60 60 40 60 -20 60 20 40 -20 60 20 80 0 40 -40 100 60 20 0 40 0 40 60 40 40 20 40 40 0 80 120 -40 40 0 100 0 120 -60 60 -80 80 -20 140 -40 100 -60 60 40 40 40 -20 80 40 40 60 60 80 0 120 -20 40 -40 40 0 40 -20 100 -20 20 -20 -40 -60 20 -40 -20 -60 20 -80 0 -360 0 -360
;
4780 800 -280 -300 -140 0 -80 -80 -60 0 -40 -20 -60 0 -40 20 -100 -40 -20 -40 -80 20 -20 0 -20 0 -20 0 -140 80 -60 0 -40 40 0 60 -60 20 -40 100 -60 20 -20 40 -40 60 -60 0 20 60 60 0 20 20 0 100 20 100 60 40 0 40 40 60 60 60 40 100 20 80 120 -20 40 80 60 -40 40 20 40 -20 60 0 80 -40 40 -40 40 -40 40 -60 40 -20 -40 -40 -40 -60 20 -20 0 -40 60 0 20 20 20 -20 -20 -40 40 -60 20 -40 40 -40 340 -120 80 0
;
4240 1260 40 -20 20 20 40 -20 -20 -40 -40 -20 40 -40 -40 -40 -20 20 -20 -20 -60 0 0 40 -20 20 40 60 40 40
;
3400 -100 -220 0 -100 0 -40 -20 -60 -20 -20 0 0 80 20 40 0 80 20 40 40 60 40 20 40 40 -40 20 0 120 40 20 60 -20 80 20 80 0 60 40 40 -60 20 -60 40 -100 -40 -80 -40 -60 -40 -40 20 -120
;
3040 -120 40 -40 0 -60 -40 -20 -40 0 -40 -60 -60 20 20 60 0 60 40 20 20 0 60 20
;
-6160 1080 40 0 40 0 -20 -60 -80 -20 -20 0 40 40 0 40
;
3080 360 -80 60 -20 40 -60 -20 -60 0 -20 -20 -40 20 -60 80 -20 40 -80 40 -20 60 -40 40 -60 60 0 20 -60 40 -80 40 40 20 40 20 20 80 20 40 80 20 20 -20 40 -60 40 -20 40 20 60 0 20 -20 100 0 0 20 60 20 0 20 40 20 80 -40 60 0 40 80 60 40 0 60 -40 40 60 0 20 20 40 0 -20 -80 20 -60 60 -40 0 -40 0 -60 20 0 0 -80 -20 -20 -60 0 -20 -60 60 0 40 -60 20 -40 60 -20 40 -100 -60 -80 -60 -60 -60 -40 -80 0 -80 -20 -60 20 -40 -20
;
:::FILE requirements.txt
panel==1.12.0
bokeh==3.10.2
pandas==3.0.5
openpyxl==3.1.5
fpdf2==2.9.0
matplotlib==3.11.2
:::FILE Dockerfile
FROM python:3.13-slim
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
RUN useradd --create-home appuser && mkdir /data && chown appuser /data
COPY app.py db.py importer.py charts.py invoice_pdf.py world.txt ./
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
!charts.py
!invoice_pdf.py
!world.txt
:::FILE version.txt
1a70494f5e3d
