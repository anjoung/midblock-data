---
title: "Script map"
---

# Script map

The build grew out of the author's private working notebook: most scripts were moved from it and renumbered in
run order, each with the checks, methods and thresholds it had there. Comments in the scripts number some of the
author's choices ("the author's choice 7a", "P7"); each script's header says what they are.

Run the whole build from the repo root with `Rscript 2scripts/00_run_all.R`. Each script writes its log to
`3logs/<script>.log`. `5docs/data_guide.md` describes what the build writes.

Terms: **DCP** is the NYC Department of City Planning, which publishes the police precinct and borough outlines
in lettered releases (**26D** is release D of 2026; **25A** release A of 2025; **14D** release D of 2014) and
**LION**, its street centreline file. **NYSDOT** is the New York State Department of Transportation. A file's
**fingerprint** is the md5 checksum of the list of its parts' md5 checksums, so two copies can be compared at
once.

| Script | What it does |
|---|---|
| `00_run_all.R` | runs every script below in order and stops at the first that fails; stops before the first script if only some of the 20 required hand-saved NYCHA files are present; `--from NN` starts at script NN; logs the versions of R, the packages and the GDAL, GEOS, PROJ and poppler libraries, and names any package that differs from the versions pinned in `.github/scripts/install_packages.R` |
| `01_download.R` | the four NYPD shooting tables; DCP's borough and precinct files (26D, 25A and 14D); LION 26D; the murder-summary and shot-code count queries |
| `02_build.R` | builds incidents, victims, offenders and the archive from the raw shooting tables |
| `03_maps.R` | shooting dot maps: the animation, the small multiples, every year on one map, the archive map four ways |
| `04_maps_stations_streets.R` | station houses; the two major-street rules (truck routes in LION, federal road classes from NYSDOT) |
| `05_murders_911_download.R` | murder complaints and the 911 rows of the twenty shot-related radio codes |
| `06_murders_911_build.R` | builds murders and the 911 shots calls |
| `07_murders_911_maps.R` | dot maps of murders, caller 911 shots calls and ShotSpotter dispatch rows |
| `08_nycha_download.R` | NYCHA's Open Data files; checks the hand-saved Data Books and the Columbia 2011 outlines when they are present |
| `09_nycha_build.R` | NYCHA developments by Data Book edition, with footprints |
| `10_nycha_maps.R` | NYCHA tables in every build; NYCHA maps only with the hand-saved NYCHA files |
| `11_maps_shotspotter.R` | the 2015 launch precincts and the 2022 coverage zones traced from the Comptroller's audit |
| `12_maps_shotspotter_heat.R` | each precinct's share of the year's shootings, with the ShotSpotter outlines |
| `13_precincts_25a_26d.R` | the citywide check of the 2025 precinct release (25A) against 26D |
| `14_open_files.R` | open copies of the built record files, as CSV and GeoPackage, in `4analysis/open/` |

Every script checks that it runs from the repo root, makes the folders it writes to, and ends with a list of its
checks; it stops if any failed. The folders `1data/` (except `1data/hand/`), `3edited/`, `3logs/` and
`4analysis/` are ordinary folders that git ignores.

## Hand-built files

`1data/hand/` is in git, and `1data/hand/.gitattributes` keeps its files byte for byte on every system.

- `launch_precincts_2015.csv`, `map3_control_points.csv`, `map3_faces_not_covered.csv`, `map3_gap_closures.csv`:
  the ShotSpotter launch precincts and the tracing of the 2022 coverage map from the NYC Comptroller's audit
  FP23-074A (`11_maps_shotspotter.R`, `12_maps_shotspotter_heat.R`), which registers them in its manifest.
- `stations_nypd_pages_all.csv`, `stations_filled_by_hand.csv`: the station houses read from NYPD's precinct
  pages (`04_maps_stations_streets.R`).
- `nycha_hand_saved.csv`: the list of hand-saved NYCHA files, with each file's source address, md5, SHA-256 and
  size (see below).
- `nycha_databook_pages.csv`, `nycha_databook_guide.csv`, `nycha_databook_stated.csv`, `nycha_databook_parse.csv`,
  `nycha_databook_parser.txt` and `nycha_columbia_points.csv`: what `09_nycha_build.R` reads from the hand-saved
  NYCHA files (see below).

## The hand-saved NYCHA files

NYCHA's Development Data Books (PDFs, 1947 to 2025) and Columbia University Libraries' copy of NYCHA's 2011
development map (a zip) were saved by hand and are not in git. `1data/hand/nycha_hand_saved.csv` lists each
with the address it came from, the name to save it under (`file_name`, which differs from the name in the
address) and its md5. Anyone may save them the same way, under those names, into `1data/nycha/data_books/` and
`1data/nycha/columbia_2011/`. The build reads 20 of them, marked `required` = `yes`: the Data Books of 2006 to
2025 (one each; NYCHA posted no 2017 edition, and a second copy of the 2018 book is not read) and the Columbia
zip. It runs with all 20 or none; with only some it stops before the first script. The older Data Books are
listed for the record and not read (the author, 2026-12-29).

- **With the files**, `08` checks each against its md5, and `09` parses the Data Books and reads the Columbia
  outlines. `09` writes what its parse read to `3edited/`: `nycha_databook_pages.csv`, `nycha_databook_guide.csv`
  and `nycha_databook_stated.csv` hold every value read, each row with its edition and page;
  `nycha_databook_parse.csv` holds the parse's counts for each edition; `nycha_databook_parser.txt` holds an md5 of
  the parser code. It also writes `nycha_columbia_points.csv`: one point inside each of Columbia's 346 outlines,
  rounded to 0.1 ft. The build checks that these six files still equal the copies committed in `1data/hand/`.
- **Without the files**, `08` fetches only NYCHA's Open Data, and `09` reads the committed copies in place of the
  parse and the zip; the rest of `09` runs the same. `nycha_developments`, `nycha_dev_year` and
  `nycha_stated_totals` come out identical to those of a build with the files (tested 2026-12-27). The one
  difference is `nycha_footprints`, which then holds NYCHA's current outlines but not Columbia's. Only `10` reads
  it, for its maps and one check, so without the files `10` makes its four `nycha_*` tables and no maps.
  `09` stops if the parser code differs from the committed md5.
- A development missing from NYCHA's current map is placed from the Columbia points. A point is committed for all
  346 outlines, not just the developments placed from them today, so that both builds place a development alike
  if NYCHA's current map later loses its outline. Every build takes the points from that table, rounded to
  0.1 ft.

## Method notes

- **The partial year.** A source's latest year counts as partial unless its records reach 31 December. The
  figures show the years 2006 to 2025 (2018 to 2025 for the 911 maps); a later year is in the tables only,
  labelled if partial. `03`, `07`, `11` and `12` check that no record is dated after the day of the build, and
  that the figures' last year is complete.
- **Two counts in `03_maps.R`.** The incidents shared with NYPD's archived table and those whose points are more
  than 1 ft apart are reported against the build of 2026-12-10 (23,297 and 9,155), not checked, so a revision of
  old records does not stop the build.
- **The ShotSpotter maps of `07_murders_911_maps.R`** are titled "ShotSpotter dispatch jobs": the rows are NYPD
  dispatch records, not the vendor's alerts. A 10S4 job is started by an alert.
- **The traced 2022 ShotSpotter zones (`11_maps_shotspotter.R`).** When the zones are moved onto the city grid,
  each ring's last point is set equal to its first, since on Linux the arithmetic can leave the two a last digit
  apart. On a Linux build (Ubuntu 26.04) the zones come out at 100.9 sq mi instead of 101.0, and every check
  passes.
- **The FHA houses in NYCHA's portfolio (`09_nycha_build.R`).** Through 2019 the Data Books print the ten groups
  of FHA repossessed houses in the alphabetical guide with the borough left blank. A guide line is read as one of
  them when its two TDS numbers are followed by the HUD project number, and a check holds this to exactly the
  ten groups of 2006 to 2019. The 2020 book leaves FHA Group I (TDS 209) out of its FHA page by a misprint (PDF
  p72), so Group I is read only from the page of disposed FHA houses (PDF p199). It counts in the 2020 portfolio
  with its 2020 counts blank, and `portfolio_note` in `nycha_dev_year` says so. The 2020 portfolio totals of
  `nycha_by_year_boro.csv` for its borough therefore leave out its apartments and residents; the table's note
  says so.
- **One stated population (`09_nycha_build.R`).** The 2023 Data Book prints the Bronx's population as "87, 903"
  (a space after the comma); it is read as 87,903, and a check holds every stated borough population to at least
  1,000.
- **GeoPackage dates (`04`, `11`, `14`).** A GeoPackage records when it was last changed; the build writes a
  fixed date (1 January 2026), so a rebuild with the same versions gives the same bytes.
- **The federal street rule (`04_maps_stations_streets.R`).** When NYSDOT's server cannot be reached and no copy is
  saved, `04` builds the truck rule only, and the runner's last line says the build is without the federal rule.
- **Fingerprints (`01_download.R`).** The list of file names and md5s is put in an order that does not depend on
  the locale (case folded) and written with Windows line ends on every system, so the recorded fingerprints hold
  on any system and in any locale.

## Sources fetched live

The static files (DCP's boundary files and LION, and the Comptroller's audit) are checked against the copies
the scripts were written against, and the build stops if one differs. Every other source is
fetched as the portal serves it on the day of the build, by design: NYPD revises its tables and Open Data keeps
no old versions. A later build can therefore differ from an earlier one without any error. The live sources are
NYPD's shooting, complaint and 911 tables, the footnotes NYPD attaches to the complaint tables, the city's
Facilities Database, NYCHA's development outlines and Data Book table, the city's GeoSearch, and NYSDOT's
road classes. NYSDOT's layer is compared with the copy of 2026-12-20, the one the two street rules were compared
on, and a change is reported in the log (the author, 2026-12-29). A file already downloaded is read again on a rerun, not fetched; each
download script's header says how to refresh.

Where the portal's last-updated date is kept: the manifests of the NYPD tables (`1data/nypd_shootings/`,
`1data/nypd_murders/`, `1data/nypd_calls/`) and of the count queries (`1data/source_queries/`) record it in a
column; for the Facilities Database (`67g2-p84d`) and two of NYCHA's Open Data files (`phvi-damg`,
`evjd-dqpz`) it is in the portal metadata saved beside the data (`<dataset id>_meta.json`, field
`rowsUpdatedAt`). Every
manifest records when each file was fetched, and the md5 of the static files and of the four shooting tables;
a rerun checks the shooting tables against it.

Each release of the public repository will come with a copy of the raw downloads it was built from, so its
tables can be rebuilt exactly (see the README). The Comptroller's audit is left out of that copy, since its terms
forbid commercial use; a rebuild fetches it.
