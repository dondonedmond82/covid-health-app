@echo off
rem ===================================================================
rem  Create the GitHub repository covid-health-app and upload the code.
rem  Run it again later to upload a newer version.
rem  Keep this file in the same folder as covid-health-setup.bat and
rem  the sample Excel files. Needs Git and GitHub CLI (it can install them).
rem
rem  Not uploaded: passwords, settings, backups, the patient database, and
rem  any Excel file that was changed (it could hold real patients).
rem ===================================================================
setlocal EnableExtensions DisableDelayedExpansion

rem ---- Settings you may change ----
rem The GitHub account to upload to.
set "ACCOUNT=dondonedmond82"
set "REPO=covid-health-app"
rem private = only you can see it. public = everyone can.
set "VISIBILITY=public"
set "APP_DIR=%USERPROFILE%\covid-health-app"
rem ---------------------------------

for %%I in ("%APP_DIR%") do set "APP_DIR=%%~fI"
set "SELF=%~f0"
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "PATH=%PATH%;%ProgramFiles%\Git\cmd;%ProgramFiles%\GitHub CLI"

if not exist "%~dp0covid-health-setup.bat" (
  echo covid-health-setup.bat was not found next to this file.
  echo Put both files in the same folder, then try again.
  goto fail
)

set "MISSING="
where git >nul 2>nul
if errorlevel 1 set "MISSING=%MISSING% Git.Git"
where gh >nul 2>nul
if errorlevel 1 set "MISSING=%MISSING% GitHub.cli"
if not defined MISSING goto tools_ready
echo These free tools are needed and not installed:%MISSING%
choice /c YN /m "Install them now with winget"
if not "%ERRORLEVEL%"=="1" goto fail
for %%T in (%MISSING%) do winget install --id %%T -e --source winget
where git >nul 2>nul
if errorlevel 1 goto reopen
where gh >nul 2>nul
if errorlevel 1 goto reopen
goto tools_ready
:reopen
echo If the installation finished, close this window and run this file again.
echo Otherwise install Git from https://git-scm.com and GitHub CLI from
echo https://cli.github.com first.
goto fail

:tools_ready
gh auth status --hostname github.com >nul 2>nul
if not errorlevel 1 goto signed_in
echo Sign in to GitHub in the browser window that opens next.
gh auth login --hostname github.com --git-protocol https --web
if errorlevel 1 goto fail
:signed_in
gh auth setup-git --hostname github.com
set "LOGIN="
set "USERID="
for /f %%L in ('gh api user --jq .login') do set "LOGIN=%%L"
for /f %%L in ('gh api user --jq .id') do set "USERID=%%L"
if not defined LOGIN goto no_account
if not defined USERID goto no_account
if /i "%LOGIN%"=="%ACCOUNT%" goto account_ok
echo You are signed in to GitHub as %LOGIN%, not %ACCOUNT%.
echo Run this command, sign in as %ACCOUNT%, then run this file again:
echo   gh auth login --hostname github.com --git-protocol https --web
goto fail
:account_ok

set "EXISTS="
gh repo view "%LOGIN%/%REPO%" --json name >nul 2>nul
if not errorlevel 1 set "EXISTS=1"

echo.
echo   Account:     %LOGIN%
echo   Repository:  %REPO%
if defined EXISTS (
  echo   It already exists. The code is added to it as a new version.
) else (
  echo   Visibility:  %VISIBILITY%
)
echo.
choice /c YN /m "Upload the code"
if not "%ERRORLEVEL%"=="1" (
  echo Nothing was uploaded.
  goto done
)

if exist "%APP_DIR%\.git" goto have_folder
if exist "%APP_DIR%" (
  echo %APP_DIR% already exists and is not a Git folder.
  echo Rename it, or change APP_DIR at the top of this file.
  goto fail
)
if defined EXISTS (
  gh repo clone "%LOGIN%/%REPO%" "%APP_DIR%"
) else (
  git init -q -b main "%APP_DIR%"
)
if errorlevel 1 goto fail
:have_folder
cd /d "%APP_DIR%"
if /i not "%CD%"=="%APP_DIR%" goto fail

rem Write the files. The password is removed from the uploaded setup script,
rem and only unchanged sample Excel files are copied.
"%PS%" -NoProfile -Command ^
 "$ErrorActionPreference='Stop'; $d=$env:APP_DIR; $src=Split-Path -Parent $env:SELF;" ^
 "$setup=[IO.File]::ReadAllText((Join-Path $src 'covid-health-setup.bat'));" ^
 "$n=0; foreach($t in @($setup,[IO.File]::ReadAllText($env:SELF))){" ^
 "$p=[regex]::Split(($t -replace '\r',''),'(?m)^:::FILE (\S+)\n');" ^
 "for($i=1;$i -lt $p.Count;$i+=2){[IO.File]::WriteAllText((Join-Path $d $p[$i]),$p[$i+1]); $n++}};" ^
 "if($n -lt 14){throw 'A script file is incomplete. Download both again.'};" ^
 "$clean=$setup -replace '(?m)^(set \x22APP_PASSWORD=)[^\r\n]*(\x22)','$1$2';" ^
 "[IO.File]::WriteAllText((Join-Path $d 'covid-health-setup.bat'),$clean);" ^
 "Copy-Item $env:SELF (Join-Path $d 'upload-to-github.bat') -Force;" ^
 "$ok='96513E4A4F751229A0A537D37FA61C768CC12DBF128BAC0E58299AAA9A7D4C9F,86A48B90717FECFD32EF229DFA7128402D34B60A1DEAF9F3E98912FC05C82185,B6B515B1B0F71F42D96C9831E970749AEDB85E811E09E09B3E9CBEBDDD1D0373,EE0E2F0EE7104279C6110B30C5EFDD2044E907E43CFD8DF081847B1A37CF8AEF,E14609B24AD8D9932B895FCCCAC7C075DD165C08DED709AC23FFA46AEADE28F2'.Split(',');" ^
 "$s=Join-Path $d 'samples'; [void](New-Item -ItemType Directory -Force $s);" ^
 "foreach($x in Get-ChildItem (Join-Path $src 'covid_patients_week_*.xlsx')){" ^
 "if($ok -contains (Get-FileHash $x.FullName -Algorithm SHA256).Hash){Copy-Item $x.FullName $s -Force}" ^
 "else{Write-Host ('Skipped, not an original sample file: '+$x.Name)}}"
if errorlevel 1 (
  echo Could not prepare the files.
  goto fail
)

rem Commit with GitHub's private address, so your e-mail is not published.
git config user.name "%LOGIN%"
git config user.email "%USERID%+%LOGIN%@users.noreply.github.com"
git add -- .gitignore .gitattributes .dockerignore README.md Dockerfile docker-compose.yml requirements.txt app.py db.py importer.py charts.py invoice_pdf.py world.txt version.txt covid-health-setup.bat upload-to-github.bat
if errorlevel 1 goto fail
if exist samples\*.xlsx git add -- samples
git diff --cached --quiet
if errorlevel 1 git commit -q -m "Update COVID-19 admissions and fees app"
if errorlevel 1 goto fail

if defined EXISTS goto push
git remote remove origin >nul 2>nul
gh repo create "%REPO%" --%VISIBILITY% --source . --remote origin --push --description "COVID-19 patient admissions and fees, a Python Panel app in Docker"
if errorlevel 1 goto fail
goto uploaded
:push
git push -u origin HEAD
if errorlevel 1 (
  echo GitHub has changes that are not in %APP_DIR%.
  echo In that folder run: git pull --rebase    then run this file again.
  goto fail
)
:uploaded
echo.
echo   Uploaded: https://github.com/%LOGIN%/%REPO%
echo.
start "" "https://github.com/%LOGIN%/%REPO%"
goto done

:no_account
echo Could not read your GitHub account. Check the internet connection.
:fail
echo.
echo Not completed.
pause
exit /b 1

:done
pause
exit /b 0

rem Everything below is written into the repository.
:::FILE .gitignore
# Never commit secrets or patient data
.env
users.json
backups/
*.db
*.xlsx
!samples/covid_patients_week_*.xlsx
__pycache__/
:::FILE .gitattributes
* text=auto eol=lf
*.bat -text
*.xlsx binary
:::FILE README.md
# COVID-19 admissions and fees

A web app to manage COVID-19 patient admissions and hospital fees. It is written in Python with
[Panel](https://panel.holoviz.org) and runs in Docker on a Windows PC.

- **Admissions:** patient details, vital signs, symptoms, ward, and a suggested severity that a clinician confirms
- **Import:** load patients from Excel files
- **Patients:** ward and ICU transfers, discharge and outcome, export without names
- **Fees:** automatic bed-days, services, insurance cover, payments and PDF invoices
- **Graphs:** line, area, bar, horizontal bar, histogram, pie, scatter, box plot, heatmap, map and table,
  each with a description, plus drop-down filters, legends and tooltips
- **Traceability:** every change goes into a hash-linked chain of blocks, so altered records can be detected

## Install

1. Install [Docker Desktop](https://www.docker.com/products/docker-desktop/) and start it.
2. Download this repository and double-click `covid-health-setup.bat`.
3. Sign in as `admin` with the password shown in the window. It is random unless you set
   `APP_PASSWORD` at the top of the script.

Double-click the script again for a menu to start, stop, back up or update the app.

## Files

| File | Purpose |
| --- | --- |
| `covid-health-setup.bat` | Installer. It carries its own copy of the app files below |
| `app.py` | Web pages |
| `db.py` | Database and billing rules |
| `importer.py` | Excel import |
| `charts.py` | Graphs |
| `invoice_pdf.py` | PDF invoices |
| `world.txt` | Country outlines for the map, from Natural Earth (public domain) |
| `Dockerfile`, `docker-compose.yml` | Container setup |
| `samples/` | Excel files with invented patients, if included |
| `upload-to-github.bat` | Uploads the project to GitHub |

The installer uses the copy of the app inside `covid-health-setup.bat`, so editing `app.py` here does not change
what it installs.

## Important

This is a demonstration, not a certified medical record system and not a WHO product. Prices are samples.
The traceability chain is kept on one computer. It shows changes made outside the app, but it is not a public
blockchain: someone with full control of the computer could rebuild it.
Never commit real patient data, `users.json`, `.env` or backups.

The admission, ICU and outcome fields are modelled on the
[WHO COVID-19 case report form](https://www.who.int/publications/i/item/WHO-2019-nCoV-Clinical-CRF-2021.1).
