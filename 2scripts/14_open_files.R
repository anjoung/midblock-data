# 14_open_files.R
#
# Open copies of the built files: each record file the build makes, written so that software other than R can
# read it. Tables go to CSV and files with shapes to GeoPackage, in 4analysis/open/. Each copy holds the built
# file as it is: the same rows in the same order and the same columns under the same names, none added, renamed
# or dropped, and every value exactly. 5docs/data_guide.md describes each file: what one row is, its key, its
# columns and its source.
#
# Reads:   3edited/  the built files of 02_build.R, 04_maps_stations_streets.R, 06_murders_911_build.R,
#                    09_nycha_build.R and 11_maps_shotspotter.R (listed in `open` below)
# Writes:  4analysis/open/<name>.csv or <name>.gpkg   one copy of each file in `open`
#
# How the CSV files are written (UTF-8, comma-separated, a header row, line ends "\n", no byte-order mark; a text
# value is quoted when it holds a comma, a quote or a line break, and a quote inside it is doubled):
#   missing values   an empty cell
#   empty text       two quotes, "" (only nycha_developments holds empty texts: in senior and private_mgmt, ""
#                    is a blank cell of the Data Book and an empty cell a development the edition read lacks;
#                    some readers, such as pandas and R's read.csv, read the two alike)
#   codes            text as the source gives it, leading zeros kept (tds is "001", not 1): read code columns as
#                    text
#   true / false     TRUE and FALSE
#   dates            YYYY-MM-DD
#   date-times       ISO 8601 local New York time with its offset from UTC, e.g. 2021-02-17T10:01:12-05:00
#   numbers          plain decimals, never in exponent form, with the fewest digits that give the value back
#                    exactly (15 significant digits, else 16, else 17)
# The GeoPackage files keep the coordinate system of the built files: EPSG:2263, NAD83 / New York Long Island, in
# US survey feet, and the shape column's name (geometry or geom). The format adds an integer key column, fid, and
# puts the shape column before the others. Three of them (the 2022 ShotSpotter zones and the two major-street
# rules) are built as GeoPackage already and are copied byte for byte.
#
# Each copy is written under a temporary name and takes its own name only once every check on it has passed.
#
# streets_federal_rule may be absent: 04_maps_stations_streets.R builds it only when NYSDOT's layer is saved in
# 1data/street_functional_class/ or NYSDOT's server answers. Without it this script writes no copy of it, says
# so, and removes an older copy. Every other file must be there.
#
# Not copied: 3edited/shotspotter_map3_fit.rds, the fit that 11_maps_shotspotter.R uses to trace the 2022 zones
# from the audit's map (an R list read only by 11 and 12; its outcome is shotspotter_zones_2022), and the NYCHA
# Data Book files that 09 writes to 3edited/ only when the hand-saved files are present (their committed copies
# are in 1data/hand/).
#
# Run from the repo root:  Rscript 2scripts/14_open_files.R > 3logs/14_open_files.log 2>&1

library(data.table)
library(sf)
# GeoPackages record when they were last changed; a fixed date makes a rebuild give the same bytes.
Sys.setenv(OGR_CURRENT_DATE = "2026-01-01T00:00:00.000Z")

stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
out_dir <- "4analysis/open"
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
run_start <- Sys.time()
cat(R.version.string, "| data.table", as.character(packageVersion("data.table")), "| sf", as.character(packageVersion("sf")),
    "| GDAL", sf_extSoftVersion()[["GDAL"]], "| run", format(run_start, "%Y-%m-%d %H:%M:%S %Z"), "\n")

checks <- list()
check <- function(name, value, pass = NULL, note = "") {
  pass <- if (is.null(pass)) NA else length(pass) == 1 && isTRUE(pass)
  value <- if (length(value) == 1) as.character(value) else "(not one value)"
  checks[[length(checks) + 1]] <<- data.table(check = name, value = value, pass = pass, note = paste(note, collapse = " "))
  cat(sprintf("%-70s %-16s %s %s\n", name, value, ifelse(is.na(pass), "", ifelse(pass, "PASS", "FAIL")), paste(note, collapse = " ")))
}
section <- function(x) cat("\n==== ", x, " ", strrep("=", max(0, 90 - nchar(x))), "\n", sep = "")

# ---- the files copied ----------------------------------------------------------------------------
# name: the built file in 3edited/ (without its extension); built: its extension there; open: the copy's format
open <- data.table(
  name = c("incidents", "victims", "offenders", "archive",
           "murders", "calls_shots",
           "nycha_dev_year", "nycha_developments", "nycha_stated_totals", "nycha_footprints",
           "shotspotter_zones_2022", "streets_federal_rule", "streets_truck_rule"),
  built = c(rep("rds", 10), rep("gpkg", 3)),
  open = c(rep("csv", 9), rep("gpkg", 4))
)
open[, src := file.path("3edited", sprintf("%s.%s", name, built))]
open[, dst := file.path(out_dir, sprintf("%s.%s", name, open))]
open[, tmp := file.path(out_dir, sprintf("%s.part.%s", name, open))]   # .gpkg last, so GDAL knows the format
open[, optional := name == "streets_federal_rule"]
missing <- open[!file.exists(src) & !optional, src]
if (length(missing) > 0) stop("built files missing (run the build from 02 first): ", paste(missing, collapse = ", "))
absent <- open[!file.exists(src) & optional]
for (k in seq_len(nrow(absent))) {
  check(sprintf("%s: not built by 04 (NYSDOT's layer neither saved nor reachable), so no copy", absent$name[k]), "absent", NULL)
  if (file.exists(absent$dst[k])) file.remove(absent$dst[k])
}
open <- open[file.exists(src)]

# Anything else in 4analysis/open/, hidden files included, would be taken for one of this run's copies.
in_dir <- function() list.files(out_dir, all.files = TRUE, no.. = TRUE)
others <- setdiff(in_dir(), basename(open$dst))
check("4analysis/open/ holds no file this script does not write", length(others), length(others) == 0,
      if (length(others)) paste("remove:", paste(others, collapse = ", ")) else "")
if (length(others)) stop("remove the files in 4analysis/open/ that this script does not write: ", paste(others, collapse = ", "))

# A copy that passes every check takes its name; one that fails is left under its temporary name.
publish <- function(f, n_before) {
  res <- rbindlist(checks[(n_before + 1):length(checks)])
  if (all(res$pass, na.rm = TRUE)) {
    if (file.exists(f$dst)) file.remove(f$dst)
    stopifnot(file.rename(f$tmp, f$dst))
  }
}

# ---- CSV -----------------------------------------------------------------------------------------
# Date-times: local New York time with the offset, as ISO 8601 writes it (-05:00).
iso_local <- function(x) {
  s <- format(x, "%Y-%m-%dT%H:%M:%S%z", tz = "America/New_York")
  s <- sub("([+-][0-9]{2})([0-9]{2})$", "\\1:\\2", s)
  s[is.na(x)] <- NA_character_
  s
}
# Numbers: 15 significant digits, else 16, else 17, whichever first gives the value back; never in exponent form.
num_text <- function(v) {
  out <- rep(NA_character_, length(v))
  ok <- !is.na(v)
  s <- sprintf("%.15g", v[ok])
  for (d in c(16L, 17L)) {
    r <- as.numeric(s) != v[ok]
    s[r] <- sprintf(paste0("%.", d, "g"), v[ok][r])
  }
  e <- grepl("e", s, fixed = TRUE)
  if (any(e)) s[e] <- formatC(v[ok][e], format = "f", digits = 20, drop0trailing = TRUE)
  out[ok] <- s
  out
}
as_open <- function(x) {
  y <- copy(x)
  for (n in names(y)) {
    v <- y[[n]]
    if (inherits(v, "POSIXct")) set(y, j = n, value = iso_local(v))
    else if (is.double(v) && !inherits(v, "Date")) set(y, j = n, value = num_text(v))
  }
  y
}

section("CSV copies")
for (i in which(open$open == "csv")) {
  f <- open[i]
  n_before <- length(checks)
  x <- readRDS(f$src)
  check(sprintf("%s: a table with rows", f$name), nrow(x), is.data.frame(x) && !inherits(x, "sf") && nrow(x) > 0)
  types <- vapply(x, function(v) class(v)[1], "")
  ok_types <- c("character", "integer", "numeric", "logical", "Date", "POSIXct")
  check(sprintf("%s: every column of a type the CSV can hold", f$name), paste(sort(unique(types)), collapse = " "),
        all(types %in% ok_types), names(types)[!types %in% ok_types])
  tz_bad <- names(types)[types == "POSIXct" & !vapply(x, function(v) identical(attr(v, "tzone"), "America/New_York"), TRUE)]
  check(sprintf("%s: date-times are New York time", f$name), length(tz_bad), length(tz_bad) == 0, tz_bad)
  odd <- names(types)[types == "numeric" & vapply(x, function(v) any(is.nan(v) | is.infinite(v)), TRUE)]
  check(sprintf("%s: no number is infinite or NaN (a CSV cell could not tell them apart)", f$name), length(odd),
        length(odd) == 0, odd)
  txt <- names(types)[types == "character"]
  empty_cols <- txt[vapply(txt, function(n) any(x[[n]] == "", na.rm = TRUE), TRUE)]
  check(sprintf("%s: text columns holding an empty text", f$name), length(empty_cols), NULL, empty_cols)

  y <- as_open(x)
  fwrite(y, f$tmp, na = "", quote = "auto", dateTimeAs = "ISO", logical01 = FALSE, eol = "\n", bom = FALSE,
         encoding = "UTF-8")

  # Read back with base R's CSV reader, every cell as text and none taken as missing, and compare with the built
  # values: text and codes exactly, numbers and date-times converted back and equal to the last digit.
  back <- utils::read.csv(f$tmp, colClasses = "character", na.strings = character(0), check.names = FALSE,
                          encoding = "UTF-8")
  check(sprintf("%s: read back, same rows and column names", f$name), sprintf("%d x %d", nrow(back), ncol(back)),
        nrow(back) == nrow(x) && identical(names(back), names(x)))
  as_cell <- function(s) ifelse(is.na(s), "", s)
  bad <- character(0)
  for (n in names(x)) {
    v <- x[[n]]
    b <- back[[n]]
    same <- if (inherits(v, "POSIXct")) {
      t <- as.POSIXct(sub("([+-][0-9]{2}):([0-9]{2})$", "\\1\\2", b), format = "%Y-%m-%dT%H:%M:%S%z", tz = "UTC")
      identical(b == "", is.na(v)) && identical(as.numeric(t[!is.na(v)]), as.numeric(v[!is.na(v)]))
    } else if (inherits(v, "Date")) {
      identical(b, as_cell(format(v, "%Y-%m-%d")))
    } else if (is.double(v)) {
      identical(b == "", is.na(v)) && !any(grepl("e", b, fixed = TRUE)) &&
        identical(as.numeric(b[!is.na(v)]), as.numeric(v[!is.na(v)]))
    } else if (is.logical(v)) {
      identical(b, as_cell(ifelse(v, "TRUE", "FALSE")))
    } else {
      identical(b, as_cell(as.character(v)))
    }
    if (!same) bad <- c(bad, n)
  }
  check(sprintf("%s: read back, every value exactly", f$name), length(bad), length(bad) == 0, bad)

  # read.csv reads an empty cell and "" alike, so where a column holds both a missing value and an empty text,
  # read the file's own cells: each must be an empty cell where the value is missing and "" where it is empty.
  if (length(empty_cols) > 0) {
    raw <- readChar(f$tmp, file.size(f$tmp), useBytes = TRUE)
    # One match per cell with the comma or line end after it; \G makes each match start where the last ended.
    m <- regmatches(raw, gregexpr('\\G("(?:[^"]|"")*"|[^,"\n]*)[,\n]', raw, perl = TRUE))[[1]]
    cells <- sub("[,\n]$", "", m, useBytes = TRUE)
    ok <- sum(nchar(m, type = "bytes")) == nchar(raw, type = "bytes") && length(cells) == (nrow(x) + 1) * ncol(x)
    if (ok) {
      grid <- matrix(cells, ncol = ncol(x), byrow = TRUE)[-1, , drop = FALSE]
      for (n in empty_cols) {
        g <- grid[, match(n, names(x))]
        ok <- ok && identical(g == "", is.na(x[[n]])) && identical(g == '""', !is.na(x[[n]]) & x[[n]] == "")
      }
    }
    check(sprintf("%s: in the file, missing is an empty cell and empty text is \"\"", f$name),
          paste(empty_cols, collapse = " "), ok)
  }
  publish(f, n_before)
}

# ---- GeoPackage ----------------------------------------------------------------------------------
section("GeoPackage copies")
# Same coordinate system, shape column name, rows, attribute columns (in order) and values, and shapes, exactly.
same_sf <- function(a, b) {
  da <- st_drop_geometry(a)
  db <- st_drop_geometry(b)
  identical(st_crs(a)$epsg, st_crs(b)$epsg) && identical(attr(a, "sf_column"), attr(b, "sf_column")) &&
    nrow(a) == nrow(b) && identical(names(da), names(db)) &&
    all(mapply(function(u, w) identical(unclass(u), unclass(w)), as.list(da), as.list(db))) &&
    identical(st_as_binary(st_geometry(a)), st_as_binary(st_geometry(b)))
}
for (i in which(open$open == "gpkg")) {
  f <- open[i]
  n_before <- length(checks)
  if (file.exists(f$tmp)) file.remove(f$tmp)
  if (f$built == "gpkg") {
    ok <- file.copy(f$src, f$tmp, overwrite = TRUE, copy.date = FALSE)
    check(sprintf("%s: copied byte for byte", f$name), as.character(tools::md5sum(f$tmp)),
          ok && identical(unname(tools::md5sum(f$tmp)), unname(tools::md5sum(f$src))))
    x <- st_read(f$src, quiet = TRUE)
  } else {
    x <- readRDS(f$src)
    check(sprintf("%s: shapes with rows", f$name), nrow(x), inherits(x, "sf") && nrow(x) > 0)
    st_write(x, f$tmp, layer = f$name, driver = "GPKG", quiet = TRUE,
             layer_options = paste0("GEOMETRY_NAME=", attr(x, "sf_column")))
  }
  check(sprintf("%s: EPSG:2263", f$name), st_crs(x)$epsg, identical(st_crs(x)$epsg, 2263L))
  back <- st_read(f$tmp, quiet = TRUE)
  check(sprintf("%s: read back, same rows, columns, values and shapes", f$name), nrow(back), same_sf(x, back))
  publish(f, n_before)
}

# ---- what was written ----------------------------------------------------------------------------
section("written")
info <- open[, .(file = basename(dst), kb = round(file.size(dst) / 1024), new = file.mtime(dst) >= run_start - 1)]
print(info)
check("every copy written by this run, not empty", sum(info$new & info$kb > 0, na.rm = TRUE), all(info$new & info$kb > 0))
others <- setdiff(in_dir(), basename(open$dst))
check("4analysis/open/ holds only this run's copies", length(others), length(others) == 0, others)

res <- rbindlist(checks)
cat(sprintf("\n%d checks with a rule: %d pass, %d fail\n", sum(!is.na(res$pass)), sum(res$pass, na.rm = TRUE), sum(!res$pass, na.rm = TRUE)))
if (any(!res$pass, na.rm = TRUE)) stop("checks failed")
cat("all checks pass\n")
