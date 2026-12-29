# Midblock: replication code and data

This repository holds the code and hand-built files behind the maps of Midblock, a site that maps New York City police
records. With it, anyone can fetch the public records the maps use and rebuild the project's record files and summary
tables.

The build describes the records. It estimates nothing and makes no claim about what causes what.

An independent project, not affiliated with NYPD or the City of New York.

## What the build makes

One command downloads the sources, builds the files below and checks them. No data is stored in this repository, apart
from the hand-built files in `1data/hand/`.

| Records or layer | Files in `4analysis/open/` |
|---|---|
| Shootings from 2006, with their victims and recorded offenders | `incidents.csv`, `victims.csv`, `offenders.csv` |
| NYPD's archived shooting table, to 2024 | `archive.csv` |
| Murder complaints reported from 2006 | `murders.csv` |
| 911 dispatch rows about shots from 2018, including ShotSpotter jobs | `calls_shots.csv` |
| Public housing developments (New York City Housing Authority, NYCHA) | `nycha_developments.csv`, `nycha_dev_year.csv`, `nycha_stated_totals.csv`, `nycha_footprints.gpkg` |
| ShotSpotter coverage in 2022, traced from a map in a city audit | `shotspotter_zones_2022.gpkg` |
| Major streets, by two rules | `streets_federal_rule.gpkg`, `streets_truck_rule.gpkg` |

Summary tables, such as shootings by year and borough, go to `4analysis/Tables/`. The [data
guide](5docs/data_guide.md) describes every file: what one row is, its key, its columns and its source. The [script
map](5docs/script_map.md) says what each script does.

## Requirements

- Git.
- [R 4.5.2](https://cran.r-project.org/).
- Ten R packages, at the versions listed in `.github/scripts/install_packages.R`.
- An internet connection, and about 0.5 GB of disk space.

The build was made and checked on Windows. Results on other systems may differ slightly, mostly in the last digits.
For example, a Linux build put the traced ShotSpotter zones at 100.9 square miles instead of 101.0.

### Install the packages on Windows or Mac

Run these lines in R 4.5.2. No single dated copy of CRAN holds all ten versions, so the lines draw on four. The order
matters, because later lines replace versions that the first line installs.

```r
cran <- function(day) paste0("https://packagemanager.posit.co/cran/", day)
install.packages(c("data.table", "sf", "ggplot2", "gifski", "av", "jsonlite", "pdftools", "openssl", "isoband",
                   "patchwork"), repos = cran("2026-10-01"))
install.packages(c("ggplot2", "openssl", "isoband"), repos = cran("2025-08-01"))
install.packages("data.table", repos = cran("2025-12-31"))
install.packages("sf", repos = cran("2026-04-01"))
```

These lines were tested on Windows. The same versions are offered ready-built for Mac, but the lines have not been run
on one. They replace other versions of these packages in your R library.

### Install the packages on Linux

Get R 4.5.2 from [CRAN](https://cran.r-project.org/bin/linux/). `.github/scripts/install_packages.R` is written for
Ubuntu 26.04. Clone the repository first (see [Build](#build)), then run these lines at its root. They need R's build
tools (`r-base-dev`) and a package library you can write to.

```sh
sudo apt-get update
xargs -a .github/scripts/system_libraries.txt sudo apt-get install -y
Rscript .github/scripts/install_packages.R
```

The build also runs with other package versions. Its log lists the versions it finds and names each package that
differs from the listed version.

## Build

```sh
git clone https://github.com/anjoung/midblock-data.git
cd midblock-data
Rscript 2scripts/00_run_all.R
```

If Windows does not find `Rscript`, use its full path, such as `"C:\Program Files\R\R-4.5.2\bin\Rscript.exe"`. In
PowerShell, put `&` and a space before the quoted path.

The downloads take about 290 MB on disk. All of them are public, and none needs an account or a key. With the
downloads in place, the build took 6 to 9 minutes on the author's computer. The first run takes longer, because it
downloads them.

The build stops at the first script that fails a check. When it succeeds, the last line it prints, also kept in
`3logs/00_run_all.log`, says that every script ran and every check passed. The outputs go to these folders, which git
ignores:

| Folder | What it holds |
|---|---|
| `1data/` | the downloads as served, each folder with a manifest of what was fetched, from where and when |
| `3edited/` | the built files as the scripts use them (R's own format, and GeoPackage) |
| `3logs/` | one log per script, with its checks |
| `4analysis/open/` | the built files as CSV and GeoPackage, for any software |
| `4analysis/Tables/` | the summary tables, as CSV |
| `4analysis/Figures/` | the maps, as pictures and short animations |

To start again from one script after the earlier ones have run, add its number:

```sh
Rscript 2scripts/00_run_all.R --from 05
```

### Differences between builds

NYPD adds and revises records, and NYC Open Data keeps no old versions. A fresh build can therefore give other counts
than an earlier build or a release. That is not an error. The manifests in `1data/` give the dates to compare.

### What can stop a fresh build, or change it

- **The new year.** NYPD serves murders and 911 records in two tables each: past years, and the current year. For
  weeks around 1 January the two can be out of step. Script `05` then stops the build, so that years are not lost or
  counted twice. Running it again at once does not help, because the build reads the files it saved. After NYPD's next
  update, delete the folders `1data/nypd_murders/` and `1data/nypd_calls/` and run the build with `--from 05`.
- **A changed source file.** The boundary files, the city's street file (LION) and the audit are fixed files. If a
  publisher replaces one, the build stops and names it. Running it again does not help. Please open an issue.
- **Downloads of different dates.** The three shooting tables must share one date of last update at NYC Open Data. The
  same holds for each murder and 911 table, whose files must also be fetched within 24 hours of each other. If NYPD
  updates its tables while you download, or you resume an interrupted build much later, a check stops the build and
  names the files to delete.
- **The state's street layer.** The New York State Department of Transportation can change its layer of road classes,
  as NYPD can its records. The build uses the layer as served, and the log of script `04` says whether it differs from
  the copy of 2026-12-20. If the server cannot be reached, the build goes on without `streets_federal_rule.gpkg`, and
  the last line of the main log says so.

### Optional NYCHA files

NYCHA's yearly Development Data Books and a 2011 map kept by Columbia University Libraries sit on sites that refuse
scripts. The author saved them by hand, and they are not included here. The facts the build needs from them are in
`1data/hand/`, so the build runs without them.

Without the files, the build makes every table but no public housing maps, and `nycha_footprints.gpkg` lacks the 2011
outlines. To make these too, save the 20 files marked `yes` in the `required` column of
`1data/hand/nycha_hand_saved.csv`. Save each as `1data/nycha/<folder>/<file_name>`, with the folder and file name from
that list. The names differ from the ones the sites give. The files take about 230 MB more. The build accepts all 20
or none. The list also names older Data Books, which the build does not read.

## Rebuild a release exactly

Releases: none yet. This section applies once the first one exists, and a release will then also be the way past a
build that a source has stopped. Each release will be a GitHub release of this repository and a Zenodo deposit with a
DOI, holding the raw downloads and the built files:

| File | What it holds |
|---|---|
| `midblock-data-raw-<date>.tar.gz` | the downloads the release was built from |
| `midblock-data-built-<date>.tar.gz` | `4analysis/open/` and `4analysis/Tables/` as built from them |
| `checksums.csv` | the size, md5 and SHA-256 of every file in both archives |
| `bundle_info.txt` | the date, the commit, the software versions and the list of manifests |

To rebuild one, clone this repository and check out the release's tag. Unpack the raw archive at the root of the
clone, before any build there, and run the same command:

```sh
tar -xzf midblock-data-raw-<date>.tar.gz
Rscript 2scripts/00_run_all.R
```

The build then downloads only the city audit, which releases leave out because of its terms. The manifests give the
date of each download, which can be earlier than the release's date. With the listed versions on Windows, the tables
and the CSV files match the release byte for byte. If a GeoPackage file differs in its bytes, compare its content.

## Check the work with an AI agent

[AGENTS.md](AGENTS.md) tells coding agents how this repository works. To have an agent rebuild and check the work,
open the clone in it and paste the prompt in [5docs/prompts/check.md](5docs/prompts/check.md).

## Run the build on GitHub

The Action in `.github/workflows/rebuild.yml` runs the same build on GitHub's computers. It starts only by hand: in a
fork, open Actions, enable workflows if GitHub asks, then choose Rebuild and Run workflow. It publishes nothing. The
logs can be downloaded from the run's page for 30 days, and so can the tables and open files if the build succeeds.

## Licenses

The code is under the [MIT license](LICENSE). The documents and the author's own work in the hand-built files are
under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Records, maps and figures published by others stay
under their own terms. [LICENSES.md](LICENSES.md) has the details.

## Citation

Use the details in [CITATION.cff](CITATION.cff), and name the release you used. Until the first release, give the date
of your copy instead. DOI: to come with the first release.

## Questions and corrections

Open an issue at [github.com/anjoung/midblock-data/issues](https://github.com/anjoung/midblock-data/issues).
