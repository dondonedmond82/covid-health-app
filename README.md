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
