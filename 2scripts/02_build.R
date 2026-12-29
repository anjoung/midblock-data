# 02_build.R
#
# Builds the analysis files from the four raw shooting tables: typed columns, missing values recoded,
# and the portal's faults handled as listed below. No table is merged into another. The only rows that
# leave are exact copies of another row in the victims and offenders tables.
#
# Reads:   1data/nypd_shootings/{incidents,victims,offenders,archive}_<id>.csv   (01_download.R)
#          1data/nypd_shootings/manifest.csv                                     what 01_download.R fetched, and when
#          1data/precinct_boundaries/nybb_26d/                                   borough polygons (DCP, 01_download.R)
# Writes:  3edited/incidents.rds   one row per incident (key: incident_key)
#          3edited/victims.rds     one row per victim (key: victim_id)
#          3edited/offenders.rds   one row per recorded offender (key: perp_id)
#                                  (both carry `in_incidents`: whether the incident is in incidents.rds)
#          3edited/archive.rds     one row per raw archive row (no key: an incident repeats once per
#                                  victim-offender pair)
#          4analysis/Tables/build_diagnostics.csv   the checks below, one row per check
#
# Missing values. A value is missing when the field is blank or holds a placeholder: "(null)", "NONE",
# "UNKNOWN" or "U", in any case (the author's rule, 2026-12-10). Every *_desc, age, sex and race field,
# `boro` and the two id fields are recoded to NA on that rule. Values outside the documented categories (an age group such as "1020")
# are left as they are and printed; what to do with them is not decided here.
#
# Faults of the portal's files that the build handles (each is counted in the log):
#   - incidents: the `latitude` column holds longitudes and `longitude` holds latitudes in most rows.
#     Location comes from the state-plane columns (x_coord_cd, y_coord_cd, EPSG:2263, feet), and
#     longitude and latitude (EPSG:4326) are derived from them, so the two output columns mean what
#     their names say. A row whose state-plane values are not state-plane values takes its point from
#     the portal's two degree columns, told apart by their values (`coord_source` says which).
#   - incidents: `boro` holds the patrol borough codes PBXN and PBXS (Bronx North and South) in some
#     rows. `boro_recorded` keeps the value as served; `boro` reads both codes as BRONX.
#   - victims, offenders: some rows are served two or three times, identical in every column.
#     The build keeps one and records the number served in `raw_copies`.
#   - victims: one row is blank except for its incident key. It is kept, with a missing victim_id.
#   - archive: the 2024 rows carry thousands separators in the state-plane columns ("1,019,164"), and
#     some carry a one-digit hour ("3:00:00"), padded to "03:00:00".
#
# The files in 3edited/ are written only when every check with a rule passes.
# Run from the repo root:  Rscript 2scripts/02_build.R > 3logs/02_build.log 2>&1

library(data.table)
library(sf)

raw_dir <- "1data/nypd_shootings"
out_dir <- "3edited"
tab_dir <- "4analysis/Tables"
# Midblock: run from the repo root; the build makes its own folders, which git ignores.
stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
for (d in c("1data", "3edited", "4analysis")) dir.create(d, showWarnings = FALSE, recursive = TRUE)
dir.create(tab_dir, showWarnings = FALSE)

checks <- list()
# pass = NULL: reported, no rule. Otherwise one TRUE or FALSE; a rule that cannot be evaluated fails.
check <- function(name, value, pass = NULL, note = "") {
  if (is.null(pass)) {
    pass <- NA
  } else {
    pass <- length(pass) == 1 && isTRUE(pass)
  }
  value <- if (length(value) == 1) as.character(value) else "(not one value)"
  note <- paste(note, collapse = " ")
  checks[[length(checks) + 1]] <<- data.table(check = name, value = value, pass = pass, note = note)
  cat(sprintf("%-62s %-14s %s %s\n", name, as.character(value), ifelse(is.na(pass), "", ifelse(pass, "PASS", "FAIL")), note))
}
section <- function(x) cat("\n==== ", x, " ", strrep("=", max(0, 90 - nchar(x))), "\n", sep = "")

read_raw <- function(name) {
  f <- list.files(raw_dir, pattern = paste0("^", name, "_.*\\.csv$"), full.names = TRUE)
  stopifnot("expected one raw file per table" = length(f) == 1)
  fread(f, colClasses = "character", na.strings = NULL, encoding = "UTF-8", showProgress = FALSE)
}

placeholders <- c("", "(NULL)", "NONE", "UNKNOWN", "U")
to_missing <- function(x) {
  x <- trimws(x)
  x[toupper(x) %in% placeholders] <- NA_character_
  x
}
# share of a raw character column that the rule turns into NA, split into blank and placeholder
missing_split <- function(x) {
  x <- trimws(x)
  c(blank = mean(x == ""), placeholder = mean(x != "" & toupper(x) %in% placeholders))
}
as_date <- function(x) as.Date(substr(x, 1, 10), format = "%Y-%m-%d")

manifest <- fread(file.path(raw_dir, "manifest.csv"), colClasses = "character")
stopifnot("the manifest lacks a table; rerun 01_download.R" = all(c("incidents", "victims", "offenders", "archive") %in% manifest$name))

vint <- manifest[name %in% c("incidents", "victims", "offenders"), portal_rows_updated]
check("collection: incidents, victims and offenders share one portal update date", paste(unique(vint), collapse = " "), uniqueN(vint) == 1,
      if (uniqueN(vint) == 1) "" else
        "to fetch them again, delete the three files of 1data/nypd_shootings/ and their manifest rows, then run the build from 01")

# ---- Incidents -----------------------------------------------------------------------------------
section("incidents (5ucz-vwe8)")
raw <- read_raw("incidents")
n_raw <- nrow(raw)

inc <- raw[, .(
  incident_key,
  occur_date = as_date(occur_date),
  occur_time,
  boro_recorded = to_missing(boro),
  precinct = as.integer(precinct),
  jurisdiction_code = as.integer(jurisdiction_code),
  loc_of_occur_desc = to_missing(loc_of_occur_desc),
  loc_classfctn_desc = to_missing(loc_classfctn_desc),
  location_desc = to_missing(location_desc),
  x_coord_cd = as.numeric(x_coord_cd),
  y_coord_cd = as.numeric(y_coord_cd)
)]
inc[, boro := fifelse(boro_recorded %in% c("PBXN", "PBXS"), "BRONX", boro_recorded)]
inc[, year := as.integer(format(occur_date, "%Y"))]
inc[, occur_hour := as.integer(substr(occur_time, 1, 2))]
inc[, occur_minute := as.integer(substr(occur_time, 4, 5))]

check("incidents: rows raw", n_raw)
check("incidents: rows built", nrow(inc), nrow(inc) == n_raw, "no row dropped")
check("incidents: rows match the manifest", manifest[name == "incidents", rows], nrow(inc) == as.integer(manifest[name == "incidents", rows]))
check("incidents: incident_key unique", uniqueN(inc$incident_key), uniqueN(inc$incident_key) == nrow(inc))
check("incidents: occur_date parsed", sum(!is.na(inc$occur_date)), !anyNA(inc$occur_date))
check("incidents: occur_time is HH:MM:SS", sum(grepl("^\\d{2}:\\d{2}:\\d{2}$", inc$occur_time)), all(grepl("^\\d{2}:\\d{2}:\\d{2}$", inc$occur_time)))
check("incidents: hour in 0-23, minute in 0-59", "", all(inc$occur_hour %in% 0:23) && all(inc$occur_minute %in% 0:59))
check("incidents: first occur_date", format(min(inc$occur_date)))
check("incidents: last occur_date", format(max(inc$occur_date)))
check("incidents: precinct parsed", sum(!is.na(inc$precinct)), sum(is.na(inc$precinct)) == sum(trimws(raw$precinct) == ""), "NA only where raw is blank")
check("incidents: jurisdiction_code parsed", sum(!is.na(inc$jurisdiction_code)), sum(is.na(inc$jurisdiction_code)) == sum(!grepl("^\\d+$", trimws(raw$jurisdiction_code))), "NA only where raw is not a number")
check("incidents: boro_recorded is PBXN or PBXS, read as BRONX", sum(inc$boro_recorded %in% c("PBXN", "PBXS")), NULL,
  if (any(inc$boro_recorded %in% c("PBXN", "PBXS"))) paste(inc[boro_recorded %in% c("PBXN", "PBXS"), sprintf("%d-%d", min(year), max(year))], "by year of occurrence") else "")
check("incidents: boro is one of the five boroughs", sum(inc$boro %in% c("BRONX", "BROOKLYN", "MANHATTAN", "QUEENS", "STATEN ISLAND")),
  all(inc$boro %in% c("BRONX", "BROOKLYN", "MANHATTAN", "QUEENS", "STATEN ISLAND")))
check("incidents: coordinates present", sum(!is.na(inc$x_coord_cd) & !is.na(inc$y_coord_cd)), !anyNA(inc$x_coord_cd) && !anyNA(inc$y_coord_cd))

# The portal's two degree columns, told apart by value: in New York City a latitude is near 40.7 and a
# longitude near -73.9, so the smaller of the pair is the longitude whatever the column is called.
p1 <- as.numeric(raw$latitude)
p2 <- as.numeric(raw$longitude)
portal_lon <- pmin(p1, p2)
portal_lat <- pmax(p1, p2)
in_city <- function(lon, lat) !is.na(lon) & !is.na(lat) & lon < -73 & lon > -74.5 & lat > 40 & lat < 41.2
deg_ok <- in_city(portal_lon, portal_lat) # the portal's pair is a point in the city
holder <- fifelse(!deg_ok, "neither", fifelse(p1 < 0, "latitude", "longitude")) # the column that holds the longitude
check("incidents: rows where the portal's `latitude` holds the longitude", sum(holder == "latitude"), NULL,
  sprintf("%d rows hold it in `longitude`, %d in neither", sum(holder == "longitude"), sum(holder == "neither")))
cat("\nRows by year and by which portal column holds the longitude:\n")
print(dcast(data.table(year = inc$year, column = holder), year ~ column, fun.aggregate = length, value.var = "column"))

# State-plane values inside the city's extent (EPSG:2263, feet); anything else is not a state-plane point.
plane_ok <- function(x, y) !is.na(x) & !is.na(y) & x > 900000 & x < 1080000 & y > 110000 & y < 280000
sp_ok <- plane_ok(inc$x_coord_cd, inc$y_coord_cd)
stopifnot("a row has neither a state-plane point nor portal degrees" = all(sp_ok | deg_ok))
inc[, coord_source := fifelse(sp_ok, "state plane", "portal degrees")]
check("incidents: state-plane values are state-plane points", sum(sp_ok), NULL,
  sprintf("%d not: %s", sum(!sp_ok), paste(inc[!sp_ok, sprintf("%s (x %s, y %s)", incident_key, x_coord_cd, y_coord_cd)], collapse = "; ")))
if (any(!sp_ok)) {
  fix <- st_coordinates(st_transform(st_as_sf(data.frame(lon = portal_lon[!sp_ok], lat = portal_lat[!sp_ok]), coords = c("lon", "lat"), crs = 4326), 2263))
  inc[!sp_ok, `:=`(x_coord_cd = round(fix[, 1]), y_coord_cd = round(fix[, 2]))]
}
pts <- st_as_sf(inc[, .(incident_key, x_coord_cd, y_coord_cd)], coords = c("x_coord_cd", "y_coord_cd"), crs = 2263)
ll <- st_coordinates(st_transform(pts, 4326))
inc[, longitude := ll[, 1]]
inc[, latitude := ll[, 2]]
check("incidents: portal degree columns are not a point in the city", sum(!deg_ok), NULL,
  sprintf("%s; the state-plane point is used", paste(sprintf("%s (%s, %s)", inc$incident_key[!deg_ok], raw$latitude[!deg_ok], raw$longitude[!deg_ok]), collapse = "; ")))
gap <- pmax(abs(portal_lon - inc$longitude), abs(portal_lat - inc$latitude))[deg_ok]
check("incidents: derived point equals the portal's point (max gap, degrees)", signif(max(gap), 3), max(gap) < 1e-4, "where the portal has one; 1e-4 degrees is about 30 ft")

# The borough polygon each point falls in, to compare with the recorded borough (the patrol borough).
boro_shp <- list.files("1data/precinct_boundaries/nybb_26d", pattern = "\\.shp$", recursive = TRUE, full.names = TRUE)
stopifnot("borough polygons not found; run 01_download.R" = length(boro_shp) == 1)
nybb <- st_make_valid(st_transform(st_read(boro_shp, quiet = TRUE), 2263))
hit <- st_join(pts, nybb["BoroName"], join = st_intersects, left = TRUE)
hit <- as.data.table(st_drop_geometry(hit))
check("incidents: points that fall in more than one borough polygon", hit[, .N, by = incident_key][N > 1, .N], hit[, .N, by = incident_key][N > 1, .N] == 0)
hit <- hit[, .(boro_polygon = toupper(BoroName[1])), by = incident_key]
stopifnot(!anyDuplicated(hit$incident_key), !anyDuplicated(inc$incident_key))
inc <- merge(inc, hit, by = "incident_key", all.x = TRUE, sort = FALSE)
check("incidents: rows after the borough polygon join", nrow(inc), nrow(inc) == n_raw, "left join; both sides have a unique key")
check("incidents: point inside a borough polygon", sum(!is.na(inc$boro_polygon)), NULL, sprintf("%d outside (shoreline, piers, bridges)", sum(is.na(inc$boro_polygon))))
check("incidents: boro equals the polygon's borough", sum(inc$boro == inc$boro_polygon, na.rm = TRUE), NULL,
  sprintf("%d differ (the recorded borough is the patrol borough)", sum(inc$boro != inc$boro_polygon, na.rm = TRUE)))
cat("\nboro (rows) by borough polygon (columns):\n")
print(table(boro = inc$boro, polygon = inc$boro_polygon, useNA = "ifany"))

setcolorder(inc, c(
  "incident_key", "occur_date", "year", "occur_time", "occur_hour", "occur_minute", "boro", "boro_recorded", "boro_polygon", "precinct",
  "jurisdiction_code", "loc_of_occur_desc", "loc_classfctn_desc", "location_desc", "x_coord_cd", "y_coord_cd", "longitude", "latitude", "coord_source"
))
setkey(inc, incident_key)

cat("\nIncidents by year:\n")
print(inc[, .N, keyby = year])
cat("\nCategory values after the missing-value rule:\n")
for (v in c("boro", "boro_recorded", "jurisdiction_code", "loc_of_occur_desc", "loc_classfctn_desc")) {
  cat("\n", v, "\n", sep = "")
  print(inc[, .N, keyby = c(v)])
}
cat("\nlocation_desc\n")
print(inc[, .N, by = location_desc][order(-N)])

# ---- Victims -------------------------------------------------------------------------------------
section("victims (pztn-9bne)")
raw_v <- read_raw("victims")
n_raw_v <- nrow(raw_v)
n_distinct_v <- n_raw_v - sum(duplicated(raw_v)) # counted before the copies are collapsed
# Rows served more than once, identical in every column: keep one, record how many were served.
raw_v <- raw_v[, .(raw_copies = .N), by = names(raw_v)]
vic <- raw_v[, .(
  incident_key, victim_id = to_missing(victim_id), raw_copies,
  victim_age_group = to_missing(victim_age_group),
  victim_sex = to_missing(victim_sex),
  victim_race = to_missing(victim_race),
  murder = fifelse(trimws(stat_murder_flg) == "Y", TRUE, fifelse(trimws(stat_murder_flg) == "N", FALSE, NA))
)]
check("victims: rows raw", n_raw_v, n_raw_v == as.integer(manifest[name == "victims", rows]), "matches the manifest")
check("victims: exact copies of another row, dropped", n_raw_v - nrow(vic), NULL,
  sprintf("%.1f%% of raw rows; %d victims served twice, %d three times", 100 * (n_raw_v - nrow(vic)) / n_raw_v, sum(vic$raw_copies == 2), sum(vic$raw_copies == 3)))
check("victims: rows built", nrow(vic), nrow(vic) == n_distinct_v && sum(vic$raw_copies) == n_raw_v, "the distinct raw rows, counted independently")
check("victims: rows with no victim_id", sum(is.na(vic$victim_id)), NULL, paste("incident", paste(vic[is.na(victim_id), incident_key], collapse = " ")))
check("victims: victim_id unique", uniqueN(vic$victim_id), uniqueN(vic$victim_id) == nrow(vic))
copies_v <- merge(vic[raw_copies > 1, .(incident_key, raw_copies)], inc[, .(incident_key, year)], by = "incident_key", all.x = TRUE)
cat("\nVictims served more than once, by year of the incident:\n")
print(copies_v[, .N, keyby = .(year, raw_copies)])
check("victims: murder flag is Y or N", sum(!is.na(vic$murder)), NULL, sprintf("%d neither", sum(is.na(vic$murder))))
check("victims: distinct incidents", uniqueN(vic$incident_key))
v_not_i <- setdiff(vic$incident_key, inc$incident_key)
i_not_v <- setdiff(inc$incident_key, vic$incident_key)
check("victims: incidents absent from the incidents table", length(v_not_i), NULL, paste(head(v_not_i, 10), collapse = " "))
check("incidents with no victim row", length(i_not_v), length(i_not_v) == 0, paste(head(i_not_v, 10), collapse = " "))
vic[, in_incidents := incident_key %in% inc$incident_key]
cat("\nVictims per incident (incidents in the incidents table):\n")
print(vic[in_incidents == TRUE, .N, by = incident_key][, .(incidents = .N), keyby = .(victims = N)])
setkey(vic, victim_id)
for (v in c("victim_age_group", "victim_sex", "victim_race", "murder")) {
  cat("\n", v, "\n", sep = "")
  print(vic[, .N, keyby = c(v)])
}

# ---- Offenders -----------------------------------------------------------------------------------
section("offenders (gdk4-mbsv)")
raw_o <- read_raw("offenders")
n_raw_o <- nrow(raw_o)
n_distinct_o <- n_raw_o - sum(duplicated(raw_o))
raw_o <- raw_o[, .(raw_copies = .N), by = names(raw_o)]
off <- raw_o[, .(
  incident_key, perp_id = to_missing(perp_id), raw_copies,
  perp_age_group = to_missing(perp_age_group),
  perp_sex = to_missing(perp_sex),
  perp_race = to_missing(perp_race)
)]
check("offenders: rows raw", n_raw_o, n_raw_o == as.integer(manifest[name == "offenders", rows]), "matches the manifest")
check("offenders: exact copies of another row, dropped", n_raw_o - nrow(off), NULL,
  sprintf("%.1f%% of raw rows; %d offenders served twice, %d three times", 100 * (n_raw_o - nrow(off)) / n_raw_o, sum(off$raw_copies == 2), sum(off$raw_copies == 3)))
check("offenders: rows built", nrow(off), nrow(off) == n_distinct_o && sum(off$raw_copies) == n_raw_o, "the distinct raw rows, counted independently")
check("offenders: perp_id unique", uniqueN(off$perp_id), uniqueN(off$perp_id) == nrow(off) && !anyNA(off$perp_id))
check("offenders: distinct incidents", uniqueN(off$incident_key))
o_not_i <- setdiff(off$incident_key, inc$incident_key)
check("offenders: incidents absent from the incidents table", length(o_not_i), NULL, paste(head(o_not_i, 10), collapse = " "))
off[, in_incidents := incident_key %in% inc$incident_key]
check("incidents with no offender row", length(setdiff(inc$incident_key, off$incident_key)), NULL,
  sprintf("%.1f%% of incidents", 100 * mean(!inc$incident_key %in% off$incident_key)))
setkey(off, perp_id)
for (v in c("perp_age_group", "perp_sex", "perp_race")) {
  cat("\n", v, "\n", sep = "")
  print(off[, .N, keyby = c(v)])
}

# ---- Archive -------------------------------------------------------------------------------------
section("archive (833y-fsy8)")
raw_a <- read_raw("archive")
as_plane <- function(x) as.numeric(gsub(",", "", x, fixed = TRUE)) # "1,019,164" in the 2024 rows
check("archive: rows with thousands separators in x_coord_cd", sum(grepl(",", raw_a$x_coord_cd, fixed = TRUE)), NULL,
  paste("years", paste(sort(unique(substr(raw_a$occur_date[grepl(",", raw_a$x_coord_cd, fixed = TRUE)], 1, 4))), collapse = " ")))
arc <- raw_a[, .(
  incident_key,
  occur_date = as_date(occur_date),
  occur_time,
  boro = to_missing(boro),
  precinct = as.integer(precinct),
  jurisdiction_code = as.integer(jurisdiction_code),
  loc_of_occur_desc = to_missing(loc_of_occur_desc),
  loc_classfctn_desc = to_missing(loc_classfctn_desc),
  location_desc = to_missing(location_desc),
  murder = fifelse(tolower(trimws(statistical_murder_flag)) == "true", TRUE, fifelse(tolower(trimws(statistical_murder_flag)) == "false", FALSE, NA)),
  perp_age_group = to_missing(perp_age_group),
  perp_sex = to_missing(perp_sex),
  perp_race = to_missing(perp_race),
  vic_age_group = to_missing(vic_age_group),
  vic_sex = to_missing(vic_sex),
  vic_race = to_missing(vic_race),
  x_coord_cd = as_plane(x_coord_cd),
  y_coord_cd = as_plane(y_coord_cd),
  portal_longitude = as.numeric(longitude),
  portal_latitude = as.numeric(latitude)
)]
arc[, year := as.integer(format(occur_date, "%Y"))]
short_time <- grepl("^[0-9]:[0-9]{2}:[0-9]{2}$", arc$occur_time) # "3:00:00" in the 2024 rows
check("archive: rows with a one-digit hour in occur_time, padded", sum(short_time), NULL, paste("years", paste(sort(unique(arc$year[short_time])), collapse = " ")))
arc[short_time, occur_time := paste0("0", occur_time)]
ll_a <- st_coordinates(st_transform(st_as_sf(arc[, .(x_coord_cd, y_coord_cd)], coords = c("x_coord_cd", "y_coord_cd"), crs = 2263), 4326))
arc[, longitude := ll_a[, 1]]
arc[, latitude := ll_a[, 2]]
check("archive: rows raw", nrow(raw_a))
check("archive: rows built", nrow(arc), nrow(arc) == nrow(raw_a), "no row dropped")
check("archive: rows match the manifest", manifest[name == "archive", rows], nrow(arc) == as.integer(manifest[name == "archive", rows]))
check("archive: distinct incidents", uniqueN(arc$incident_key), NULL, sprintf("%.2f rows per incident", nrow(arc) / uniqueN(arc$incident_key)))
check("archive: occur_date parsed", sum(!is.na(arc$occur_date)), !anyNA(arc$occur_date))
check("archive: last occur_date", format(max(arc$occur_date)))
check("archive: state-plane coordinates present", sum(!is.na(arc$x_coord_cd) & !is.na(arc$y_coord_cd)), !anyNA(arc$x_coord_cd) && !anyNA(arc$y_coord_cd))
check("archive: state-plane values are state-plane points", sum(plane_ok(arc$x_coord_cd, arc$y_coord_cd)), all(plane_ok(arc$x_coord_cd, arc$y_coord_cd)))
check("archive: derived longitude and latitude within the city's range", sprintf("%.3f to %.3f, %.3f to %.3f", min(arc$longitude), max(arc$longitude), min(arc$latitude), max(arc$latitude)),
  all(arc$longitude > -74.3 & arc$longitude < -73.6 & arc$latitude > 40.45 & arc$latitude < 40.95))
check("archive: occur_time is HH:MM:SS", sum(grepl("^\\d{2}:\\d{2}:\\d{2}$", arc$occur_time)), all(grepl("^\\d{2}:\\d{2}:\\d{2}$", arc$occur_time)))
check("archive: precinct parsed", sum(!is.na(arc$precinct)), sum(is.na(arc$precinct)) == sum(trimws(raw_a$precinct) == ""), "NA only where raw is blank")
check("archive: jurisdiction_code parsed", sum(!is.na(arc$jurisdiction_code)), sum(is.na(arc$jurisdiction_code)) == sum(!grepl("^\\d+$", trimws(raw_a$jurisdiction_code))), "NA only where raw is not a number")
check("archive: murder flag is true or false", sum(!is.na(arc$murder)), !anyNA(arc$murder))
check("archive: portal degrees absent, derived from state plane", sum(is.na(arc$portal_latitude) | is.na(arc$portal_longitude)))
gap_a <- pmax(abs(arc$portal_longitude - arc$longitude), abs(arc$portal_latitude - arc$latitude))
check("archive: derived point equals the portal's point (max gap, degrees)", signif(max(gap_a, na.rm = TRUE), 3), max(gap_a, na.rm = TRUE) < 1e-4,
  sprintf("where the portal has one (%d rows)", sum(!is.na(gap_a))))

# The archive against the collection, through 2024
a_keys <- unique(arc$incident_key)
c_keys <- inc[occur_date <= as.Date("2024-12-31"), incident_key]
check("archive incidents absent from incidents (through 2024)", length(setdiff(a_keys, c_keys)), NULL, paste(head(setdiff(a_keys, c_keys), 10), collapse = " "))
check("archive incidents absent from incidents (any year)", length(setdiff(a_keys, inc$incident_key)), NULL, paste(head(setdiff(a_keys, inc$incident_key), 10), collapse = " "))
check("incidents through 2024 absent from the archive", length(setdiff(c_keys, a_keys)), NULL, paste(head(setdiff(c_keys, a_keys), 10), collapse = " "))
both <- merge(unique(arc[, .(incident_key, a_date = occur_date, a_pct = precinct, a_x = x_coord_cd, a_y = y_coord_cd)], by = "incident_key"),
  inc[, .(incident_key, occur_date, precinct, x_coord_cd, y_coord_cd)], by = "incident_key")
check("shared incidents: same date in both", sum(both$a_date == both$occur_date), NULL,
  sprintf("%d differ: %s", sum(both$a_date != both$occur_date), paste(both[a_date != occur_date, incident_key], collapse = " ")))
check("shared incidents: same precinct in both", sum(both$a_pct == both$precinct), NULL,
  sprintf("%d differ: %s", sum(both$a_pct != both$precinct), paste(both[a_pct != precinct, incident_key], collapse = " ")))
far <- sqrt((both$a_x - both$x_coord_cd)^2 + (both$a_y - both$y_coord_cd)^2)
check("shared incidents: same state-plane point in both (within 1 ft)", sum(far <= 1), NULL, sprintf("%d differ, the largest by %s ft", sum(far > 1), format(round(max(far)), big.mark = ",")))
both[, far_ft := far]
both[, moved := cut(far_ft, c(-Inf, 1, 50, 300, 1000, 5280, Inf), labels = c("0-1 ft", "1-50 ft", "50-300 ft", "300-1,000 ft", "1,000 ft-1 mi", "over 1 mi"))]
cat("
Distance between the archive's point and the collection's point, shared incidents:
")
print(both[, .N, keyby = moved])
cat("
The same, by year of occurrence (share of incidents more than 1 ft apart, and more than 300 ft):
")
print(both[, .(incidents = .N, pct_over_1ft = round(100 * mean(far_ft > 1), 1), pct_over_300ft = round(100 * mean(far_ft > 300), 1)), keyby = .(year = as.integer(format(occur_date, "%Y")))])

# ---- Missing rates and ranges --------------------------------------------------------------------
section("share missing, by table and variable (blank and placeholder shown apart, counted together)")
miss <- rbindlist(list(
  rbindlist(lapply(c("precinct", "jurisdiction_code", "loc_of_occur_desc", "loc_classfctn_desc", "location_desc", "x_coord_cd", "y_coord_cd", "occur_date", "occur_time"),
    function(v) data.table(table = "incidents", variable = v, t(missing_split(raw[[v]])), missing = mean(is.na(inc[[v]]))))),
  data.table(table = "incidents", variable = "boro", t(missing_split(raw$boro)), missing = mean(is.na(inc$boro))),
  rbindlist(lapply(c("victim_age_group", "victim_sex", "victim_race", "stat_murder_flg"),
    function(v) data.table(table = "victims", variable = v, t(missing_split(raw_v[[v]])), missing = mean(is.na(vic[[if (v == "stat_murder_flg") "murder" else v]]))))),
  rbindlist(lapply(c("perp_age_group", "perp_sex", "perp_race"),
    function(v) data.table(table = "offenders", variable = v, t(missing_split(raw_o[[v]])), missing = mean(is.na(off[[v]]))))),
  rbindlist(lapply(c("boro", "loc_of_occur_desc", "loc_classfctn_desc", "location_desc", "perp_age_group", "perp_sex", "perp_race", "vic_age_group", "vic_sex", "vic_race"),
    function(v) data.table(table = "archive", variable = v, t(missing_split(raw_a[[v]])), missing = mean(is.na(arc[[v]])))))
))
print(miss[, .(table, variable, blank_pct = round(100 * blank, 2), placeholder_pct = round(100 * placeholder, 2), missing_pct = round(100 * missing, 2))])
check("missing share equals blank plus placeholder, every text variable", "",
  all(abs(miss[!variable %in% c("precinct", "jurisdiction_code", "x_coord_cd", "y_coord_cd", "occur_date", "occur_time", "stat_murder_flg"), missing - blank - placeholder]) < 1e-12))

section("ranges of the numeric fields of incidents")
rng <- inc[, lapply(.SD, function(x) c(min(x, na.rm = TRUE), median(x, na.rm = TRUE), mean(x, na.rm = TRUE), max(x, na.rm = TRUE))),
  .SDcols = c("precinct", "x_coord_cd", "y_coord_cd", "longitude", "latitude", "occur_hour", "occur_minute")]
print(cbind(stat = c("min", "median", "mean", "max"), round(rng, 4)))
check("incidents: longitude within the city's range", sprintf("%.3f to %.3f", min(inc$longitude), max(inc$longitude)), all(inc$longitude > -74.3 & inc$longitude < -73.6))
check("incidents: latitude within the city's range", sprintf("%.3f to %.3f", min(inc$latitude), max(inc$latitude)), all(inc$latitude > 40.45 & inc$latitude < 40.95))

section("ranges of the numeric fields of the archive")
rng_a <- arc[, lapply(.SD, function(x) c(min(x, na.rm = TRUE), median(x, na.rm = TRUE), mean(x, na.rm = TRUE), max(x, na.rm = TRUE))),
  .SDcols = c("precinct", "x_coord_cd", "y_coord_cd", "longitude", "latitude")]
print(cbind(stat = c("min", "median", "mean", "max"), round(rng_a, 4)))

# ---- Save ----------------------------------------------------------------------------------------
section("checks and save")
diag <- rbindlist(checks)
fwrite(diag, file.path(tab_dir, "build_diagnostics.csv"))
cat(sprintf("checks: %d PASS, %d FAIL, %d reported without a pass rule\n", sum(diag$pass, na.rm = TRUE), sum(!diag$pass, na.rm = TRUE), sum(is.na(diag$pass))))
cat("Benchmark: the raw row counts are checked against the portal's own counts in 01_download.R. No source outside the portal is compared here; the NYPD's published year-end shooting counts are a candidate.\n")
if (any(!diag$pass, na.rm = TRUE)) {
  print(diag[pass == FALSE])
  stop("at least one check failed; the files in 3edited/ are NOT rewritten, read the failures above")
}
saveRDS(inc, file.path(out_dir, "incidents.rds"))
saveRDS(vic, file.path(out_dir, "victims.rds"))
saveRDS(off, file.path(out_dir, "offenders.rds"))
saveRDS(arc, file.path(out_dir, "archive.rds"))
cat(sprintf("saved: incidents %d x %d | victims %d x %d | offenders %d x %d | archive %d x %d\n",
  nrow(inc), ncol(inc), nrow(vic), ncol(vic), nrow(off), ncol(off), nrow(arc), ncol(arc)))
