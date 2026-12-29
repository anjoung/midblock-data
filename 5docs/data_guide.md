---
title: "Data guide"
---

# Data guide

This guide describes the files the R build writes: what one row is, which columns identify a row, what
each column holds and where it comes from. It is for anyone who has cloned the replication repository and run
the build from the repo root:

```
Rscript 2scripts/00_run_all.R
```

Every statement here is taken from the scripts in `2scripts/`, their headers, or the files themselves. Where
the code does not say what a column means, the guide says it is "as the source publishes it" and names the
source column. The source's own documentation (for NYPD's tables, the data dictionary and footnotes attached
to each table's page on NYC Open Data) is then the place to look.

## Where the outputs are

- `4analysis/open/`: the 13 open copies of the built files (part A), or 12 when the build could not fetch
  NYSDOT's street layer (see `streets_federal_rule.gpkg`). `2scripts/14_open_files.R` writes them.
- `4analysis/Tables/`: 14 tables in CSV (part B), in every build. Scripts `02` to `13` write them, one script
  per table or group of tables.
- `4analysis/Figures/`: the static maps. This guide does not describe them.
- `3edited/`: the built files in R's own formats (`.rds`, and `.gpkg` for three of them). The open copies are
  copies of these. `3edited/` also holds `shotspotter_map3_fit.rds`, the fit `11_maps_shotspotter.R` uses to
  trace the 2022 zones (an R list read only by `11` and `12`), and, in a build with the hand-saved NYCHA files,
  what `09_nycha_build.R` read from them (`nycha_databook_*` and `nycha_columbia_points.csv`; their committed
  copies are in `1data/hand/`). These are not copied.
- `3logs/`: one log per script, with every check the script ran. `3logs/00_run_all.log` is the runner's log.
- `1data/`: the raw downloads, as served and never edited, each folder with a `manifest.csv` that records what
  was fetched, from where and when. `1data/hand/` holds the files built by hand; it is the only part of `1data/`
  in git.

Git ignores `1data/` (except `1data/hand/`), `3edited/`, `3logs/` and `4analysis/`. Nothing in them is
committed: the build fetches the sources and fills them.

The hand-saved NYCHA files (see Terms) are not in git, so a fresh clone does not have them. Every file this
guide describes is made either way: without them, `10_nycha_maps.R` makes its four tables and leaves out only its
maps, and `nycha_footprints` holds fewer outlines (see its section).

## Terms

- **NYPD**: the New York City Police Department.
- **NYC Open Data**: the city's portal for public data (`data.cityofnewyork.us`). Each table has an ID of the
  form `5ucz-vwe8`; its page is `https://data.cityofnewyork.us/d/<ID>`.
- **DCP**: the NYC Department of City Planning. It publishes the borough and police precinct outlines in
  lettered releases: **26D** is release D of 2026, **25A** release A of 2025. The build uses 26D for every year.
- **LION**: DCP's street centreline file, release 26D.
- **NYSDOT**: the New York State Department of Transportation. **FHWA** is the Federal Highway
  Administration, whose road classes (functional classes) NYSDOT assigns.
- **NYCHA**: the New York City Housing Authority. Its **Development Data Book** lists its developments each
  year (one **edition** a year; there is no 2017 edition). In each edition, the **guide** is the alphabetical
  guide to developments, and the **data pages** list each development's figures, grouped in sections such as
  "Developments in full operation".
- **TDS number**: NYCHA's number for a development, a three-digit text with leading zeros (`"001"`). Read it as
  text, not as a number. The **consolidated TDS number** is a management grouping of developments.
- **PACT/RAD**: NYCHA's programme, under the federal Rental Assistance Demonstration, that moves developments
  to private management.
- **Columbia outlines**: Columbia University Libraries' 2011 outlines of NYCHA developments.
- **Hand-saved NYCHA files**: the Data Book PDFs and Columbia's zip of its outlines, saved by hand because their
  sites refuse scripted requests. They are listed, with their checksums and the name to save each under, in
  `1data/hand/nycha_hand_saved.csv`. The build reads 20 of them, marked `required` = `yes`: the Data Books of 2006
  to 2025 and the Columbia zip. It needs all 20 or none, and stops before the first script with only some; the
  older editions are optional and not read. Without them, `09_nycha_build.R` reads the Data Book facts and one
  point per Columbia outline committed in `1data/hand/`. Its record files come out the same, except
  `nycha_footprints`, which then lacks Columbia's outlines.
- **ShotSpotter**: in NYPD's 911 dispatch records, radio code `10S4` ("SHOT SPOTTER") marks a job started by an
  alert from ShotSpotter's gunfire microphones. These jobs come only from areas with sensors.
- **Audit FP23-074A**: the NYC Comptroller's audit of ShotSpotter (June 2024), at
  `https://comptroller.nyc.gov/wp-content/uploads/documents/FP23-074A.pdf`. Its list of the 14 precincts where
  ShotSpotter launched in 2015 is in `1data/hand/launch_precincts_2015.csv`.
- **Radio code**: the code a 911 dispatch entry carries for the type of job.
- **Complaint**: a row of NYPD's complaint data. Offence code `ky_cd = 101` is murder and non-negligent
  manslaughter.
- **EPSG**: a register of coordinate systems; each has a number, such as EPSG:2263.

## What an open copy is

The build keeps its record files in R's own formats in `3edited/`. An open copy is the same file written so
that software other than R can read it. Tables go to CSV and files with shapes to GeoPackage, in
`4analysis/open/`. Each copy holds the built file as it is: the same rows in the same order and the same
columns under the same names, none added, renamed or dropped. The script reads every copy back and checks it
value by value against the built file.

Three GeoPackage files (the 2022 ShotSpotter zones and the two street layers) are built as GeoPackage already
and are copied byte for byte; their shapes are in a column named `geom`. Every GeoPackage records the same
fixed date as its last change (1 January 2026), so a rebuild gives the same bytes. In `nycha_footprints.gpkg` the shapes
keep the built file's column name, `geometry`. The GeoPackage format adds an integer key column, `fid`, to every
file and puts the shape column before the others.

## Coordinates

- **State plane.** Points and shapes are in EPSG:2263, NAD83 / New York Long Island, in US survey feet. This
  covers every column named `x_coord_cd`, `y_coord_cd`, `x`, `y`, `pt_x`, `pt_y`, `x_ft`, `y_ft`,
  `replaced_facdb_x` and `replaced_facdb_y`, and the shapes of every GeoPackage file. Areas (square feet, square
  miles) and lengths (feet, miles) that the build measures are measured in this system; `area_sqft` in
  `nycha_developments` is not measured but taken from the source (see its row). A mile is 5,280 feet; a square
  mile is 5,280 x 5,280 square feet.
- **Longitude and latitude.** The columns `longitude` and `latitude` are degrees in WGS84 (EPSG:4326). The
  build derives them from the state-plane point. They are not the source's own degree columns.
- **The source's degree columns.** Where a file keeps the degrees the source served, they are named
  `portal_longitude` and `portal_latitude`, as served and not corrected. In NYPD's shooting table the served
  `latitude` column holds longitudes in most rows, so the build does not rely on those columns.

## CSV conventions

The open copies are written as follows (from the header of `14_open_files.R`):

- UTF-8, comma-separated, one header row, line feeds as line ends.
- A text value is quoted when it holds a comma, a quote or a line break, and a quote inside it is doubled.
- **Missing values**: an empty cell.
- **Empty text**: two quotes, `""`. Only `nycha_developments` holds empty texts: in `senior` and `private_mgmt`,
  `""` is a blank cell of the Data Book table and an empty cell a development that table lacks. Some readers,
  such as pandas and R's `read.csv`, read the two alike.
- **True and false**: `TRUE` and `FALSE`.
- **Dates**: `YYYY-MM-DD`.
- **Date-times**: ISO 8601, local New York time with its offset from UTC, for example
  `2021-02-17T10:01:12-05:00`. Only `calls_shots` has date-times.
- **Numbers**: plain decimals, never in exponent form, with the fewest digits that give the built value back
  exactly: 15 significant digits, else 16, else 17.

The tables in `4analysis/Tables/` are written with the same writer (`fwrite` of the R package data.table) and
its defaults: missing values are empty cells, an empty text is `""`, true and false are `TRUE` and `FALSE`, and
dates are `YYYY-MM-DD`. They hold no date-times. Unlike the open copies, a very small number can be written in
exponent form, as `-9.91837167951815e-10` (in `precincts_25a_26d.csv`, `nycha_by_boro.csv` and
`build_diagnostics.csv`).

Several ID columns are text, though some of them look like numbers: `incident_key`, `victim_id`, `perp_id`,
`cmplnt_num`, `cad_evnt_id`, `tds` and `ctds`. Read them as text, so that leading zeros and long numbers are kept.

**The missing-value rule.** In the record files of NYPD's data, a text field is missing when it is blank or
holds a placeholder: `(null)`, `NONE`, `UNKNOWN` or `U`, in any case. The rule covers the fields each section
below says. Values outside a field's documented list (an age group such as `1020`) are left as served. "Source
column `x`" below means the value of that column as served, with spaces trimmed, numbers and dates parsed, and
this rule applied where it covers the field.

## NYPD revises its records

A build downloads NYPD's tables as they stand that day; a rerun reads the files it saved and fetches nothing
(to refresh, delete a source's files with its manifest; each download script's header says which). NYPD adds
rows and revises old ones, so a later download can give different rows, different values and different counts.
This is not an error. The manifests in
`1data/` record when each table was downloaded and the date NYC Open Data gives for its last update. The build
checks each NYPD download against the portal's own count of rows for the same request, and stops if they differ.

The latest year of an NYPD source is partial unless its records reach 31 December. A table that counts by year
marks it (see `partial_year` in part B), and the figures leave it out.

---

# Part A. The open copies (`4analysis/open/`)

## `incidents.csv`

One row is one shooting incident, as NYPD's shooting table serves it. No row is dropped.

- **Key**: `incident_key`, unique.
- **Source**: NYPD, *Shootings (2006-Present)*, NYC Open Data `5ucz-vwe8` (record in
  `1data/nypd_shootings/manifest.csv`). DCP borough boundaries, release 26D (`nybb_26d`), for `boro_polygon`.
- **Written by**: `2scripts/02_build.R` (built file `3edited/incidents.rds`).
- **Missing-value rule**: applied to `boro` and to the three `*_desc` fields.

| Column | What it holds | Origin |
|---|---|---|
| `incident_key` | NYPD's key of the incident (text) | Source column `incident_key` |
| `occur_date` | the date of the incident | Source column `occur_date`, its date part |
| `year` | the year of `occur_date` | Derived from `occur_date` |
| `occur_time` | the time of the incident, `HH:MM:SS` | Source column `occur_time` |
| `occur_hour` | the hour, 0 to 23 | Derived: the first two digits of `occur_time` |
| `occur_minute` | the minute, 0 to 59 | Derived: the fourth and fifth characters of `occur_time` (`HH:MM:SS`) |
| `boro` | the borough, one of the five in upper case | Derived from `boro_recorded`: the patrol borough codes `PBXN` and `PBXS` (Bronx North and South) are read as `BRONX` |
| `boro_recorded` | the borough as NYPD serves it; can be `PBXN` or `PBXS` | Source column `boro` |
| `boro_polygon` | the borough whose DCP outline the point falls in; empty when the point is outside every outline (shoreline, piers, bridges) | Derived: the point tested against `nybb_26d`. The recorded borough is the patrol borough, so it can differ from this one |
| `precinct` | the precinct NYPD records (a whole number) | Source column `precinct` |
| `jurisdiction_code` | as the source publishes it; empty where the served value is not a number | Source column `jurisdiction_code` |
| `loc_of_occur_desc` | as the source publishes it | Source column `loc_of_occur_desc` |
| `loc_classfctn_desc` | as the source publishes it | Source column `loc_classfctn_desc` |
| `location_desc` | as the source publishes it | Source column `location_desc` |
| `x_coord_cd`, `y_coord_cd` | the point NYPD records, EPSG:2263 feet | Source columns `x_coord_cd`, `y_coord_cd`. Where those do not hold a point in the city, derived from the source's degree columns, converted and rounded to the foot (`coord_source` says which) |
| `longitude`, `latitude` | the same point in degrees | Derived from `x_coord_cd`, `y_coord_cd` |
| `coord_source` | where the point comes from: `state plane` or `portal degrees` | Derived |

The source's `latitude` and `longitude` columns are not kept: in most rows `latitude` holds longitudes and
`longitude` latitudes. The build tells the two apart by their values where it needs them.

## `victims.csv`

One row is one victim of a shooting incident. Rows that NYPD serves two or three times, identical in every
column, are kept once.

- **Key**: `victim_id`, unique. A row can lack a `victim_id`: `02_build.R` notes one row that is blank except
  for its incident key, and keeps it.
- **Source**: NYPD, *Shooting Victims (2006-Present)*, NYC Open Data `pztn-9bne` (record in
  `1data/nypd_shootings/manifest.csv`).
- **Written by**: `2scripts/02_build.R` (built file `3edited/victims.rds`).
- **Missing-value rule**: applied to `victim_id` and to the age, sex and race fields.

| Column | What it holds | Origin |
|---|---|---|
| `incident_key` | the key of the victim's incident | Source column `incident_key` |
| `victim_id` | NYPD's id of the victim (text). In the file checked, each id begins with its incident key and a hyphen | Source column `victim_id` |
| `raw_copies` | how many times NYPD served this row, identical in every column | Derived: the build keeps one row of each set of identical rows and counts the set |
| `victim_age_group` | as the source publishes it; values outside the documented groups are left as served | Source column `victim_age_group` |
| `victim_sex` | as the source publishes it | Source column `victim_sex` |
| `victim_race` | as the source publishes it | Source column `victim_race` |
| `murder` | `TRUE` when NYPD flags the victim as murdered, `FALSE` when it does not, empty otherwise | Derived from the statistical murder flag `stat_murder_flg`: `Y` is `TRUE`, `N` is `FALSE` |
| `in_incidents` | whether the incident is in `incidents` | Derived: `incident_key` looked up in `incidents` |

## `offenders.csv`

One row is one recorded offender of a shooting incident. Rows that NYPD serves two or three times, identical in
every column, are kept once.

- **Key**: `perp_id`, unique.
- **Source**: NYPD, *Shooting Offenders (2006-Present)*, NYC Open Data `gdk4-mbsv` (record in
  `1data/nypd_shootings/manifest.csv`).
- **Written by**: `2scripts/02_build.R` (built file `3edited/offenders.rds`).
- **Missing-value rule**: applied to `perp_id` and to the age, sex and race fields.

| Column | What it holds | Origin |
|---|---|---|
| `incident_key` | the key of the offender's incident | Source column `incident_key` |
| `perp_id` | NYPD's id of the offender (text). In the file checked, each id begins with its incident key and a hyphen | Source column `perp_id` |
| `raw_copies` | how many times NYPD served this row, identical in every column | Derived, as in `victims` |
| `perp_age_group` | as the source publishes it; values outside the documented groups are left as served | Source column `perp_age_group` |
| `perp_sex` | as the source publishes it | Source column `perp_sex` |
| `perp_race` | as the source publishes it | Source column `perp_race` |
| `in_incidents` | whether the incident is in `incidents` | Derived: `incident_key` looked up in `incidents` |

## `archive.csv`

One row is one row of NYPD's archived shooting table, which repeats an incident once per victim-offender pair.
The archived table is frozen at 31 December 2024. No row is dropped.

- **Key**: none. `incident_key` repeats, and no column or set of columns is meant to identify a row. (In the
  file checked, no two rows were identical in every column; the build does not test this.)
- **Source**: NYPD, *ARCHIVED_NYPD Shooting Incident Data (Historic)*, NYC Open Data `833y-fsy8` (record in
  `1data/nypd_shootings/manifest.csv`).
- **Written by**: `2scripts/02_build.R` (built file `3edited/archive.rds`).
- **Missing-value rule**: applied to `boro`, the three `*_desc` fields and the age, sex and race fields.

| Column | What it holds | Origin |
|---|---|---|
| `incident_key` | NYPD's key of the incident | Source column `incident_key` |
| `occur_date` | the date of the incident | Source column `occur_date`, its date part |
| `occur_time` | the time, `HH:MM:SS` | Source column `occur_time`; a one-digit hour (`3:00:00`, in the 2024 rows) is padded to two digits |
| `boro` | the borough | Source column `boro` |
| `precinct` | the precinct NYPD records | Source column `precinct` |
| `jurisdiction_code` | as the source publishes it; empty where the served value is not a number | Source column `jurisdiction_code` |
| `loc_of_occur_desc` | as the source publishes it | Source column `loc_of_occur_desc` |
| `loc_classfctn_desc` | as the source publishes it | Source column `loc_classfctn_desc` |
| `location_desc` | as the source publishes it | Source column `location_desc` |
| `murder` | `TRUE` or `FALSE`: NYPD's statistical murder flag | Source column `statistical_murder_flag` (`true`, `false`) |
| `perp_age_group`, `perp_sex`, `perp_race` | as the source publishes them | Source columns of the same names |
| `vic_age_group`, `vic_sex`, `vic_race` | as the source publishes them | Source columns of the same names |
| `x_coord_cd`, `y_coord_cd` | the point, EPSG:2263 feet | Source columns `x_coord_cd`, `y_coord_cd`; the thousands separators of the 2024 rows (`1,019,164`) removed |
| `portal_longitude`, `portal_latitude` | the source's degree columns, as served; can be empty | Source columns `longitude`, `latitude` |
| `year` | the year of `occur_date` | Derived from `occur_date` |
| `longitude`, `latitude` | the point in degrees | Derived from `x_coord_cd`, `y_coord_cd` |

The archive's point for an incident can differ from the point in `incidents`: `02_build.R` reports how often,
in its log.

## `murders.csv`

One row is one complaint row that NYPD serves with offence code 101 (murder and non-negligent manslaughter),
from either of two complaint tables. No row is dropped, and no row is checked for a point at a station house.

- **Key**: `cmplnt_num` with `source_table`, unique. The build allows one complaint number in both tables, so
  `cmplnt_num` alone is not the key (in the file checked it was unique too).
- **Source**: NYPD, *NYPD Complaint Data Historic*, NYC Open Data `qgea-i56i`, and *NYPD Complaint Data Current
  (Year To Date)*, `5uac-w243`: the rows with `ky_cd = 101` (record in `1data/nypd_murders/manifest.csv`). DCP
  borough boundaries, release 26D, for `boro_polygon`.
- **Written by**: `2scripts/06_murders_911_build.R` (built file `3edited/murders.rds`), from the downloads of
  `05_murders_911_download.R`.
- **Missing-value rule**: applied to every descriptive text field.

| Column | What it holds | Origin |
|---|---|---|
| `cmplnt_num` | NYPD's complaint number (text) | Source column `cmplnt_num` |
| `source_table` | `historic` (`qgea-i56i`) or `current` (`5uac-w243`) | Derived: the table the row came from |
| `occur_date` | the date the murder occurred | Source column `cmplnt_fr_dt` |
| `year` | the year of `occur_date`: the murder's year | Derived from `occur_date` |
| `before_2006` | `TRUE` for a murder that occurred before 2006; such rows stay in the file and are on no map | Derived from `year` |
| `occur_time` | the time it occurred, `HH:MM:SS` | Source column `cmplnt_fr_tm` |
| `occur_hour`, `occur_minute` | hour and minute of `occur_time` | Derived from `occur_time` |
| `occur_to_date`, `occur_to_time` | the end of the occurrence range; can be empty in every row | Source columns `cmplnt_to_dt`, `cmplnt_to_tm` |
| `rpt_date` | the date of the report | Source column `rpt_dt` |
| `rpt_year` | the year of `rpt_date` | Derived from `rpt_date` |
| `precinct` | the precinct NYPD records | Source column `addr_pct_cd` |
| `boro` | the borough | Source column `boro_nm` |
| `boro_polygon` | the borough whose DCP outline the point falls in; empty when there is no point or it is outside every outline | Derived: the point tested against `nybb_26d` |
| `patrol_boro` | as the source publishes it | Source column `patrol_boro` |
| `jurisdiction_code` | as the source publishes it | Source column `jurisdiction_code` |
| `juris_desc` | as the source publishes it | Source column `juris_desc` |
| `loc_of_occur_desc` | as the source publishes it | Source column `loc_of_occur_desc` |
| `prem_typ_desc` | as the source publishes it | Source column `prem_typ_desc` |
| `parks_nm`, `hadevelopt`, `housing_psa`, `transit_district`, `station_name` | as the source publishes them | Source columns of the same names |
| `vic_age_group`, `vic_race`, `vic_sex` | as the source publishes them | Source columns of the same names |
| `susp_age_group`, `susp_race`, `susp_sex` | as the source publishes them | Source columns of the same names |
| `x_coord_cd`, `y_coord_cd` | the point, EPSG:2263 feet; empty when the row has no usable point | Source columns `x_coord_cd`, `y_coord_cd` where they hold a point in the city; otherwise derived from the source's degree columns if they hold a point in the city |
| `longitude`, `latitude` | the point in degrees | Derived from `x_coord_cd`, `y_coord_cd` |
| `coord_source` | `state plane`, `portal degrees`, or empty (no point) | Derived |
| `portal_longitude`, `portal_latitude` | the source's degree columns, as served | Source columns `longitude`, `latitude` |

NYPD's footnote 11 to the complaint data, which the murder maps quote: "Many other offenses that were not able
to be geo-coded (for example, due to an invalid address) have been located as occurring at the police station
house within the precinct of occurrence." The footnotes are saved in
`1data/nypd_murders/NYPD_Complaint_Incident_Level_Data_Footnotes.pdf`.

## `calls_shots.csv`

One row is one entry of NYPD's 911 dispatch system (Calls for Service) with one of twenty radio codes for
shots: nineteen codes for calls about shots, and `10S4`, ShotSpotter. One event can have several rows, and rows
that share an event id are not merged. No row is dropped.

- **Key**: none. `cad_evnt_id` repeats, and no column or set of columns is meant to identify a row. (In the
  file checked, no two rows were identical in every column; the build reports such rows and keeps them.)
- **Source**: NYPD, *NYPD Calls for Service (Historic)*, NYC Open Data `d6zx-ckhd`, and *NYPD Calls for Service
  (Year to Date)*, `n2zq-pubd`: one request per radio code (record in `1data/nypd_calls/manifest.csv`). The
  codes: `10S1 10S2 10S4 10S5 10S8 10S9 24S1 24S2 24S5 24S6 24S7 24S8 24S9 34S1 34S2 34S5 34S6 34S7 34S8 34S9`.
  DCP borough boundaries, release 26D, for `boro_polygon`.
- **Written by**: `2scripts/06_murders_911_build.R` (built file `3edited/calls_shots.rds`), from the downloads
  of `05_murders_911_download.R`.
- **Missing-value rule**: applied to every descriptive text field.

| Column | What it holds | Origin |
|---|---|---|
| `cad_evnt_id` | NYPD's event id (text) | Source column `cad_evnt_id` |
| `source_table` | `historic` (`d6zx-ckhd`) or `year_to_date` (`n2zq-pubd`) | Derived: the table the row came from |
| `radio_code` | the radio code | Source column `radio_code` |
| `typ_desc` | the description that goes with the code, as the source publishes it (`SHOT SPOTTER` for `10S4`) | Source column `typ_desc` |
| `shots_group` | `shotspotter` for `10S4`, `caller` for the other nineteen codes | Derived from `radio_code` |
| `cip_jobs` | as the source publishes it | Source column `cip_jobs` |
| `create_date` | the date of the call | Source column `create_date` |
| `incident_date` | the date of the incident | Source column `incident_date` |
| `incident_time` | the time of the incident, `HH:MM:SS`; empty where blank, and where the historic table serves `1899-12-30T00:00:00.000` (a value with no time, in its 2020 rows) | Source column `incident_time` |
| `year` | the year of `incident_date` (not of `create_date`) | Derived from `incident_date` |
| `add_ts` | the time the entry was added | Source column `add_ts` |
| `disp_ts` | the dispatch time | Source column `disp_ts` |
| `arrivd_ts` | as the source publishes it; can be empty | Source column `arrivd_ts` |
| `closng_ts` | the closing time | Source column `closng_ts` |
| `precinct` | the precinct code NYPD records; the build reports a code of 0 as no precinct and keeps it | Source column `nypd_pct_cd` |
| `boro` | the borough | Source column `boro_nm` |
| `boro_polygon` | the borough whose DCP outline the point falls in; empty when there is no point or it is outside every outline | Derived: the point tested against `nybb_26d` |
| `patrol_boro` | as the source publishes it | Source column `patrl_boro_nm` |
| `x_coord_cd`, `y_coord_cd` | the point, EPSG:2263 feet; empty when the row has no usable point | Source columns `geo_cd_x`, `geo_cd_y` where they hold a point in the city; otherwise derived from the source's degree columns if they hold a point in the city |
| `longitude`, `latitude` | the point in degrees | Derived from `x_coord_cd`, `y_coord_cd` |
| `coord_source` | `state plane`, `portal degrees`, or empty (no point) | Derived |
| `portal_longitude`, `portal_latitude` | the source's degree columns, as served | Source columns `longitude`, `latitude` |

The four times (`add_ts`, `disp_ts`, `arrivd_ts`, `closng_ts`) are served without a time zone; the build reads
them as New York clock times. A clock time in the hour repeated in autumn (01:00 to 01:59 on the first Sunday
of November) is ambiguous, and the build reads such times as EST or EDT inconsistently; `06_murders_911_build.R`
reports how many rows have one.

## `nycha_dev_year.csv`

One row is one NYCHA development (by TDS number) in one Data Book edition that lists it, in the guide or on the
data pages. Only developments in scope are included (see `nycha_developments`).

- **Key**: `edition` with `tds`, unique.
- **Source**: the NYCHA Development Data Books, editions 2006 to 2025 (no 2017 edition), at
  `https://www.nyc.gov/assets/nycha/downloads/pdf/ddb/<year>ddb.pdf` (listed in
  `1data/hand/nycha_hand_saved.csv`). With the hand-saved files the build reads the PDFs; without them it reads
  the facts committed in `1data/hand/nycha_databook_*.csv`, which a build with them wrote.
- **Written by**: `2scripts/09_nycha_build.R` (built file `3edited/nycha_dev_year.rds`).

When a development is listed in two sections of one edition, the row is read from one of them: a "full
operation" page first, then another operating section, then the other sections.

| Column | What it holds | Origin |
|---|---|---|
| `edition` | the edition's year | From the edition list in `1data/hand/nycha_hand_saved.csv` |
| `edition_as_of` | the edition's year and month, `YYYY-MM` | From `edition_year` and `edition_month` of that list (read from the PDF's as-of header) |
| `tds` | the TDS number | Read from the data page's T.D.S. row, padded to three digits |
| `name` | the development's name, the same in every edition | From `nycha_developments` (`name`) |
| `guide_name` | the name the edition's guide prints; empty when the development is not in that edition's guide | Read from the guide |
| `aliases` | every name that edition's guide prints for the TDS number, joined with ` / ` | Read from the guide |
| `in_guide` | whether the edition's guide lists the development | Derived |
| `in_portfolio` | whether it is in NYCHA's portfolio in that edition: in the guide and in an operating section (`kind` is `operating` or `nondev`) | Derived. One exception: FHA Group I (TDS 209) counts in 2020 although the 2020 book leaves it off its FHA page by a misprint |
| `section` | the title of the data page the row was read from (its first line of text) | Read from the data page |
| `kind` | the class of that section: `operating`, `nondev` (non-development property), `nonnycha` (non-NYCHA developments), `converted` (to PACT or RAD), `triborough`, `vacant`, `disposed` (disposed or sold), `formerly` (formerly sponsored) | Derived from words in `section` |
| `full_op` | whether `section` is a page of developments "in full operation", except titles that also contain "NEW YORK STATE PUBLIC", "NEW YORK CITY PUBLIC", "SECTION 8 PROJECT", "LLC" or "MIXED FINANCE" | Derived from words in `section` |
| `page` | the page of the PDF the row was read from | Read from the data page |
| `borough` | the borough of the data-page column: from the page title (2019 on), else the page's BOROUGH row, else the guide; can be empty | Derived |
| `dev_borough` | the development's borough, the same in every edition | From `nycha_developments` (`borough`) |
| `apts_current` | the number of current apartments | Read from the data page row "number of current apartments" (or "units") |
| `apts_total` | the total (as-built) number of apartments | Read from the data page row "number of as-built apartments" or "total number of apartments" |
| `residents` | the population | Read from the data page row "population" or "total population" |
| `portfolio_note` | a note on the one exception to `in_portfolio`; empty otherwise | Derived |

Borough values can name two boroughs, as `BRONX/QUEENS`, for a development on a borough line.

## `nycha_developments.csv`

One row is one NYCHA development in scope: every development in an edition's guide, or in an operating section
of its data pages, in any edition from 2006 to 2025. Developments converted under PACT/RAD stay in, flagged.

- **Key**: `tds`, unique.
- **Source**: the Data Books 2006 to 2025 (as in `nycha_dev_year`); NYCHA's 2025 Data Book as a table,
  *NYCHA Development Data Book*, NYC Open Data `evjd-dqpz` (as of 1 January 2025); NYCHA's current outlines,
  *NYCHA Public Housing Developments*, `phvi-damg`; the Columbia outlines, *New York City Housing Authority
  Developments, 2011* (Columbia University Libraries); LION 26D; DCP borough and precinct outlines, release 26D.
  Records in `1data/nycha/manifest.csv` and `1data/hand/nycha_hand_saved.csv`.
- **Written by**: `2scripts/09_nycha_build.R` (built file `3edited/nycha_developments.rds`).

"The 2025 table" below is `evjd-dqpz`. Where it lacks a value, the build takes the latest value printed on the
data pages ("the data pages").

| Column | What it holds | Origin |
|---|---|---|
| `tds` | the TDS number | Derived: the TDS numbers in scope |
| `name` | the development's name | The 2025 table's `development`, else the name in the latest guide that lists it |
| `aliases` | every name the latest guide prints for it, joined with ` / `; empty if never in a guide | Read from the guide |
| `borough` | the borough; can name two, as `BRONX/QUEENS` | The 2025 table's `borough`, else the data pages, else the guide |
| `ctds` | the consolidated TDS number | The 2025 table's `consolidated_tds_`, else the guide, else the data pages |
| `program` | as the source publishes it | The 2025 table's `program`, else the data pages' PROGRAM row |
| `senior` | as the source publishes it; `""` where the 2025 table's cell is blank, empty where the table lacks the development | The 2025 table's `senior_development`, as served |
| `private_mgmt` | as the source publishes it; `""` and empty as in `senior` | The 2025 table's `private_management`, as served |
| `opened` | the completion date | The 2025 table's `completion_date`, else the data pages' COMPLETION DATE (a two-digit year read as 19yy, or 20yy if 05 or below) |
| `years_open_2025` | years from `opened` to 31 December 2025, one decimal | Derived: days divided by 365.25 |
| `years_open_at_end` | years from `opened` to the end of its record, one decimal | Derived: to `event_date` (or 31 December of the last year of `exit_period`) for a development that left other than by PACT/RAD; to 31 December 2025 otherwise |
| `first_edition`, `last_edition` | the first and last editions, 2006 to 2025, that list it in the guide or in an operating, non-development or non-NYCHA section | Derived from `nycha_dev_year` |
| `status` | its status at the end of the record: its `exit_type` if it left; otherwise `NYCHA public housing (2025)`, `NYCHA non-development property (2025)` or `non-NYCHA mixed-finance development (2025)`, from the 2025 edition | Derived |
| `exit_period` | for a development that left: the year of the last edition that lists it as NYCHA's; by the build's rule it left during that year. Where the next edition came more than a year later, a span (`2016-2017`: there is no 2017 edition). Empty otherwise | Derived from `nycha_dev_year` |
| `exit_type` | how it left: `converted to PACT/RAD`, `transferred to Triborough Preservation LLC (Section 8)`, `disposed or sold`, `vacated for redevelopment`, `no longer NYCHA-sponsored`; empty if it did not | Derived: the section that lists it in the first later edition; `converted to PACT/RAD` when the 2025 table gives a transfer date |
| `event_date` | the date of the event, as text: a date, a year, or `not stated`; for PACT/RAD the transfer date | From a table typed in `09_nycha_build.R` from NYCHA's notes in the Data Books (and news reports where a Data Book is silent on a demolition); for PACT/RAD, the 2025 table's `rad_transferred_date` |
| `what_happened` | what happened, in a sentence | As `event_date` |
| `demolished` | `yes`, `partly`, `no` (the note says the buildings were rehabilitated; for PACT/RAD, the buildings stay) or `not stated` | As `event_date` |
| `event_source` | the sources of the four columns above | As `event_date` |
| `rad_date` | the PACT/RAD transfer date, also for developments converted during 2025 (still in the January 2025 guide) | The 2025 table's `rad_transferred_date` |
| `apartments` | the total (as-built) apartments in the last edition that gives a figure | From `nycha_dev_year` (`apts_total`) |
| `apartments_edition` | the edition of `apartments` | Derived |
| `residents` | the population in the last edition that gives a figure | From `nycha_dev_year` (`residents`) |
| `residents_edition` | the edition of `residents` | Derived |
| `res_buildings` | the number of residential buildings | The 2025 table's `number_of_residential_bldgs`, else the data pages |
| `stories` | the number of stories, as text (can be a range, written with an en dash or a hyphen, as `4–5` or `4-5`) | The 2025 table's `number_of_stories`, else the data pages |
| `acres` | the area in acres | The 2025 table's `acres`, else the data pages |
| `area_sqft` | the area in square feet | The 2025 table's `total_area_sq_ft`, else `acres` x 43,560 |
| `density` | as the source publishes it | The 2025 table's `density`, else the data pages' DENSITY row |
| `community_district` | the community district number within the borough | The 2025 table's `community_distirct` (the source's spelling), else the last number of the data pages' COMMUNITY DISTRICT row |
| `streets` | the streets listed as its location, joined with ` | ` (a blank street in the middle leaves an empty part) | The 2025 table's `location_street_a` to `_d`, else the data pages' LOCATION lines |
| `fp_source` | where its location comes from: `current outline (phvi-damg)`, `Columbia 2011 outline`, `street crossing (LION), no outline`; empty when it has none | Derived, in that order: NYCHA's current outline by TDS number, Columbia's 2011 outline by TDS number, else a LION node where two of its listed streets cross, kept only if a street there lies in its community district |
| `pt_x`, `pt_y` | its point, EPSG:2263 feet; empty when it has no location | Derived: a point inside the outline; for a Columbia outline, the committed point of `1data/hand/nycha_columbia_points.csv` (to 0.1 ft); for a street crossing, the LION node |
| `pt_boro` | the borough whose DCP outline the point falls in | Derived from the point and `nybb_26d`. Marble Hill (TDS 049) is listed in the Bronx and falls in Manhattan's outline |
| `precinct` | the 2026 precinct the point falls in | Derived from the point and `nypp_26d` |

## `nycha_stated_totals.csv`

One row is one borough summary page of one Data Book edition (2016 on), giving NYCHA's own totals for that
borough. The editions of 2006 to 2015 have no borough pages and no row here.

- **Key**: `edition` with `boro`, unique; every row has a borough.
- **Source**: the Data Books 2006 to 2025 (as in `nycha_dev_year`).
- **Written by**: `2scripts/09_nycha_build.R` (built file `3edited/nycha_stated_totals.rds`).

| Column | What it holds | Origin |
|---|---|---|
| `edition` | the edition's year | From the edition list |
| `intro_developments` | the number of developments the introduction states (2020 on); empty before | Read from the introduction ("N developments") |
| `boro` | the borough of the summary page | Read from the page |
| `n_dev` | the number of developments the page states | Read from "# of Developments:" |
| `cur_units` | the number of current units or apartments the page states | Read from "# of Current Units:" or "# of Current Apartments:" |
| `pop` | the population the page states | Read from "Population:" |

## `nycha_footprints.gpkg`

One row is one development with an outline: NYCHA's current outline, or a Columbia 2011 outline. Shapes are
MULTIPOLYGON, EPSG:2263.

The file differs with and without the hand-saved NYCHA files. With them, it holds NYCHA's current outlines and
the Columbia outlines. Without them (a fresh clone), it holds NYCHA's current outlines only: the developments
placed from Columbia's outlines are then placed by the committed points and have no row here.

- **Key**: `tds`, unique.
- **Source**: *NYCHA Public Housing Developments*, NYC Open Data `phvi-damg`; the Columbia outlines (with the
  hand-saved files).
- **Written by**: `2scripts/09_nycha_build.R` (built file `3edited/nycha_footprints.rds`).

| Column | What it holds | Origin |
|---|---|---|
| `tds` | the TDS number | As in `nycha_developments` |
| `name` | the development's name | As in `nycha_developments` |
| `fp_source` | `current outline (phvi-damg)` or `Columbia 2011 outline` | As in `nycha_developments` |
| `area_sqft` | the outline's area in square feet | Derived: measured in EPSG:2263 |
| `geometry` | the outline, repaired where invalid | Source: `phvi-damg` by `tds_num`, or Columbia's outline by `TDS_NUM` |

## `shotspotter_zones_2022.gpkg`

One row is one ShotSpotter coverage zone of 2022, traced from a map in audit FP23-074A, on land. A zone is one
closed network of the map's marker lines, so one zone can cross a borough line. The trace is approximate.
Shapes are MULTIPOLYGON, EPSG:2263; the layer is named `zones`.

- **Key**: `zone_id`, unique.
- **Source**: audit FP23-074A, Map III (report p. 19, PDF page 24), saved in `1data/shotspotter/FP23-074A.pdf`
  (record in `1data/shotspotter/manifest.csv`). The map's dots are matched to the 2022 points of the archived
  shooting table (`833y-fsy8`) to place it on the city grid. Hand-read points and judgements in
  `1data/hand/map3_*.csv`. Land from DCP borough boundaries, release 26D.
- **Written by**: `2scripts/11_maps_shotspotter.R` (as a GeoPackage, `3edited/shotspotter_zones_2022.gpkg`).
  The header of that script lists each step of the trace.

| Column | What it holds | Origin |
|---|---|---|
| `zone_id` | the zone's number | Derived |
| `component` | the number of the network of marker lines the zone was traced from, as in the fit file `3edited/shotspotter_map3_fit.rds` | Derived |
| `sqmi_land` | the zone's area on land, in square miles | Derived: measured in EPSG:2263 |
| `borough` | the borough whose DCP outline holds a point inside the zone | Derived |
| `x`, `y` | that point inside the zone, EPSG:2263 feet | Derived |
| `geom` | the zone's outline, clipped to land | Derived: the traced outline moved onto the city grid |

## `streets_federal_rule.gpkg`

One row is one current record (no end date) of NYSDOT's functional class layer in the five boroughs, with
class 11, 12 or 14: principal arterial and above. Shapes are MULTILINESTRING, EPSG:2263; the layer is named
`streets`.

- **Key**: none. No id column is kept, and some rows repeat another row in every column, shape included: the
  source stores some stretches of road more than once (see `map_major_streets_summary.csv`).
- **Source**: NYSDOT, Functional Class map service, layer 1
  (`https://gisportalny.dot.ny.gov/hostingny/rest/services/FunctionalClass/MapServer/1`), saved in
  `1data/street_functional_class/` with its `manifest.csv`. The five boroughs are selected by the layer's own
  `MUNICIPALITY_DESC`.
- **Written by**: `2scripts/04_maps_stations_streets.R` (as a GeoPackage, `3edited/streets_federal_rule.gpkg`).

The build fetches the layer on each fresh run, as NYSDOT serves it that day, and compares every file with the
copy saved on 2026-12-20; a difference is reported in the log, and the build goes on. If NYSDOT cannot be reached
and no copy is saved, `04` writes no federal-rule file, `14_open_files.R` writes no copy of it, and the runner's
last line says the build is without the federal rule.

| Column | What it holds | Origin |
|---|---|---|
| `SEGMENT_NAME` | the segment's name, as the source publishes it; can be empty | Source column `SEGMENT_NAME` |
| `FUNC_CLASS` | the functional class: 11 Principal Arterial Interstate, 12 Principal Arterial Expressway, 14 Principal Arterial Other (the layer's legend) | Source column `FUNC_CLASS` |
| `draw_class` | `Interstate or expressway` (11, 12) or `Other principal arterial` (14) | Derived from `FUNC_CLASS` |
| `major_class` | `interstate (11)`, `expressway (12)` or `other principal arterial (14)` | Derived from `FUNC_CLASS` |
| `boro` | the borough, in upper case | Source column `MUNICIPALITY_DESC` |
| `miles` | the length in miles | Derived: the shape's length in feet divided by 5,280 |
| `geom` | the segment | Source geometry, served in degrees and converted to EPSG:2263 |

## `streets_truck_rule.gpkg`

One row is one LION segment of the roadbed view (`RB_Layer` B or R) that is a highway or a designated truck
route. A segment on a borough line is stored once per borough. Shapes are MULTILINESTRING, EPSG:2263 (LION's
curved segments turned into lines); the layer is named `streets`. Truck routes come first, then highways.

This is the other of the two street rules `04_maps_stations_streets.R` compares. The federal rule
(`streets_federal_rule.gpkg`) is the one the author chose for the Midblock map.

- **Key**: none. No id column is kept, and some rows repeat another row in every column, shape included: the
  source stores some stretches of road more than once (see `map_major_streets_summary.csv`).
- **Source**: DCP, LION release 26D (`nyclion_26d`), record in `1data/street_centerline/manifest.csv`.
- **Written by**: `2scripts/04_maps_stations_streets.R` (as a GeoPackage, `3edited/streets_truck_rule.gpkg`).

| Column | What it holds | Origin |
|---|---|---|
| `Street` | the street name, as the source publishes it | Source column `Street` |
| `draw_class` | `Highway` or `Truck route` | Derived from `major_class` |
| `major_class` | `highway` (`RW_TYPE` 2), else `truck route, through` (`TRUCK_ROUTE_TYPE` 3) or `truck route, local` (`TRUCK_ROUTE_TYPE` 2) | Derived from `RW_TYPE` and `TRUCK_ROUTE_TYPE` |
| `boro` | the borough | Derived from LION's `LBoro` and `RBoro`: both sides agree, or the one side that is set |
| `miles` | the length in miles | Derived: the shape's length in feet divided by 5,280 |
| `geom` | the segment | Source geometry |

A truck route is a regulatory designation by NYC's Department of Transportation, not a measure of a street's
width.

---

# Part B. The tables (`4analysis/Tables/`)

**Partial year.** In the tables counted by year, the latest year is partial unless its records reach
31 December. `partial_year` is `TRUE` for that year, and `note` gives its first and last dates. The figures
leave it out.

## `build_diagnostics.csv`

One row is one check that `02_build.R` ran on the four shooting tables.

- **Key**: `check`, unique in the file.
- **Source**: the four NYPD shooting tables (`5ucz-vwe8`, `pztn-9bne`, `gdk4-mbsv`, `833y-fsy8`) and DCP borough
  boundaries, release 26D.
- **Written by**: `2scripts/02_build.R`. It writes the table even when a check fails; it then writes no built
  file.

| Column | What it holds |
|---|---|
| `check` | what was checked |
| `value` | the value found, as text |
| `pass` | `TRUE` passed, `FALSE` failed, empty: reported, with no rule |
| `note` | more detail |

All four columns are derived by the script.

## `map_incidents_by_year_boro.csv`

One row is one year: the shooting incidents of that year by borough. These are the counts behind the shooting
maps of `03_maps.R`.

- **Key**: `year`, unique.
- **Source**: `incidents` (`5ucz-vwe8`).
- **Written by**: `2scripts/03_maps.R`.

| Column | What it holds | Origin |
|---|---|---|
| `year` | the year of `occur_date` | `incidents.year` |
| `partial_year` | whether the year is partial | Derived |
| `Bronx`, `Brooklyn`, `Manhattan`, `Queens`, `Staten Island` | incidents by borough | Derived: incidents counted by `incidents.boro` |
| `citywide` | all incidents of the year | Derived: the sum of the five |
| `note` | for a partial year, its first and last dates | Derived |

## `map_stations.csv`

One row is one precinct station house, one per precinct, at its current location.

- **Key**: `precinct`, unique.
- **Source**: DCP Facilities Database, NYC Open Data `67g2-p84d`, its rows of type POLICE STATION, matched to
  precincts by name; for the precincts without a match, and for the 22nd, 33rd, 40th and 49th, the address on
  the precinct's NYPD page (read by hand, in `1data/hand/stations_filled_by_hand.csv` and
  `stations_nypd_pages_all.csv`), placed with DCP's GeoSearch geocoder (`geosearch.planninglabs.nyc`). DCP
  precinct outlines, release 26D. Records in `1data/facilities/manifest.csv`.
- **Written by**: `2scripts/04_maps_stations_streets.R`.

| Column | What it holds | Origin |
|---|---|---|
| `precinct` | the precinct number | From the name in the Facilities Database, or from the NYPD page file |
| `name` | the station house's name | Facilities `facname`, or the NYPD page's name |
| `address` | its address and borough | Facilities `address` and `boro`, or the NYPD page's address and borough |
| `x`, `y` | its point, EPSG:2263 feet, to 0.1 ft | Facilities `xcoord`, `ycoord`, or the GeoSearch answer converted |
| `source` | a sentence naming the source of the row | Derived |
| `inside_own_precinct` | whether the point falls inside its own precinct's outline | Derived, with `nypp_26d` |
| `placed_by` | `Facilities point`, `page address` (GeoSearch placed the page's address) or `place name` (GeoSearch placed the city's name for the station house, where it cannot place the address) | Derived |
| `in_precinct` | the precincts whose outline the point falls in, separated by spaces | Derived, with `nypp_26d` |
| `ft_from_own_precinct` | the distance in feet from the point to its own precinct's outline (0 inside) | Derived |
| `source_url` | the address of the source row or page | Derived |
| `nypd_page_address` | for a station placed by the Facilities Database: the address on its NYPD page; empty otherwise | From `stations_nypd_pages_all.csv` |
| `ft_facdb_to_page_geocode` | for those stations: the distance in feet from the Facilities point to GeoSearch's point for the NYPD page address, where GeoSearch matched it; empty otherwise | Derived |
| `replaced_facdb_name`, `replaced_facdb_address` | for the 22nd, 33rd, 40th and 49th: the Facilities row the page address replaced | Facilities `facname`, `address` |
| `replaced_facdb_x`, `replaced_facdb_y` | that row's point, EPSG:2263 feet | Facilities `xcoord`, `ycoord` |
| `replaced_ft` | the distance in feet between the replaced point and the point used | Derived |

## `map_major_streets_summary.csv`

One row is one street rule, class and borough: the stretches of road and miles of the street layer. Each rule
has a row for each class, a row for all classes (`all major`), and a `Citywide` row for each.

Each stretch of road (one shape, in either direction) counts once in each row (the author's choice of
2026-12-29), although the
sources store some stretches more than once. In LION these are special-address records (the same segment
again for a landmark or campus along it), a segment under a second street name, a segment stored again for a
second address range, stacked roads at the same place (such as an expressway over a boulevard, or the two
decks of a bridge) and stretches on a borough line. In NYSDOT's layer they are two routes that share a road
(such as I-95 and US-1). A stretch on a borough line counts in each borough and once citywide, so the borough
rows can sum to more than the `Citywide` row. `all major` sums the classes, so stacked roads of two classes
count in both. The layers themselves keep every record as the source stores it.

- **Key**: `rule` with `class` and `borough`, unique.
- **Source**: the two street layers, `streets_truck_rule` (LION 26D) and `streets_federal_rule` (NYSDOT).
- **Written by**: `2scripts/04_maps_stations_streets.R`. Without the NYSDOT layer, the table holds the truck
  rule only.

| Column | What it holds | Origin |
|---|---|---|
| `rule` | the rule, in a sentence | Derived |
| `class` | the class (`major_class` of the layer), or `all major` | Derived |
| `borough` | the borough, or `Citywide` | From the layer's `boro` |
| `segments` | the number of stretches of road (distinct shapes) | Derived |
| `miles` | their length in miles, to 0.1 mile | Derived: the sum of `miles`, each stretch once |
| `note` | on the `Citywide` rows, how the rule counts | Derived |

The notes say how each rule counts: each stretch once per class and borough, and for the truck rule, each
carriageway of a divided road.

## `map_murders_by_year_boro.csv`

One row is one year of occurrence: the rows of `murders` that occurred that year, by borough, and how many are
mapped. Years before 2006 are in the table and on no map.

- **Key**: `year`, unique. If any row of `murders` had no date, the table would have one more row with an empty
  `year`.
- **Source**: `murders` (`qgea-i56i`, `5uac-w243`).
- **Written by**: `2scripts/07_murders_911_maps.R`.

| Column | What it holds | Origin |
|---|---|---|
| `year` | the year of occurrence | `murders.year` |
| `in_maps` | whether the year is on the maps (2006 to 2025) | Derived |
| `partial_year` | whether the year is partial | Derived |
| `Bronx`, `Brooklyn`, `Manhattan`, `Queens`, `Staten Island` | rows by borough | Derived: rows counted by `murders.boro` |
| `borough_missing` | rows with no borough | Derived |
| `all_rows` | all rows of the year | Derived |
| `no_point` | rows without a point | Derived |
| `mapped` | rows drawn on the maps: in a map year and with a point | Derived |
| `distinct_points` | the distinct points among the year's rows with a point | Derived |
| `note` | notes on the year: before 2006, the last map year, a partial year | Derived |

## `map_calls_by_year_boro.csv`

One row is one year of the incident date: the rows of `calls_shots` with the nineteen caller codes
(`shots_group` is `caller`), by borough, and how many are mapped. One row of the dispatch system is one row
here, not one call.

- **Key**: `year`, unique (and one more row with an empty `year` if any row had no date).
- **Source**: `calls_shots` (`d6zx-ckhd`, `n2zq-pubd`).
- **Written by**: `2scripts/07_murders_911_maps.R`.

| Column | What it holds | Origin |
|---|---|---|
| `year` | the year of the incident date | `calls_shots.year` |
| `in_maps` | whether the year is on the maps (2018 to 2025) | Derived |
| `partial_year` | whether the year is partial | Derived |
| `Bronx`, `Brooklyn`, `Manhattan`, `Queens`, `Staten Island` | rows by borough | Derived: rows counted by `calls_shots.boro` |
| `borough_missing` | rows with no borough | Derived |
| `all_rows` | all rows of the year | Derived |
| `no_point` | rows without a point | Derived |
| `mapped` | rows drawn on the maps: in a map year and with a point | Derived |
| `distinct_points` | the distinct points among the year's rows with a point | Derived |
| `note` | for a partial year, its first and last dates | Derived |

## `map_shotspotter_by_year_boro.csv`

One row is one year of the incident date: the rows of `calls_shots` with radio code `10S4` (`shots_group` is
`shotspotter`), by borough, and how many are mapped. These are NYPD dispatch rows, not the vendor's alerts.

- **Key**: `year`, unique (and one more row with an empty `year` if any row had no date).
- **Source**: `calls_shots` (`d6zx-ckhd`, `n2zq-pubd`).
- **Written by**: `2scripts/07_murders_911_maps.R` (not by `11_maps_shotspotter.R`).

| Column | What it holds | Origin |
|---|---|---|
| `year` | the year of the incident date | `calls_shots.year` |
| `in_maps` | whether the year is on the maps (2018 to 2025) | Derived |
| `partial_year` | whether the year is partial | Derived |
| `Bronx`, `Brooklyn`, `Manhattan`, `Queens`, `Staten Island` | rows by borough | Derived: rows counted by `calls_shots.boro` |
| `borough_missing` | rows with no borough | Derived |
| `all_rows` | all rows of the year | Derived |
| `no_point` | rows without a point | Derived |
| `mapped` | rows drawn on the maps: in a map year and with a point | Derived |
| `distinct_points` | the distinct points among the year's rows with a point | Derived |
| `note` | for a partial year, its first and last dates | Derived |

## `nycha_developments.csv`

One row is one NYCHA development in scope, as in the open copy `nycha_developments`, with fewer columns, some
renamed. Rows are sorted by borough, then name.

Written in every build, with or without the hand-saved NYCHA files: it reads only files that `09` builds alike either way.

- **Key**: `tds`, unique.
- **Source**: as `nycha_developments` (part A).
- **Written by**: `2scripts/10_nycha_maps.R`.

"As in `nycha_developments`" below means the column of that name in the open copy (part A), unchanged.

| Column | What it holds | Origin |
|---|---|---|
| `tds` | as in `nycha_developments` | `tds` |
| `name` | as in `nycha_developments` | `name` |
| `aliases` | as in `nycha_developments` | `aliases` |
| `borough` | as in `nycha_developments` | `borough` |
| `status` | as in `nycha_developments` | `status` |
| `opened` | as in `nycha_developments` | `opened` |
| `years_open_2025` | as in `nycha_developments` | `years_open_2025` |
| `years_open_at_end` | as in `nycha_developments` | `years_open_at_end` |
| `decade` | the decade opened: `before 1950`, `1950s`, `1960s`, `1970s`, `1980 and later`; empty without `opened` | Derived from the year of `opened` |
| `apartments` | as in `nycha_developments` | `apartments` |
| `apartments_edition` | as in `nycha_developments` | `apartments_edition` |
| `residents` | as in `nycha_developments` | `residents` |
| `residents_edition` | as in `nycha_developments` | `residents_edition` |
| `res_buildings` | as in `nycha_developments` | `res_buildings` |
| `stories` | as in `nycha_developments` | `stories` |
| `acres` | as in `nycha_developments` | `acres` |
| `density` | as in `nycha_developments` | `density` |
| `program` | as in `nycha_developments` | `program` |
| `senior` | as in `nycha_developments`, `""` and empty included | `senior` |
| `private_mgmt` | as in `nycha_developments`, `""` and empty included | `private_mgmt` |
| `pact_rad_date` | the PACT/RAD transfer date | `rad_date` |
| `exit_period` | as in `nycha_developments` | `exit_period` |
| `what_happened` | as in `nycha_developments` | `what_happened` |
| `demolished` | as in `nycha_developments` | `demolished` |
| `event_date` | as in `nycha_developments` | `event_date` |
| `source` | the sources of the exit columns | `event_source` |
| `first_edition` | as in `nycha_developments` | `first_edition` |
| `last_edition` | as in `nycha_developments` | `last_edition` |
| `precinct_2026` | the 2026 precinct the point falls in | `precinct` |
| `location_source` | where its location comes from | `fp_source` |
| `x_ft`, `y_ft` | the point, EPSG:2263, rounded to the foot | `pt_x`, `pt_y` |
| `bordering_streets` | the streets listed as its location | `streets` |

## `nycha_by_boro.csv`

One row is one borough and decade opened: the developments standing in 2025, their apartments and residents.
"Standing in 2025" means NYCHA's portfolio in January 2025 (`status` is `NYCHA public housing (2025)`) and the
developments converted under PACT/RAD before then (`status` is `converted to PACT/RAD`). Each borough also has a
row for all decades.

Written in every build, with or without the hand-saved NYCHA files: it reads only files that `09` builds alike either way.

- **Key**: `borough` with `decade_opened`, unique.
- **Source**: `nycha_developments`.
- **Written by**: `2scripts/10_nycha_maps.R`.

| Column | What it holds | Origin |
|---|---|---|
| `borough` | the borough; can name two | `nycha_developments.borough` |
| `decade_opened` | the decade opened (as `decade` in the table `nycha_developments`), or `all` | Derived from `opened` |
| `developments` | the number of developments | Derived |
| `apartments` | their apartments | Derived: the sum of `apartments` |
| `residents` | their residents | Derived: the sum of `residents`, missing values left out |
| `share_of_city_apartments` | `apartments` as a share of the apartments of every standing development, to 4 decimals | Derived |
| `note` | a sentence saying what the rows count | Derived |

## `nycha_by_year_boro.csv`

One row is one Data Book edition and borough: NYCHA's developments, units and residents by two definitions,
beside the totals NYCHA states.

- **Full operation**: the developments on the book's "in full operation" pages, by the page's borough. NYCHA's
  own borough totals use this definition.
- **Portfolio**: every development in the edition's guide and in an operating section, by the development's
  borough.

Written in every build, with or without the hand-saved NYCHA files: it reads only files that `09` builds alike either way.

- **Key**: `edition` with `borough`, unique; every row has a borough.
- **Source**: `nycha_dev_year` and `nycha_stated_totals` (the Data Books).
- **Written by**: `2scripts/10_nycha_maps.R`.

| Column | What it holds | Origin |
|---|---|---|
| `edition` | the edition's year | `nycha_dev_year.edition` |
| `borough` | the borough; can name two | `nycha_dev_year.borough` (full operation), `dev_borough` (portfolio), `nycha_stated_totals.boro` |
| `fullop_developments` | full operation: developments | Derived: rows of `nycha_dev_year` with `full_op` |
| `fullop_current_units` | full operation: current apartments | Derived: the sum of `apts_current` |
| `fullop_residents` | full operation: residents | Derived: the sum of `residents` |
| `portfolio_developments` | portfolio: developments | Derived: rows of `nycha_dev_year` with `in_portfolio` |
| `portfolio_current_units` | portfolio: current apartments | Derived: the sum of `apts_current` |
| `portfolio_residents` | portfolio: residents | Derived: the sum of `residents` |
| `stated_developments` | NYCHA's stated number of developments (2016 on) | `nycha_stated_totals.n_dev` |
| `stated_current_units` | NYCHA's stated current units (2016 on) | `nycha_stated_totals.cur_units` |
| `edition_as_of` | the edition's year and month | `nycha_dev_year.edition_as_of` |
| `diff_developments` | `fullop_developments` less `stated_developments` | Derived |
| `diff_units` | `fullop_current_units` less `stated_current_units` | Derived |
| `note` | notes on the table: no 2017 edition; the editions whose stated totals differ from the book's listings; FHA Group I in 2020 | Derived |

Sums leave out missing values.

## `nycha_exits.csv`

One row is one development that left NYCHA in 2006 to 2025 (its `exit_type` is set), with when, how and the
source. Rows are sorted by `last_listed`, then name.

Written in every build, with or without the hand-saved NYCHA files: it reads only files that `09` builds alike either way.

- **Key**: `tds`, unique.
- **Source**: `nycha_developments`.
- **Written by**: `2scripts/10_nycha_maps.R`.

| Column | What it holds | Origin |
|---|---|---|
| `tds`, `name`, `borough` | as in `nycha_developments` | `nycha_developments` |
| `last_listed` | as `exit_period` | `exit_period` |
| `exit_type`, `event_date`, `what_happened`, `demolished` | as in `nycha_developments` | `nycha_developments` |
| `source` | as `event_source` | `event_source` |
| `apartments` | as in `nycha_developments` | `nycha_developments` |

## `map_shotspotter_launch_counts.csv`

One row is one year: the shooting incidents of that year inside and outside the 14 precincts where ShotSpotter
launched in 2015, by the precinct NYPD records for each incident.

- **Key**: `year`, unique.
- **Source**: `incidents` (`5ucz-vwe8`); the list of launch precincts from audit FP23-074A (report p. 16), in
  `1data/hand/launch_precincts_2015.csv`.
- **Written by**: `2scripts/11_maps_shotspotter.R`.

| Column | What it holds | Origin |
|---|---|---|
| `year` | the year of `occur_date` | `incidents.year` |
| `partial_year` | whether the year is partial | Derived |
| `incidents` | all incidents of the year | Derived |
| `inside_launch` | incidents whose recorded precinct is a launch precinct | Derived from `incidents.precinct` |
| `outside_launch` | incidents whose recorded precinct is another precinct | Derived: `incidents` less `inside_launch` less `no_precinct` |
| `no_precinct` | incidents with no recorded precinct | Derived |
| `share_inside` | `inside_launch` as a share of `inside_launch` plus `outside_launch`, a fraction to 4 decimals | Derived |
| `note` | for a partial year, its first and last dates | Derived |

## `map_shotspotter_heat_shares.csv`

One row is one police precinct and one year, from 2006 to the latest year: the precinct's shooting incidents as
a share of the year's citywide incidents. Each incident is placed in a precinct by its point, in the 2026
precinct outlines, not by the precinct NYPD records. A precinct with no incident in a year has a row with 0.

- **Key**: `precinct` with `year`, unique.
- **Source**: `incidents` (`5ucz-vwe8`); DCP precinct outlines, release 26D; the list of launch precincts, as
  above.
- **Written by**: `2scripts/12_maps_shotspotter_heat.R`.

| Column | What it holds | Origin |
|---|---|---|
| `precinct` | the 2026 precinct | From `nypp_26d` |
| `year` | the year of `occur_date` | `incidents.year` |
| `partial_year` | whether the year is partial | Derived |
| `launch_precinct` | whether the precinct is one of the 14 launch precincts | Derived |
| `incidents` | incidents whose point falls in the precinct | Derived from `x_coord_cd`, `y_coord_cd` |
| `citywide` | all incidents of the year | Derived |
| `share_pct` | `incidents` as a percent of `citywide`, to 4 decimals | Derived |
| `note` | for a partial year, its first and last dates | Derived |

## `precincts_25a_26d.csv`

One row is one police precinct in either of two DCP releases, 25A (2025) and 26D (the one the maps use): whether
its outline differs between them, and by how much. It describes where the outlines differ, not why.

- **Key**: `precinct`, unique.
- **Source**: DCP police precincts, releases 25A (`nypp_25a`) and 26D (`nypp_26d`); record in
  `1data/precinct_boundaries/manifest.csv`.
- **Written by**: `2scripts/13_precincts_25a_26d.R`.

| Column | What it holds | Origin |
|---|---|---|
| `precinct` | the precinct number | Source column `Precinct` |
| `in_25a`, `in_26d` | whether the release has the precinct | Derived |
| `valid_25a`, `valid_26d` | whether the outline as served is a valid polygon (an invalid one is repaired before areas are measured) | Derived |
| `same_vertices` | whether the two outlines as served have exactly the same vertices, in the same order | Derived |
| `sqmi_25a`, `sqmi_26d` | the area in square miles | Derived: measured in EPSG:2263 |
| `area_change_sqmi` | the 26D area less the 25A area | Derived |
| `differ_sqmi` | the area inside one outline and not the other, in square miles | Derived |
| `differ_share` | `differ_sqmi` as a share of the 26D area | Derived |
| `max_shift_ft` | the largest distance in feet from a vertex of either outline to the other outline's edge; a lower bound, which can fall short of the true largest shift where an edge is long | Derived |

No threshold is applied: `same_vertices` says whether anything differs, and the other columns say how much.
