# Midblock: guide for coding agents

Midblock maps New York City police records: shootings, murders, 911 dispatch rows about shots and ShotSpotter dispatch
jobs, with public housing, street and ShotSpotter coverage layers. This repository holds the R build behind the maps.
It downloads public sources and rebuilds the record files and summary tables. It is an independent project, not
affiliated with NYPD or the City of New York.

## Rules

1. **Describe before estimating.** Give counts, dates, units and missing values first. The build estimates nothing and
   makes no claim about effects. If the user asks for an estimate, state the design and its assumptions, and keep it
   apart from the build.
2. **Give every file a source.** Each download has a manifest row with at least its address and the time it was
   fetched. Most rows also give the number of rows or a checksum. For anything you add, record all four. Never present
   a number without naming the file it came from.
3. **Never edit raw data.** Do not change, fill in or hand-correct anything in `1data/`, including `1data/hand/` and
   the manifests. The one exception is a refresh, and only when the user asks for it: delete a source's files together
   with their manifest rows, as the script's header says, so that the build fetches them again.
4. **Report differences instead of hiding them.** Never loosen, skip or delete a check to make a build pass. Quote a
   failure word for word.
5. **Commit nothing that is built or downloaded.** Git ignores `1data/` (except `1data/hand/`), `3edited/`, `3logs/`
   and `4analysis/`. Never force-add them.
6. **Do not work around a site that refuses scripts.** Say what was refused, and stop there.

## Layout

| Path | What it holds |
|---|---|
| `2scripts/` | the build: `00_run_all.R` runs `01` to `14` in order |
| `1data/hand/` | hand-built inputs, in git |
| `1data/` (the rest) | downloads as served, with a `manifest.csv` in each folder |
| `3edited/` | built files as the scripts use them (`.rds`, `.gpkg`) |
| `3logs/` | `00_run_all.log`, and one log per script |
| `4analysis/open/` | the built files as CSV and GeoPackage |
| `4analysis/Tables/`, `4analysis/Figures/` | summary tables, and maps as pictures and animations |
| `5docs/data_guide.md` | every built file and table: what one row is, key, columns, source, script |
| `5docs/script_map.md` | what each script does, method notes, the hand-built files |
| `5docs/prompts/check.md` | the prompt for rebuilding and checking the work |

Before using a file, read the data guide's opening sections (terms, coordinates, CSV conventions) and its section on
that file. Read a script's header before running or changing the script.

## Build

```sh
Rscript 2scripts/00_run_all.R             # everything
Rscript 2scripts/00_run_all.R --from 05   # from script 05, once 01 to 04 have run
```

- Run from the repository root. `README.md` has the setup: R 4.5.2 and ten packages at listed versions.
- On Windows `Rscript` may not be on the path. Look in `C:\Program Files\R\`.
- With the downloads in place, the build took 6 to 9 minutes on the author's computer. A first run also downloads
  about 290 MB. Run it in the background or with a long timeout, and follow `3logs/00_run_all.log`.
- Run one build at a time in a clone.
- The build fetches from `data.cityofnewyork.us`, `s-media.nyc.gov`, `geosearch.planninglabs.nyc`,
  `gisportalny.dot.ny.gov` and `comptroller.nyc.gov`. It needs no key. If your environment blocks a server, report
  that as a limit of the environment, not a fault in the build.
- A file already downloaded is read again, not fetched, so running a failed build again uses the same files.

**Success** is the last line of `3logs/00_run_all.log`: `build finished in ... every script ran and every check
passed`. Three cautions:

- Check the exit status too, and that the log's first line has this run's time. A run that stops at once, for example
  because a package is missing, leaves the last run's log in place.
- The first line must say `from script 01_download.R`. After `--from NN` the last line reads the same, but only the
  later scripts ran.
- A log with neither that line nor `FAILED` belongs to a build that is still running or stopped early.

Read the last line to its end, because it also names what was left out:

- `(without the hand-saved NYCHA files: 10 made its tables, not its maps)` is normal in a fresh clone. Two NYCHA
  sources were saved by hand and are not in git. The build uses the facts from them in `1data/hand/`. It makes every
  table, but no public housing maps, and `nycha_footprints.gpkg` lacks the outlines from Columbia's 2011 map.
- `WITHOUT the federal street rule` means the state's server could not be reached, so `streets_federal_rule.gpkg` is
  missing.

**Failure** is a line with `FAILED`, followed by the end of that script's log. The build stops there. A failed script
can leave some of its outputs behind, so never report files from a failed build as results.

A stop in `05` that says NYPD's two tables are out of step is expected for weeks around 1 January. Running the build
again does not help until NYPD updates its tables and the user agrees to a refresh. Checks on the dates of the
downloads can stop `01`, `02` or `05` too. Each message names the files to delete for a refresh: tell the user, and
wait for a yes.

## What the checks prove

Each script prints its checks to its log, marked `PASS` or `FAIL`. Lines without a mark are reported for information
and have no pass rule. The mark can sit in the middle of a line, with a note after it. **Read the notes: a `PASS` can
carry one.** Some checks in `09` pass with the note `differs`, because NYCHA's own stated totals differ from its
listings by a small, documented amount.

Warnings that a package `was built under R version 4.5.3` are harmless. They appear with the listed versions too.

The checks show that:

- each NYPD download had as many rows as the portal counted when it was fetched. For the shooting tables, `01`
  compares them only then; a later run checks the saved files against their recorded checksums;
- the fixed files (boundaries, the city's street file LION, the audit) equal the copies the scripts were written
  against. The state's street layer is live: `04` reports whether it changed, with no pass rule;
- the build drops no row without saying so, keys are unique, and dates and points were read correctly;
- tables and maps count the same rows as the built files;
- the open copies equal the built files, value by value.

The checks do not show that:

- NYPD's records are complete or correct;
- counts agree with a source outside the portal. Some logs name a benchmark or say that none is available. For the
  police records, the one outside count with a pass rule is in `11`: the archived shooting table matches the
  Comptroller's audit by borough for 2014 and 2022. For public housing, `09` compares with totals NYCHA states;
- a recorded point is where an event happened. NYPD places most records at the middle of a block or at an
  intersection;
- the traced ShotSpotter zones are exact. They are read from a printed map and are approximate.

## Drift

NYPD adds and revises records, and NYC Open Data keeps no old versions. NYSDOT, the state's transportation department,
can also change its street layer. A later build can differ from an earlier one or from a release. **That is not an
error.** Compare the manifests. For NYPD's tables, the column `portal_rows_updated` gives the portal's last update.
The script map says where the other sources keep theirs. Report how much changed and in which files.

If the raw files are identical and an output still differs, the source is not the cause. Look for one of these:

- **Other code.** Compare the scripts between the commits (`git log -p -- 2scripts/`).
- **Other software.** Compare the versions named in `3logs/00_run_all.log`.
- **A damaged or changed file.** Check the value against the raw file, and check that totals equal the sum of their
  parts.

The build was made and checked on Windows, and other systems may differ slightly, mostly in the last digits.

There is no release yet. Once there is one, it will hold the exact downloads and built files of one date, and
`README.md` says how to rebuild it.

## Traps in the data

- **The sources measure different things.** Never add shootings, murders, 911 rows and ShotSpotter jobs together.
- **`calls_shots` holds dispatch rows, not calls or events.** One event can have several rows, and there is no key.
- **ShotSpotter rows are NYPD dispatch records** (`radio_code` `10S4`), not the vendor's alerts. They come only from
  areas with sensors, and coverage changed over time.
- **`archive` repeats an incident** once per victim-offender pair. Count incidents in `incidents`.
- **Points stack.** Many records share one point. Before 2021, NYPD gave many of a precinct's murders one shared
  point.
- **The latest year is usually partial.** `partial_year` in the yearly tables marks it. Never compare it with a full
  year.
- **A murder's `year` is the year it occurred**, not the year it was reported.
- **ID columns are text.** Read `incident_key`, `tds` and the others the data guide lists as text.
- **Coordinates** are in feet (EPSG:2263), except `longitude` and `latitude`, which are degrees. Do not use
  `portal_longitude` and `portal_latitude` as the point: they are kept as served, errors included.
