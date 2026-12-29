# 06_murders_911_build.R
#
# Builds the murder complaints and the 911 shots calls downloaded by 05_murders_911_download.R: typed
# columns, the project's missing-value rule, an EPSG:2263 point and the borough polygon it falls in.
# The author's choices 5-10a of 2026-12-10. Describes only. No row is dropped from either file.
#
# Reads:   1data/nypd_murders/murders_<table>_<id>.csv, manifest.csv     (05_murders_911_download.R)
#          1data/nypd_calls/calls_<table>_<id>_<code>.csv, manifest.csv  (05_murders_911_download.R)
#          1data/precinct_boundaries/nybb_26d/                            borough polygons (DCP, 01_download.R)
#          1data/source_queries/<id>_shot_codes.json                     counts by code (01_download.R), benchmark
# Writes:  3edited/murders.rds       one row per complaint row served (key: cmplnt_num, source_table)
#          3edited/calls_shots.rds   one row per dispatch entry: a row of the 911 dispatch system (no key; see below)
#
# Rules (the author's choices and missing-value rule of 2026-12-10):
#   - Missing: a blank or a placeholder ("(null)", "NONE", "UNKNOWN", "U", any case) is NA, in every
#     descriptive text field. The keys (`cmplnt_num`, `cad_evnt_id`) and `radio_code` are trimmed and must
#     hold no blank or placeholder (a rule below). Values outside a field's documented list are left as served.
#   - Murder year (choice 6): the year of occurrence, cmplnt_fr_dt. `before_2006` flags the murders that
#     occurred before 2006; they stay in the file and are off the maps.
#   - Murders as served (choice 7): no row dropped, no check for points at a station house.
#   - Calls (choices 8-9): `shots_group` is "shotspotter" for 10S4 and "caller" for the other nineteen
#     codes. One row per dispatch entry: rows that share an event id (cad_evnt_id) are not merged.
#   - Call year (choice 10a, the author's answer of 2026-12-10): the year of `incident_date`, the date of
#     the incident, not `create_date`, the date of the call.
#   - Point: the state-plane columns (EPSG:2263, feet) where they hold a point in the city's extent;
#     otherwise the portal's degree columns, if they hold a point in the city; otherwise no point
#     (`coord_source` NA). The same rule as 02_build.R. `longitude`, `latitude` are derived from the point.
#
# Reported and not acted on: complaint numbers in both murder tables, rows without a point, points
# outside every borough polygon, precinct code 0 in the calls, rows identical in every column.
#
# The files in 3edited/ are written only when every check with a rule passes.
# Run from the repo root:  Rscript 2scripts/06_murders_911_build.R > 3logs/06_murders_911_build.log 2>&1

library(data.table)
library(sf)
library(jsonlite)

# Midblock: run from the repo root; the build makes its own folders, which git ignores.
stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
for (d in c("1data", "3edited", "3logs")) dir.create(d, showWarnings = FALSE, recursive = TRUE)
mur_dir <- "1data/nypd_murders"
cal_dir <- "1data/nypd_calls"
out_dir <- "3edited"
cat(R.version.string, "| data.table", as.character(packageVersion("data.table")), "| sf", as.character(packageVersion("sf")),
    "| run", format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"), "\n")

# ---- settings ------------------------------------------------------------------------------------------
CALL_YEAR_FIELD <- "incident_date"   # the author's choice 10a
code_shotspotter <- "10S4"
codes_caller <- c("10S1", "10S2", "10S5", "10S8", "10S9", "24S1", "24S2", "24S5", "24S6", "24S7", "24S8", "24S9",
                  "34S1", "34S2", "34S5", "34S6", "34S7", "34S8", "34S9")
boros <- c("BRONX", "BROOKLYN", "MANHATTAN", "QUEENS", "STATEN ISLAND")
stopifnot(length(codes_caller) == 19, !code_shotspotter %in% codes_caller)

checks <- list()
# pass = NULL: reported, no rule. Otherwise one TRUE or FALSE; a rule that cannot be evaluated fails.
check <- function(name, value, pass = NULL, note = "") {
  pass <- if (is.null(pass)) NA else length(pass) == 1 && isTRUE(pass)
  value <- if (length(value) == 1) as.character(value) else "(not one value)"
  note <- paste(note, collapse = " ")
  checks[[length(checks) + 1]] <<- data.table(check = name, value = value, pass = pass, note = note)
  cat(sprintf("%-68s %-14s %s %s\n", name, value, ifelse(is.na(pass), "", ifelse(pass, "PASS", "FAIL")), note))
}
section <- function(x) cat("\n==== ", x, " ", strrep("=", max(0, 90 - nchar(x))), "\n", sep = "")
fmt <- function(x) format(x, big.mark = ",", scientific = FALSE, trim = TRUE)
pct <- function(x) sprintf("%.2f%%", 100 * x)

placeholders <- c("", "(NULL)", "NONE", "UNKNOWN", "U")
to_missing <- function(x) {
  x <- trimws(x)
  x[toupper(x) %in% placeholders] <- NA_character_
  x
}
is_missing_raw <- function(x) toupper(trimws(x)) %in% placeholders
as_date <- function(x) as.Date(substr(x, 1, 10), format = "%Y-%m-%d")
# The portal's timestamps carry no zone; they are New York clock times. A clock time that does not exist
# (the hour skipped when daylight saving time starts) parses to NA, and the build then fails (a rule below).
as_ts <- function(x) as.POSIXct(sub("\\.\\d+$", "", x), format = "%Y-%m-%dT%H:%M:%S", tz = "America/New_York")
as_int <- function(x) as.integer(fifelse(trimws(x) == "", NA_character_, x))
as_num <- function(x) as.numeric(fifelse(trimws(x) == "", NA_character_, x))
time_ok <- function(x) grepl("^([01]\\d|2[0-3]):[0-5]\\d:[0-5]\\d$", x)

# ---- points and borough polygons (rule of 02_build.R) ----------------------------------------------------
plane_ok <- function(x, y) !is.na(x) & !is.na(y) & x > 900000 & x < 1080000 & y > 110000 & y < 280000
in_city <- function(lon, lat) !is.na(lon) & !is.na(lat) & lon < -73 & lon > -74.5 & lat > 40 & lat < 41.2
boro_shp <- list.files("1data/precinct_boundaries/nybb_26d", pattern = "\\.shp$", recursive = TRUE, full.names = TRUE)
stopifnot("borough polygons not found; run 01_download.R" = length(boro_shp) == 1)
nybb <- st_make_valid(st_transform(st_read(boro_shp, quiet = TRUE), 2263))

# Adds x_coord_cd, y_coord_cd, coord_source, longitude, latitude, boro_polygon to dt (by reference), from
# the served columns that dt carries by name (x_served, y_served: state plane; lat_served, lon_served:
# degrees, told apart by value), so a row's point always comes from its own row. Drops the served columns.
add_point <- function(dt, label) {
  stopifnot(all(c("x_served", "y_served", "lat_served", "lon_served") %in% names(dt)))
  x <- as_num(dt$x_served)
  y <- as_num(dt$y_served)
  p1 <- as_num(dt$lat_served)
  p2 <- as_num(dt$lon_served)
  plon <- pmin(p1, p2)
  plat <- pmax(p1, p2)
  sp_ok <- plane_ok(x, y)
  deg_ok <- in_city(plon, plat)
  check(sprintf("%s: rows whose served latitude column holds a longitude", label), sum(deg_ok & p1 < 0, na.rm = TRUE), NULL)
  dt[, `:=`(x_coord_cd = fifelse(sp_ok, x, NA_real_), y_coord_cd = fifelse(sp_ok, y, NA_real_),
            coord_source = fifelse(sp_ok, "state plane", fifelse(deg_ok, "portal degrees", NA_character_)),
            portal_longitude = p2, portal_latitude = p1)]
  fill <- which(!sp_ok & deg_ok)
  if (length(fill) > 0) {
    xy <- st_coordinates(st_transform(st_as_sf(data.frame(lon = plon[fill], lat = plat[fill]), coords = c("lon", "lat"), crs = 4326), 2263))
    dt[fill, `:=`(x_coord_cd = xy[, 1], y_coord_cd = xy[, 2])]
  }
  has <- which(!is.na(dt$coord_source))
  pts <- st_as_sf(data.frame(i = has, x = dt$x_coord_cd[has], y = dt$y_coord_cd[has]), coords = c("x", "y"), crs = 2263)
  ll <- st_coordinates(st_transform(pts, 4326))
  dt[, `:=`(longitude = NA_real_, latitude = NA_real_, boro_polygon = NA_character_)]
  dt[has, `:=`(longitude = ll[, 1], latitude = ll[, 2])]
  hits <- st_intersects(pts, nybb)
  check(sprintf("%s: points in more than one borough polygon", label), sum(lengths(hits) > 1), sum(lengths(hits) > 1) == 0)
  dt[has, boro_polygon := toupper(nybb$BoroName[vapply(hits, function(h) if (length(h) == 0) NA_integer_ else h[1], 0L)])]
  # The derived degrees against the served ones, where both exist (1e-4 degrees is about 30 ft).
  both <- has[sp_ok[has] & deg_ok[has]]
  # Reported, no rule: the state-plane point is used either way (02_build.R's rule), and one murder row
  # differs by about 113 ft (2026-12-10).
  gap <- pmax(abs(plon[both] - dt$longitude[both]), abs(plat[both] - dt$latitude[both]))
  far <- both[gap > 1e-4]
  check(sprintf("%s: state-plane point and served degrees more than 1e-4 degrees apart", label), length(far), NULL,
        sprintf("of %s rows with both; max gap %s degrees; 99.9th percentile %s; rows: %s", fmt(length(both)), signif(max(gap), 3),
                signif(quantile(gap, 0.999), 3), paste(head(dt[[1]][far], 20), collapse = " ")))
  check(sprintf("%s: point from the state-plane columns", label), fmt(sum(sp_ok)), NULL)
  check(sprintf("%s: point from the served degrees (state plane absent or outside)", label), fmt(length(fill)), NULL)
  check(sprintf("%s: rows without a usable point", label), fmt(sum(is.na(dt$coord_source))), NULL, pct(mean(is.na(dt$coord_source))))
  check(sprintf("%s: points outside every borough polygon", label), fmt(sum(!is.na(dt$coord_source) & is.na(dt$boro_polygon))), NULL,
        "shoreline, piers, bridges, or misplaced; kept")
  dt[, c("x_served", "y_served", "lat_served", "lon_served") := NULL]
  invisible(dt)
}

# ---- reading the raw files -------------------------------------------------------------------------------
read_manifest <- function(d) {
  m <- fread(file.path(d, "manifest.csv"), colClasses = "character")
  m <- m[filter != ""]
  for (f in m$file) stopifnot("a raw file has changed since its download" = identical(unname(tools::md5sum(file.path(d, f))), m[file == f, md5]))
  m
}
read_raw <- function(d, f) fread(file.path(d, f), colClasses = "character", na.strings = NULL, encoding = "UTF-8", showProgress = FALSE)

# ==== Murders =============================================================================================
section("murders: raw files")
man_m <- read_manifest(mur_dir)
man_m[, table := sub("^murders_([a-z_]+)_.*$", "\\1", file)]
check("murders: raw files", nrow(man_m), nrow(man_m) == 2 && setequal(man_m$table, c("historic", "current")))
raw_m <- rbindlist(lapply(seq_len(nrow(man_m)), function(i) read_raw(mur_dir, man_m$file[i])[, source_table := man_m$table[i]]),
                   use.names = TRUE, fill = TRUE)
n_raw_m <- nrow(raw_m)
check("murders: rows raw", fmt(n_raw_m), n_raw_m == sum(as.integer(man_m$rows)), "equal to the manifests' rows")
check("murders: every row has ky_cd 101", sum(raw_m$ky_cd == "101"), all(raw_m$ky_cd == "101"))
check("murders: one offense description", paste(unique(raw_m$ofns_desc), collapse = " | "), uniqueN(raw_m$ofns_desc) == 1)
# Every file must serve every column the build reads: rbindlist(fill = TRUE) would turn a column missing
# from one table into NA in that table's rows, which several rules below accept.
need_m <- c("cmplnt_num", "cmplnt_fr_dt", "cmplnt_fr_tm", "cmplnt_to_dt", "cmplnt_to_tm", "rpt_dt", "addr_pct_cd", "ky_cd",
            "ofns_desc", "boro_nm", "patrol_boro", "jurisdiction_code", "juris_desc", "loc_of_occur_desc", "prem_typ_desc",
            "parks_nm", "hadevelopt", "housing_psa", "transit_district", "station_name", "vic_age_group", "vic_race", "vic_sex",
            "susp_age_group", "susp_race", "susp_sex", "x_coord_cd", "y_coord_cd", "latitude", "longitude")
header_of <- function(d, f) names(fread(file.path(d, f), nrows = 0, colClasses = "character"))
cols_m <- lapply(man_m$file, function(f) header_of(mur_dir, f))
miss_m <- unique(unlist(lapply(cols_m, function(h) setdiff(need_m, h))))
check("murders: every file serves every column the build reads", length(miss_m), length(miss_m) == 0, paste(miss_m, collapse = " "))
check("murders: columns served by one table only", paste(setdiff(Reduce(union, cols_m), Reduce(intersect, cols_m)), collapse = " "))

mur <- raw_m[, .(
  cmplnt_num = trimws(cmplnt_num),
  source_table,
  occur_date = as_date(cmplnt_fr_dt),
  occur_time = to_missing(cmplnt_fr_tm),
  occur_to_date = as_date(cmplnt_to_dt),
  occur_to_time = to_missing(cmplnt_to_tm),
  rpt_date = as_date(rpt_dt),
  precinct = as_int(addr_pct_cd),
  boro = to_missing(boro_nm),
  patrol_boro = to_missing(patrol_boro),
  jurisdiction_code = as_int(jurisdiction_code),
  juris_desc = to_missing(juris_desc),
  loc_of_occur_desc = to_missing(loc_of_occur_desc),
  prem_typ_desc = to_missing(prem_typ_desc),
  parks_nm = to_missing(parks_nm),
  hadevelopt = to_missing(hadevelopt),
  housing_psa = to_missing(housing_psa),
  transit_district = to_missing(transit_district),
  station_name = to_missing(station_name),
  vic_age_group = to_missing(vic_age_group),
  vic_race = to_missing(vic_race),
  vic_sex = to_missing(vic_sex),
  susp_age_group = to_missing(susp_age_group),
  susp_race = to_missing(susp_race),
  susp_sex = to_missing(susp_sex),
  x_served = x_coord_cd, y_served = y_coord_cd, lat_served = latitude, lon_served = longitude
)]
mur[, year := as.integer(format(occur_date, "%Y"))]
mur[, rpt_year := as.integer(format(rpt_date, "%Y"))]
mur[, before_2006 := year < 2006L]
mur[, occur_hour := as.integer(substr(occur_time, 1, 2))]
mur[, occur_minute := as.integer(substr(occur_time, 4, 5))]

section("murders: rows, key, dates")
check("murders: rows built", fmt(nrow(mur)), nrow(mur) == n_raw_m, "no row dropped")
check("murders: (cmplnt_num, source_table) unique", fmt(uniqueN(mur, by = c("cmplnt_num", "source_table"))),
      uniqueN(mur, by = c("cmplnt_num", "source_table")) == nrow(mur) && !anyNA(mur$cmplnt_num) && !any(is_missing_raw(mur$cmplnt_num)))
dup_m <- mur[, .(tables = uniqueN(source_table)), by = cmplnt_num][tables > 1, cmplnt_num]
check("murders: complaint numbers in both tables (reported, kept)", length(dup_m), NULL, paste(head(dup_m, 20), collapse = " "))
check("murders: cmplnt_num unique across the two tables", fmt(uniqueN(mur$cmplnt_num)), NULL,
      sprintf("%d rows share a number with another row", nrow(mur) - uniqueN(mur$cmplnt_num)))
check("murders: occurrence date parsed", fmt(sum(!is.na(mur$occur_date))), sum(is.na(mur$occur_date)) == sum(trimws(raw_m$cmplnt_fr_dt) == ""),
      "NA only where raw is blank")
check("murders: report date parsed", fmt(sum(!is.na(mur$rpt_date))), sum(is.na(mur$rpt_date)) == sum(trimws(raw_m$rpt_dt) == ""), "NA only where raw is blank")
check("murders: end of occurrence range (cmplnt_to_dt) present", sum(!is.na(mur$occur_to_date)), sum(is.na(mur$occur_to_date)) == sum(trimws(raw_m$cmplnt_to_dt) == ""),
      "blank in every row of both tables when 0")
check("murders: occurrence time is HH:MM:SS where present", fmt(sum(time_ok(mur$occur_time))), all(time_ok(mur$occur_time) | is.na(mur$occur_time)))
check("murders: occurrence on or before report", fmt(sum(mur$occur_date <= mur$rpt_date, na.rm = TRUE)), NULL,
      sprintf("%d occur after the report date: %s", sum(mur$occur_date > mur$rpt_date, na.rm = TRUE),
              paste(mur[occur_date > rpt_date, sprintf("%s (%s, occurred %s, reported %s)", cmplnt_num, source_table, occur_date, rpt_date)], collapse = "; ")))
check("murders: occurrence dates", sprintf("%s to %s", min(mur$occur_date, na.rm = TRUE), max(mur$occur_date, na.rm = TRUE)))
check("murders: report dates", sprintf("%s to %s", min(mur$rpt_date, na.rm = TRUE), max(mur$rpt_date, na.rm = TRUE)))
check("murders: occurred before 2006 (flagged, off the maps)", sum(mur$before_2006, na.rm = TRUE), NULL,
      "206 on 2026-12-10: 203 in the historic table, 3 in the current one")
check("murders: occurred in an earlier year than reported", sum(mur$year < mur$rpt_year, na.rm = TRUE), NULL,
      paste(mur[year < rpt_year, .N, keyby = source_table][, sprintf("%s %d", source_table, N)], collapse = ", "))
check("murders: precinct parsed", fmt(sum(!is.na(mur$precinct))), sum(is.na(mur$precinct)) == sum(trimws(raw_m$addr_pct_cd) == ""), "NA only where raw is blank")
check("murders: jurisdiction_code parsed", fmt(sum(!is.na(mur$jurisdiction_code))),
      sum(is.na(mur$jurisdiction_code)) == sum(!grepl("^\\d+$", trimws(raw_m$jurisdiction_code))), "NA only where raw is not a number")
check("murders: boro is one of the five boroughs or missing", sum(mur$boro %in% boros), all(mur$boro %in% boros | is.na(mur$boro)),
      sprintf("%d missing", sum(is.na(mur$boro))))

section("murders: points")
add_point(mur, "murders")
print(mur[, .(rows = .N, no_point = sum(is.na(coord_source)), outside_polygons = sum(!is.na(coord_source) & is.na(boro_polygon))), keyby = source_table])
cat("\nboro (rows) by borough polygon (columns):\n")
print(table(boro = mur$boro, polygon = mur$boro_polygon, useNA = "ifany"))
cat("\nRows without a usable point:\n")
print(mur[is.na(coord_source), .N, keyby = .(source_table, year)])
cat("\nPoints outside every borough polygon:\n")
print(mur[!is.na(coord_source) & is.na(boro_polygon), .(cmplnt_num, source_table, occur_date, precinct, boro, x_coord_cd, y_coord_cd)])

setcolorder(mur, c("cmplnt_num", "source_table", "occur_date", "year", "before_2006", "occur_time", "occur_hour", "occur_minute",
                   "occur_to_date", "occur_to_time", "rpt_date", "rpt_year", "precinct", "boro", "boro_polygon", "patrol_boro",
                   "jurisdiction_code", "juris_desc", "loc_of_occur_desc", "prem_typ_desc", "parks_nm", "hadevelopt", "housing_psa",
                   "transit_district", "station_name", "vic_age_group", "vic_race", "vic_sex", "susp_age_group", "susp_race",
                   "susp_sex", "x_coord_cd", "y_coord_cd", "longitude", "latitude", "coord_source", "portal_longitude", "portal_latitude"))
setkey(mur, source_table, cmplnt_num)

section("murders: by year of occurrence and of report")
print(dcast(mur[, .N, by = .(year = fifelse(before_2006, "before 2006", as.character(year)), source_table)], year ~ source_table, value.var = "N", fill = 0L))
cat("\nBy year of report:\n")
print(dcast(mur[, .N, by = .(rpt_year, source_table)], rpt_year ~ source_table, value.var = "N", fill = 0L))

# Benchmark: the counts taken from the portal on 2026-12-10, when this build was written (no counts by year:
# one total per table, whose report years are 2006-2025 for the historic table and 2026 for the current one).
section("murders: benchmark against the counts of 2026-12-10")
note <- data.table(
  measure = c("rows", "rows with a point (served latitude above 0)", "rows with a precinct", "occurred in an earlier year than reported"),
  historic_note = c(8284L, 8192L, 7896L, 449L), current_note = c(204L, 202L, 204L, 18L)
)
here <- function(tb) {
  r <- raw_m[source_table == tb]
  m <- mur[source_table == tb]
  c(nrow(m), sum(as_num(r$latitude) > 0, na.rm = TRUE), sum(!is.na(m$precinct)), sum(m$year < m$rpt_year, na.rm = TRUE))
}
note[, `:=`(historic_built = here("historic"), current_built = here("current"))]
note[, `:=`(historic_diff = historic_built - historic_note, current_diff = current_built - current_note)]
print(note, class = FALSE)
check("benchmark: murders match the counts of 2026-12-10", sprintf("%d of 8", sum(note$historic_diff == 0) + sum(note$current_diff == 0)), NULL,
      "a difference is a portal update since 2026-12-10 12:36")
check("benchmark: murders before 2006 against the 206 of 2026-12-10 (203 historic, 3 current)", sum(mur$before_2006, na.rm = TRUE), NULL,
      sprintf("difference %+d; historic %d, current %d", sum(mur$before_2006, na.rm = TRUE) - 206L,
              mur[source_table == "historic", sum(before_2006)], mur[source_table == "current", sum(before_2006)]))
cat("No published count of murders by year is in the project; the counts by year above have no outside benchmark.\n")

# ==== Calls ===============================================================================================
section("calls: raw files")
man_c <- read_manifest(cal_dir)
man_c[, `:=`(table = sub("^calls_([a-z_]+)_[a-z0-9]{4}-[a-z0-9]{4}_.*$", "\\1", file), code = sub("^.*_([0-9]{2}S[0-9])\\.csv$", "\\1", file))]
check("calls: raw files, two tables by twenty codes", nrow(man_c), nrow(man_c) == 40 && setequal(man_c$code, c(codes_caller, code_shotspotter)) &&
        setequal(man_c$table, c("historic", "year_to_date")))
raw_c <- rbindlist(lapply(seq_len(nrow(man_c)), function(i) read_raw(cal_dir, man_c$file[i])[, `:=`(source_table = man_c$table[i], file_code = man_c$code[i])]),
                   use.names = TRUE, fill = TRUE)
n_raw_c <- nrow(raw_c)
check("calls: rows raw", fmt(n_raw_c), n_raw_c == sum(as.integer(man_c$rows)), "equal to the manifests' rows")
check("calls: radio_code equals the file's code", fmt(sum(raw_c$radio_code == raw_c$file_code)), all(raw_c$radio_code == raw_c$file_code))
check("calls: rows identical in every column to another row (reported, kept)", fmt(sum(duplicated(raw_c))), NULL)
need_c <- c("cad_evnt_id", "create_date", "incident_date", "incident_time", "nypd_pct_cd", "boro_nm", "patrl_boro_nm", "geo_cd_x",
            "geo_cd_y", "radio_code", "typ_desc", "cip_jobs", "add_ts", "disp_ts", "arrivd_ts", "closng_ts", "latitude", "longitude")
cols_c <- lapply(man_c$file, function(f) header_of(cal_dir, f))
miss_c <- unique(unlist(lapply(cols_c, function(h) setdiff(need_c, h))))
check("calls: every file serves every column the build reads", length(miss_c), length(miss_c) == 0, paste(miss_c, collapse = " "))
check("calls: columns served by one table only", paste(setdiff(Reduce(union, cols_c), Reduce(intersect, cols_c)), collapse = " "))

cal <- raw_c[, .(
  cad_evnt_id = trimws(cad_evnt_id),
  source_table,
  radio_code = trimws(radio_code),
  typ_desc = to_missing(typ_desc),
  cip_jobs = to_missing(cip_jobs),
  create_date = as_date(create_date),
  incident_date = as_date(incident_date),
  # The historic table serves "1899-12-30T00:00:00.000" (a spreadsheet's day zero, no clock time) in
  # place of the incident time for its 2020 rows; that value holds no time and is NA here, counted below.
  incident_time = fifelse(time_ok(trimws(incident_time)), trimws(incident_time), NA_character_),
  add_ts = as_ts(add_ts),
  disp_ts = as_ts(disp_ts),
  arrivd_ts = as_ts(arrivd_ts),
  closng_ts = as_ts(closng_ts),
  precinct = as_int(nypd_pct_cd),
  boro = to_missing(boro_nm),
  patrol_boro = to_missing(patrl_boro_nm),
  x_served = geo_cd_x, y_served = geo_cd_y, lat_served = latitude, lon_served = longitude
)]
cal[, shots_group := fifelse(radio_code == code_shotspotter, "shotspotter", "caller")]
cal[, year := as.integer(format(get(CALL_YEAR_FIELD), "%Y"))]

section("calls: rows, key, dates and times")
check("calls: rows built", fmt(nrow(cal)), nrow(cal) == n_raw_c, "no row dropped")
check("calls: caller rows (nineteen codes)", fmt(sum(cal$shots_group == "caller")), all(cal[shots_group == "caller", radio_code] %in% codes_caller))
check("calls: ShotSpotter rows (10S4; shots_group is defined from the code)", fmt(sum(cal$shots_group == "shotspotter")), NULL)
check("calls: cad_evnt_id present, no blank or placeholder", fmt(sum(!is.na(cal$cad_evnt_id) & !is_missing_raw(cal$cad_evnt_id))),
      !anyNA(cal$cad_evnt_id) && !any(is_missing_raw(cal$cad_evnt_id)))
check("calls: distinct events (cad_evnt_id); the file has no unique key", fmt(uniqueN(cal$cad_evnt_id)), NULL,
      sprintf("%.3f rows per event, at most %d", nrow(cal) / uniqueN(cal$cad_evnt_id), max(cal[, .N, by = cad_evnt_id]$N)))
check("calls: events whose rows span two tables", cal[, uniqueN(source_table), by = cad_evnt_id][V1 > 1, .N], NULL)
check("calls: events whose rows span both groups", cal[, uniqueN(shots_group), by = cad_evnt_id][V1 > 1, .N], NULL)
cat("\nRows per event, by group:\n")
print(cal[, .N, by = .(shots_group, cad_evnt_id)][, .(events = .N), keyby = .(shots_group, rows_per_event = N)])
for (v in c("create_date", "incident_date")) {
  check(sprintf("calls: %s parsed", v), fmt(sum(!is.na(cal[[v]]))), sum(is.na(cal[[v]])) == sum(trimws(raw_c[[v]]) == ""), "NA only where raw is blank")
  check(sprintf("calls: %s range", v), sprintf("%s to %s", min(cal[[v]], na.rm = TRUE), max(cal[[v]], na.rm = TRUE)))
}
day_zero <- trimws(raw_c$incident_time) == "1899-12-30T00:00:00.000"
check("calls: incident_time served as 1899-12-30T00:00:00.000 (no time; NA)", fmt(sum(day_zero)), NULL,
      paste(cal[day_zero, .N, keyby = .(source_table, year)][, sprintf("%s %d: %s", source_table, year, fmt(N))], collapse = "; "))
check("calls: incident_time NA only where blank or day zero", fmt(sum(is.na(cal$incident_time))),
      sum(is.na(cal$incident_time)) == sum(day_zero | trimws(raw_c$incident_time) == ""),
      sprintf("of which blank: %d", sum(trimws(raw_c$incident_time) == "")))
cat("\nShare of rows with an incident time, by year and table:\n")
print(dcast(cal[, .(pct = round(100 * mean(!is.na(incident_time)), 1)), by = .(year, source_table)], year ~ source_table, value.var = "pct"))
for (v in c("add_ts", "disp_ts", "arrivd_ts", "closng_ts")) {
  blank <- trimws(raw_c[[v]]) == ""
  bad <- !blank & is.na(cal[[v]])
  check(sprintf("calls: %s parsed (NA only where blank)", v), fmt(sum(!is.na(cal[[v]]))), sum(bad) == 0,
        sprintf("%s blank; %d not blank and not parsed (another format, or the hour skipped in spring): %s", fmt(sum(blank)), sum(bad),
                paste(head(unique(raw_c[[v]][bad]), 5), collapse = " ")))
}
# A clock time in the hour repeated in autumn (01:00-01:59 on the first Sunday of November) is ambiguous,
# and R reads it as EST or EDT inconsistently. Reported: the rows with any of the four times in that hour.
fall_back <- vapply(2018:2026, function(y) { d <- as.Date(sprintf("%d-11-01", y)) + 0:6; format(d[format(d, "%u") == "7"]) }, "")
in_fall_hour <- Reduce(`|`, lapply(c("add_ts", "disp_ts", "arrivd_ts", "closng_ts"), function(v)
  substr(raw_c[[v]], 1, 10) %in% fall_back & substr(raw_c[[v]], 12, 13) == "01"))
check("calls: rows with a time in the repeated autumn hour (EST or EDT, read inconsistently)", sum(in_fall_hour), NULL,
      sprintf("of them, read as EDT: %d time values", sum(vapply(c("add_ts", "disp_ts", "arrivd_ts", "closng_ts"), function(v)
        sum(substr(raw_c[[v]], 1, 10) %in% fall_back & substr(raw_c[[v]], 12, 13) == "01" & format(cal[[v]], "%Z") == "EDT", na.rm = TRUE), 0))))
check("calls: closing time before the time added (reported)", sum(cal$closng_ts < cal$add_ts, na.rm = TRUE), NULL,
      sprintf("dispatch before added: %d", sum(cal$disp_ts < cal$add_ts, na.rm = TRUE)))
check("calls: incident date on or before the call date", fmt(sum(cal$incident_date <= cal$create_date, na.rm = TRUE)), NULL,
      sprintf("%d after", sum(cal$incident_date > cal$create_date, na.rm = TRUE)))
check("calls: rows whose incident year differs from the call year", sum(format(cal$incident_date, "%Y") != format(cal$create_date, "%Y"), na.rm = TRUE), NULL,
      sprintf("year is the year of %s", CALL_YEAR_FIELD))
check("calls: precinct parsed", fmt(sum(!is.na(cal$precinct))), sum(is.na(cal$precinct)) == sum(trimws(raw_c$nypd_pct_cd) == ""), "NA only where raw is blank")
check("calls: precinct code 0 (no precinct; reported, kept)", sum(cal$precinct == 0L, na.rm = TRUE), NULL)
check("calls: boro is one of the five boroughs or missing", fmt(sum(cal$boro %in% boros)), all(cal$boro %in% boros | is.na(cal$boro)),
      sprintf("%d missing; values: %s", sum(is.na(cal$boro)), paste(setdiff(unique(cal$boro), boros), collapse = " ")))
cat("\nRows by year, table and group:\n")
print(dcast(cal[, .N, by = .(year, source_table, shots_group)], year ~ source_table + shots_group, value.var = "N", fill = 0L))
cat("\nRows by radio code and table:\n")
print(dcast(cal[, .N, by = .(radio_code, typ_desc, source_table)], radio_code + typ_desc ~ source_table, value.var = "N", fill = 0L))
for (v in c("cip_jobs", "boro", "patrol_boro")) {
  cat("\n", v, "\n", sep = "")
  print(cal[, .N, keyby = c(v)])
}

section("calls: points")
add_point(cal, "calls")
print(cal[, .(rows = .N, no_point = sum(is.na(coord_source)), outside_polygons = sum(!is.na(coord_source) & is.na(boro_polygon))), keyby = .(source_table, shots_group)])
cat("\nboro (rows) by borough polygon (columns):\n")
print(table(boro = cal$boro, polygon = cal$boro_polygon, useNA = "ifany"))

# What the rows of one event have in common: the times, the code, the point. Reported for the caption's
# wording (the author's choice 10b); nothing is merged.
multi <- cal[cad_evnt_id %in% cal[, .N, by = cad_evnt_id][N > 1, cad_evnt_id]]
same <- multi[, .(shots_group = shots_group[1], one_add_ts = uniqueN(add_ts) == 1, one_disp_ts = uniqueN(disp_ts) == 1,
                  one_arrivd_ts = uniqueN(arrivd_ts) == 1, one_closng_ts = uniqueN(closng_ts) == 1,
                  one_code = uniqueN(radio_code) == 1, one_point = uniqueN(paste(x_coord_cd, y_coord_cd)) == 1), by = cad_evnt_id]
cat("\nEvents with several rows: share of events whose rows share one value, by group of the first row:\n")
print(same[, .(events = .N, one_add_ts = round(mean(one_add_ts), 3), one_disp_ts = round(mean(one_disp_ts), 3),
               one_arrivd_ts = round(mean(one_arrivd_ts), 3), one_closng_ts = round(mean(one_closng_ts), 3),
               one_code = round(mean(one_code), 3), one_point = round(mean(one_point), 3)), keyby = shots_group])
check("calls: events with several rows", fmt(nrow(same)), NULL, sprintf("%s rows", fmt(nrow(multi))))

setcolorder(cal, c("cad_evnt_id", "source_table", "radio_code", "typ_desc", "shots_group", "cip_jobs", "create_date", "incident_date",
                   "incident_time", "year", "add_ts", "disp_ts", "arrivd_ts", "closng_ts", "precinct", "boro", "boro_polygon", "patrol_boro",
                   "x_coord_cd", "y_coord_cd", "longitude", "latitude", "coord_source", "portal_longitude", "portal_latitude"))

# Benchmark: the rows by code that 01_download.R counted with a query to the portal.
section("calls: benchmark against the portal's counts by code (01_download.R)")
bench <- rbindlist(lapply(c(historic = "d6zx-ckhd", year_to_date = "n2zq-pubd"), function(id) {
  s <- as.data.table(jsonlite::fromJSON(sprintf("1data/source_queries/%s_shot_codes.json", id)))
  s[, .(radio_code, note = as.integer(n))]
}), idcol = "source_table")
bench <- merge(cal[, .(built = .N), by = .(source_table, radio_code)], bench, by = c("source_table", "radio_code"), all = TRUE)
bench[is.na(built), built := 0L][is.na(note), note := 0L]
print(bench[, .(source_table, radio_code, built, note, difference = built - note)])
check("benchmark: calls match the portal's counts by table and code", sprintf("%d of %d", sum(bench$built == bench$note), nrow(bench)), NULL,
      sprintf("total %s against %s", fmt(sum(bench$built)), fmt(sum(bench$note))))
cat("These benchmarks are the portal's own counts, taken earlier by 01_download.R; no outside count of 911 calls by radio code is available.\n")

section("vintage of the raw files (manifests of 05_murders_911_download.R)")
vintage <- function(m, d) m[, .(folder = d, files = .N, portal_rows_updated = paste(unique(portal_rows_updated), collapse = " "),
                                 retrieved = paste(range(retrieved), collapse = " to ")), by = dataset_id]
print(rbind(vintage(man_m, mur_dir), vintage(man_c, cal_dir)), class = FALSE)

# ==== Diagnostics of the two files ========================================================================
section("missing rates of the key variables")
miss_tab <- function(dt, vars, label) {
  data.table(file = label, variable = vars, missing_pct = round(100 * vapply(vars, function(v) mean(is.na(dt[[v]])), 0), 2))
}
print(rbind(
  miss_tab(mur, c("cmplnt_num", "occur_date", "occur_time", "year", "rpt_date", "precinct", "boro", "x_coord_cd", "coord_source", "boro_polygon",
                  "jurisdiction_code", "loc_of_occur_desc", "prem_typ_desc", "vic_age_group", "vic_race", "vic_sex"), "murders"),
  miss_tab(cal, c("cad_evnt_id", "radio_code", "create_date", "incident_date", "incident_time", "year", "add_ts", "disp_ts", "arrivd_ts",
                  "closng_ts", "precinct", "boro", "x_coord_cd", "coord_source", "boro_polygon", "cip_jobs"), "calls")
), class = FALSE)

section("ranges of the numeric and date fields")
range_tab <- function(dt, label) {
  cols <- names(dt)[vapply(dt, function(x) is.numeric(x) || inherits(x, c("Date", "POSIXct")), TRUE)]
  rbindlist(lapply(cols, function(v) {
    x <- dt[[v]]
    if (all(is.na(x))) return(data.table(file = label, field = v, min = "all NA", max = "all NA", mean = "", median = ""))
    data.table(file = label, field = v, min = format(min(x, na.rm = TRUE)), max = format(max(x, na.rm = TRUE)),
               mean = if (is.numeric(x)) format(signif(mean(x, na.rm = TRUE), 7)) else "",
               median = if (is.numeric(x)) format(signif(median(x, na.rm = TRUE), 7)) else format(median(x, na.rm = TRUE)))
  }))
}
print(rbind(range_tab(mur, "murders"), range_tab(cal, "calls")), class = FALSE)
# The rule covers the state-plane points (a point from the served degrees outside this box is reported,
# not acted on); it fails when no row has a point.
city_box <- function(dt) dt[coord_source == "state plane", longitude > -74.3 & longitude < -73.6 & latitude > 40.45 & latitude < 40.95]
for (lb in c("murders", "calls")) {
  dt <- if (lb == "murders") mur else cal
  ok <- city_box(dt)
  check(sprintf("%s: state-plane points within the city's longitude and latitude", lb),
        sprintf("%.3f to %.3f, %.3f to %.3f", min(dt$longitude, na.rm = TRUE), max(dt$longitude, na.rm = TRUE),
                min(dt$latitude, na.rm = TRUE), max(dt$latitude, na.rm = TRUE)),
        length(ok) > 0 && all(ok), sprintf("%d points from the served degrees", dt[coord_source == "portal degrees", .N]))
}

# ---- Save ------------------------------------------------------------------------------------------------
section("checks and save")
diag <- rbindlist(checks)
cat(sprintf("checks: %d PASS, %d FAIL, %d reported without a pass rule\n", sum(diag$pass, na.rm = TRUE), sum(!diag$pass, na.rm = TRUE), sum(is.na(diag$pass))))
if (any(!diag$pass, na.rm = TRUE)) {
  print(diag[pass == FALSE], class = FALSE)
  stop("at least one check failed; the files in 3edited/ are NOT written, read the failures above")
}
# Both files are written to temporary names first, so a failed write never leaves one new file beside
# an old one.
outs <- c(murders = file.path(out_dir, "murders.rds"), calls = file.path(out_dir, "calls_shots.rds"))
saveRDS(mur, paste0(outs[["murders"]], ".tmp"))
saveRDS(cal, paste0(outs[["calls"]], ".tmp"))
stopifnot("could not move the built files into place" = all(file.rename(paste0(outs, ".tmp"), outs)))
cat(sprintf("saved: murders.rds %s x %d (rows raw %s, built %s) | calls_shots.rds %s x %d (rows raw %s, built %s)\n",
            fmt(nrow(mur)), ncol(mur), fmt(n_raw_m), fmt(nrow(mur)), fmt(nrow(cal)), ncol(cal), fmt(n_raw_c), fmt(nrow(cal))))
