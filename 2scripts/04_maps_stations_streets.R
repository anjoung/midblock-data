# 04_maps_stations_streets.R
#
# Two more versions of the all-years shooting map of 03_maps.R (map_all_years.png): one with the 78
# precinct station houses, one with major streets (the author's choices 1-4 of
# 2026-12-10 and the answers of 2026-12-10 and 2026-12-20). Describes only:
# nothing is estimated or tested, and no layer is joined to the shooting data beyond being drawn with it.
#
# Reads:   3edited/incidents.rds                        one row per incident (02_build.R)
#          1data/precinct_boundaries/nybb_26d/          borough polygons (DCP, 2026 vintage)
#          1data/precinct_boundaries/nypp_26d/          police precinct polygons (DCP, 2026 vintage)
#          1data/street_centerline/nyclion_26d/lion/lion.gdb   LION 26D street centerlines (DCP)
#          NYC Open Data 67g2-p84d                      DCP Facilities Database, its police rows
#          1data/hand/stations_filled_by_hand.csv       NYPD precinct page addresses of the 12 precincts the
#                                                       author's rule takes from a page (read in a browser:
#                                                       nyc.gov refuses scripted requests; hand-built, in git)
#          1data/hand/stations_nypd_pages_all.csv       the same for all 78 precincts (the 40th; a check)
#          DCP GeoSearch (geosearch.planninglabs.nyc)   the city's PAD geocoder, for the page addresses
# Writes:  1data/facilities/67g2-p84d_police.csv        as served (raw, never edited)
#          1data/facilities/67g2-p84d_meta.json         portal metadata (update date)
#          1data/facilities/geosearch/pct_NNN.json      GeoSearch answers for the page addresses, as served
#          1data/facilities/geosearch/name_pct_NNN.json GeoSearch answers for "N PRECINCT STATIONHOUSE", as served
#          1data/facilities/manifest.csv                file, source, URL, retrieval time, bytes, md5, rows
#          1data/street_functional_class/               NYSDOT functional class layer: its description, the count,
#                                                       and the city's principal-arterial records (geojson pages),
#                                                       as served, with manifest.csv
#          4analysis/Figures/map_all_years_stations.png       version 1: station houses
#          4analysis/Figures/map_all_years_streets_truck.png  version 2: LION highways and truck routes
#          4analysis/Figures/map_all_years_streets_fhwa.png   version 3: FHWA principal arterials (NYSDOT)
#          4analysis/Tables/map_stations.csv            one row per station house
#          4analysis/Tables/map_major_streets_summary.csv     segments and miles by rule, class, borough
#          3edited/streets_truck_rule.gpkg, 3edited/streets_federal_rule.gpkg   the two street layers as drawn,
#                                                       EPSG:2263 (14_open_files.R copies them to 4analysis/open/)
#
# Version 3 (FHWA functional class, NYSDOT): on 2026-12-10 every NYSDOT host reset the connection and the
# version was dropped; on 2026-12-20 the hosts answered, and the layer is saved and drawn (current records).
#
# Choices (the author's, with the answers of 2026-12-10 and 2026-12-20):
#   - the static all-years map only (choice 1); one dot per incident 2006-2025, 30% opacity, as 03_maps.R;
#   - stations (choice 2): the 78 precinct station houses at their current locations, no housing, transit or
#     satellite sites. Facilities rows of type POLICE STATION are matched to precincts by name; a precinct
#     with no match, the 22nd, 33rd and 49th, and the 40th (moved), take the address on the precinct's NYPD
#     page, geocoded with DCP GeoSearch; the 7th and 22nd, whose page addresses GeoSearch cannot place, take
#     the city's place name for the station house (PAD, through GeoSearch);
#   - major streets (choice 3): LION 26D roadbed view (RB_Layer B or R), a segment is major if RW_TYPE is 2
#     (highway) or TRUCK_ROUTE_TYPE is 2 or 3 (local or through truck route); highways drawn heavier;
#   - federal rule (choice 4): NYSDOT functional class 11, 12, 14 (principal arterial and above), current
#     records only, in the five boroughs; interstates and expressways drawn heavier.
# Every map is drawn in EPSG:2263 (NY Long Island state plane, feet).
#
# A raw file is fetched once; a rerun reads what is saved. To refresh one, delete it with its manifest row.
# No request carries personal information: no app token, no user name, R's default user agent.
#
# Run from the repo root:  Rscript 2scripts/04_maps_stations_streets.R > 3logs/04_maps_stations_streets.log 2>&1

library(data.table)
library(sf)
# GeoPackages record when they were last changed; a fixed date makes a rebuild give the same bytes.
Sys.setenv(OGR_CURRENT_DATE = "2026-01-01T00:00:00.000Z")
library(ggplot2)
library(jsonlite)

# Midblock: run from the repo root; the build makes its own folders, which git ignores.
stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
for (d in c("1data", "3edited", "3logs", "4analysis")) dir.create(d, showWarnings = FALSE, recursive = TRUE)
fig_dir <- "4analysis/Figures"
tab_dir <- "4analysis/Tables"
fac_dir <- "1data/facilities"
geo_dir <- file.path(fac_dir, "geosearch")
hand_dir <- "1data/hand"   # Midblock: the hand-built station files, in git
lion_gdb <- "1data/street_centerline/nyclion_26d/lion/lion.gdb"
dir.create(geo_dir, showWarnings = FALSE, recursive = TRUE)
portal <- "https://data.cityofnewyork.us"
options(timeout = 120)
run_start <- Sys.time()
cat(R.version.string, "|", paste(sprintf("%s %s", c("data.table", "sf", "ggplot2", "jsonlite"),
    sapply(c("data.table", "sf", "ggplot2", "jsonlite"), function(p) as.character(packageVersion(p)))), collapse = ", "),
    "| run", format(run_start, "%Y-%m-%d %H:%M:%S %Z"), "\n")

# Checks: pass = NULL is reported with no rule; otherwise one TRUE or FALSE, and a rule that cannot be
# evaluated fails. The script stops at the end if any failed.
checks <- list()
check <- function(name, value, pass = NULL, note = "") {
  pass <- if (is.null(pass)) NA else length(pass) == 1 && isTRUE(pass)
  value <- if (length(value) == 1) as.character(value) else "(not one value)"
  checks[[length(checks) + 1]] <<- data.table(check = name, value = value, pass = pass, note = paste(note, collapse = " "))
  cat(sprintf("%-70s %-14s %s %s\n", name, value, ifelse(is.na(pass), "", ifelse(pass, "PASS", "FAIL")), paste(note, collapse = " ")))
}
section <- function(x) cat("\n==== ", x, " ", strrep("=", max(0, 90 - nchar(x))), "\n", sep = "")
fmt <- function(x) format(x, big.mark = ",", scientific = FALSE, trim = TRUE)
md5 <- function(path) unname(tools::md5sum(path))

# Diagnostics printed after a dataset is saved: rows, key uniqueness, missing rates, ranges, benchmark.
describe_saved <- function(dt, label, key, rows_before, benchmark) {
  cat(sprintf("\n-- saved: %s\n", label))
  cat(sprintf("rows before: %s; rows after: %s\n", fmt(rows_before), fmt(nrow(dt))))
  cat(sprintf("key (%s) unique: %s\n", paste(key, collapse = ", "), uniqueN(dt, by = key) == nrow(dt)))
  miss <- sapply(dt, function(v) mean(is.na(v) | (is.character(v) & v == "")))
  cat("missing share by column:", paste(sprintf("%s %.3f", names(miss), miss), collapse = "; "), "\n")
  for (v in names(dt)[sapply(dt, function(v) is.numeric(v) || inherits(v, "Date"))]) {
    cat(sprintf("range of %s: %s to %s\n", v, format(min(dt[[v]], na.rm = TRUE)), format(max(dt[[v]], na.rm = TRUE))))
  }
  cat("benchmark:", benchmark, "\n")
}

# ---- settings ------------------------------------------------------------------------------------
first_year <- 2006L
last_year  <- 2025L     # figures end at 2025 (the author's choice 3); later years are not drawn
n_precincts <- 78L      # NYPD patrol precincts in nypp_26d
# Precincts taken from the NYPD page although the Facilities Database has a row (the author's answers):
replace_with_page <- c(22L, 33L, 49L)   # 2026-12-10: Facilities points taken for lot centroids larger than the station
moved_use_page    <- 40L                # 2026-12-20: the station has moved; the page gives the new address
place_name_for    <- c(7L, 22L)         # 2026-12-20: page addresses GeoSearch cannot place; use PAD's station-house name
boro_order <- c("BRONX", "BROOKLYN", "MANHATTAN", "QUEENS", "STATEN ISLAND")
boro_label <- c("Bronx", "Brooklyn", "Manhattan", "Queens", "Staten Island")
lion_boro <- c(`1` = "MANHATTAN", `2` = "BRONX", `3` = "BROOKLYN", `4` = "QUEENS", `5` = "STATEN ISLAND")

# Okabe-Ito colours. Dots and outlines as in 03_maps.R; stations and streets in the two blues.
dot_alpha <- 0.30
col_dot     <- "#D55E00"   # vermillion
col_boro    <- "#000000"
col_pct     <- "grey80"
col_station <- "#0072B2"   # blue
col_highway <- "#0072B2"   # blue
col_truck   <- "#56B4E9"   # sky blue
size_all <- 0.6            # dot size of map_all_years.png
lw_highway <- 0.45         # display settings: highways heavier than truck routes
lw_truck   <- 0.18

src_incidents <- "NYPD Shootings (2006-Present), NYC Open Data 5ucz-vwe8, built in 3edited/incidents.rds."
src_bounds    <- "Outlines: DCP borough boundaries (nybb_26d, heavy) and police precincts (nypp_26d, faint; the 2026 precincts in every year)."
# The unit (the author, 2026-12-25): NYPD places a shooting near an intersection at the intersection, and other
# shootings mostly at the middle of the nearest street segment (NYPD's footnotes to the shooting data).
unit_dot      <- "Unit: one dot per shooting incident, at the point NYPD records (an intersection or a midblock point); incidents at one point overlap."

# ---- manifests and fetch (the pattern of 08_nycha_download.R) -------------------------------------
# One manifest per raw folder: 1data/facilities/manifest.csv, 1data/street_functional_class/manifest.csv.
manifests <- list()
manifest_of <- function(dir) {
  if (is.null(manifests[[dir]])) {
    path <- file.path(dir, "manifest.csv")
    manifests[[dir]] <<- if (file.exists(path)) fread(path, colClasses = "character") else
      data.table(file = character(), source = character(), url = character(), retrieved = character(),
                 bytes = character(), md5 = character(), rows = character())
  }
  manifests[[dir]]
}
add_row <- function(dir, row) {
  m <- rbind(manifest_of(dir)[file != row$file], row, fill = TRUE)
  manifests[[dir]] <<- m
  fwrite(m, file.path(dir, "manifest.csv"))   # written with each file, so a failure cannot orphan one
}
# Fetch a URL once into dir/fname; return the path. A saved file must answer the same URL and match its md5.
fetch <- function(dir, fname, url, source, rows_of = NULL) {
  path <- file.path(dir, fname)
  m <- manifest_of(dir)
  if (file.exists(path) && !identical(m[file == fname, url], url)) {
    stop(fname, ": the saved file answers a different request; delete it and its manifest row, then rerun")
  }
  if (!file.exists(path)) {
    dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
    tmp <- paste0(path, ".part")
    on.exit(if (file.exists(tmp)) file.remove(tmp), add = TRUE)
    if (download.file(url, tmp, mode = "wb", quiet = TRUE) != 0) stop("download failed: ", url)
    probe <- file.path(tempdir(), basename(path))
    file.copy(tmp, probe, overwrite = TRUE)
    n_rows <- if (is.null(rows_of)) "" else as.character(rows_of(probe))
    file.remove(probe)
    file.rename(tmp, path)
    add_row(dir, data.table(file = fname, source = source, url = url, retrieved = format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"),
                            bytes = as.character(file.size(path)), md5 = md5(path), rows = n_rows))
    cat(sprintf("fetched %s\n", fname))
  } else {
    row <- m[file == fname]
    if (row$md5 != md5(path)) stop(fname, ": md5 differs from its manifest row; the raw file changed")
    cat(sprintf("saved   %s (retrieved %s)\n", fname, row$retrieved))
  }
  path
}
# Street names and addresses compared in one spelling: upper case, no ordinal suffixes, abbreviations
# spelled out (station addresses against GeoSearch; LION names against NYSDOT names).
norm_street <- function(a) {
  a <- gsub("[.,]", " ", toupper(a))
  a <- gsub("\\b(\\d+)(ST|ND|RD|TH)\\b", "\\1", a)
  abbr <- c(ST = "STREET", AVE = "AVENUE", AV = "AVENUE", BLVD = "BOULEVARD", RD = "ROAD", PL = "PLACE", PKWY = "PARKWAY",
            DR = "DRIVE", TER = "TERRACE", E = "EAST", W = "WEST", N = "NORTH", S = "SOUTH",
            EXP = "EXPRESSWAY", EXPY = "EXPRESSWAY", EXPWY = "EXPRESSWAY", TPKE = "TURNPIKE", HWY = "HIGHWAY",
            CNTRL = "CENTRAL", BKLYN = "BROOKLYN", TERR = "TERRACE", FT = "FORT", FWY = "FREEWAY", AMRCS = "AMERICAS")
  for (k in names(abbr)) a <- gsub(sprintf("\\b%s\\b", k), abbr[[k]], a)
  trimws(gsub("\\s+", " ", a))
}

# ---- data ----------------------------------------------------------------------------------------
section("data")
inc <- readRDS("3edited/incidents.rds")
boros <- st_read("1data/precinct_boundaries/nybb_26d/nybb_26d/nybb.shp", quiet = TRUE)
pcts  <- st_read("1data/precinct_boundaries/nypp_26d/nypp_26d/nypp.shp", quiet = TRUE)
pcts$Precinct <- as.integer(pcts$Precinct)
check("boundary files are EPSG:2263", paste(st_crs(boros)$epsg, st_crs(pcts)$epsg), st_crs(boros)$epsg == 2263 && st_crs(pcts)$epsg == 2263)
check("precinct file: 78 polygons, one per precinct", nrow(pcts), nrow(pcts) == n_precincts && uniqueN(pcts$Precinct) == n_precincts)
check("incident_key unique in incidents", uniqueN(inc$incident_key), uniqueN(inc$incident_key) == nrow(inc))
check("every incident has state-plane coordinates", sum(is.na(inc$x_coord_cd) | is.na(inc$y_coord_cd)), !anyNA(inc$x_coord_cd) && !anyNA(inc$y_coord_cd))
inc_fig <- inc[year >= first_year & year <= last_year]
# Reference count for the figures, taken from occur_date rather than the year column (as in 03_maps.R).
n_ref <- inc[occur_date >= as.Date(sprintf("%d-01-01", first_year)) & occur_date <= as.Date(sprintf("%d-12-31", last_year)), .N]
check("incidents 2006-2025 (year) equal those dated 2006-2025", nrow(inc_fig), nrow(inc_fig) == n_ref, "23,988 in 3logs/03_maps.log")

# The frame of 03_maps.R: the bounding box of the five borough polygons, padded by 1,000 ft on each side.
bb <- st_bbox(boros)
pad <- 1000
frame_x <- c(bb[["xmin"]] - pad, bb[["xmax"]] + pad)
frame_y <- c(bb[["ymin"]] - pad, bb[["ymax"]] + pad)
in_frame <- function(x, y) x >= frame_x[1] & x <= frame_x[2] & y >= frame_y[1] & y <= frame_y[2]
bbox_in_frame <- function(g) { b <- st_bbox(g); in_frame(b[["xmin"]], b[["ymin"]]) && in_frame(b[["xmax"]], b[["ymax"]]) }
check("incidents 2006-2025 inside the frame", inc_fig[!in_frame(x_coord_cd, y_coord_cd), .N], all(inc_fig[, in_frame(x_coord_cd, y_coord_cd)]))

# ---- version 1: station houses -------------------------------------------------------------------
section("stations: Facilities Database police rows (67g2-p84d)")
src_fac <- "NYC Open Data 67g2-p84d (DCP Facilities Database)"
soql <- function(id, query, ext = "csv") sprintf("%s/resource/%s.%s?%s", portal, id, ext, URLencode(query))
# Every row whose type or subgroup mentions police, so the download is not cut to the type that is matched.
fac_path <- fetch(fac_dir, "67g2-p84d_police.csv",
                  soql("67g2-p84d", "$where=upper(factype) like '%POLICE%' OR upper(facsubgrp) like '%POLICE%'&$order=uid&$limit=50000"),
                  src_fac, rows_of = function(p) nrow(fread(p, colClasses = "character")))
fac_meta <- fetch(fac_dir, "67g2-p84d_meta.json", sprintf("%s/api/views/67g2-p84d.json", portal), src_fac)
fac <- fread(fac_path, colClasses = "character")
fm <- fromJSON(fac_meta)
fac_updated <- format(as.POSIXct(fm$rowsUpdatedAt, origin = "1970-01-01", tz = "America/New_York"), "%Y-%m-%d")
check("Facilities police rows: below the $limit (not truncated)", nrow(fac), nrow(fac) > 0 && nrow(fac) < 50000, "98 on 2026-12-10")
check("Facilities: portal update date", fac_updated)
check("Facilities: uid unique", uniqueN(fac$uid), uniqueN(fac$uid) == nrow(fac))
cat("rows by type and subgroup:\n")
print(fac[, .N, keyby = .(factype, facsubgrp, opabbrev)], class = FALSE)

st_rows <- fac[factype == "POLICE STATION"]
st_rows[, `:=`(xcoord = as.numeric(xcoord), ycoord = as.numeric(ycoord), longitude = as.numeric(longitude), latitude = as.numeric(latitude))]
# xcoord, ycoord are EPSG:2263 feet; check them against the row's degrees.
deg <- st_transform(st_as_sf(st_rows, coords = c("longitude", "latitude"), crs = 4326), 2263)
gap_ft <- sqrt((st_coordinates(deg)[, 1] - st_rows$xcoord)^2 + (st_coordinates(deg)[, 2] - st_rows$ycoord)^2)
check("Facilities: xcoord, ycoord within 5 ft of the row's degrees (EPSG:2263)", sprintf("max %.1f ft", max(gap_ft)), max(gap_ft) < 5)

# Match by name: the precinct number in the name ("103RD POLICE PRECINCT", "JACOBI MED CTR/49TH PCT"), or
# the three precincts NYPD calls by name. A site named FUTURE is not a current station house.
nm <- toupper(st_rows$facname)
pct_pat <- "\\b(\\d{1,3})\\s*(ST|ND|RD|TH)?\\s+(POLICE\\s+)?(PRECINCT|PRECNCT|PCT)\\b"
has_num <- grepl(pct_pat, nm, perl = TRUE)
st_rows[, pct_by_name := NA_integer_]
st_rows[has_num, pct_by_name := as.integer(sub(paste0(".*?", pct_pat, ".*"), "\\1", nm[has_num], perl = TRUE))]
st_rows[grepl("^MIDTOWN SOUTH|^MIDTWN SOUTH", nm), pct_by_name := 14L]
st_rows[grepl("^MIDTOWN NORTH|^MIDTWN NORTH", nm), pct_by_name := 18L]
st_rows[nm == "CENTRAL PARK", pct_by_name := 22L]
st_rows[, future := grepl("\\bFUTURE\\b", nm)]
cat("\nthe match, every POLICE STATION row (pct_by_name NA: no precinct in the name):\n")
print(st_rows[order(pct_by_name, facname), .(pct_by_name, future, facname, address, boro, policeprct = as.integer(as.numeric(policeprct)))],
      nrows = 200, class = FALSE)
matched <- st_rows[!is.na(pct_by_name) & !future]
check("POLICE STATION rows", nrow(st_rows))
check("rows matched to a precinct by name (excluding FUTURE)", nrow(matched))
check("rows left unmatched (firehouses and other sites)", st_rows[is.na(pct_by_name), .N], NULL,
      paste(st_rows[is.na(pct_by_name), facname], collapse = " | "))
check("rows named FUTURE (not current, left out)", st_rows[future == TRUE, .N], NULL, paste(st_rows[future == TRUE, facname], collapse = " | "))
check("matched precinct numbers are all in nypp_26d", length(setdiff(matched$pct_by_name, pcts$Precinct)),
      all(matched$pct_by_name %in% pcts$Precinct))
check("no precinct matched by two rows", matched[, .N, by = pct_by_name][N > 1, .N], matched[, .N, by = pct_by_name][N > 1, .N] == 0,
      paste(matched[, .N, by = pct_by_name][N > 1, pct_by_name], collapse = " "))
unmatched <- as.integer(setdiff(sort(pcts$Precinct), matched$pct_by_name))
check("precincts with no Facilities row", length(unmatched), NULL, paste(unmatched, collapse = " "))
need_page <- sort(as.integer(union(unmatched, replace_with_page)))   # the rows of stations_filled_by_hand.csv
used_page <- sort(as.integer(union(need_page, moved_use_page)))
cat(sprintf("precincts taken from NYPD pages: %s\n", paste(used_page, collapse = " ")))

section("stations: NYPD page addresses and DCP GeoSearch")
# Two hand-built files in 1data/hand/, both read from the NYPD precinct pages in a browser
# (nyc.gov refuses scripted requests): stations_filled_by_hand.csv holds the 12 precincts the author takes from
# a page; stations_nypd_pages_all.csv holds all 78, used for the 40th (moved) and as a check on the Facilities
# points. Each file is checked before it is registered, and nothing is geocoded unless both pass.
page_cols <- c("precinct", "page_name", "address", "borough", "zip", "page_url", "retrieved", "note")
read_pages <- function(key, want) {
  path <- file.path(hand_dir, key)
  check(sprintf("%s present", key), path, file.exists(path))
  if (!file.exists(path)) return(NULL)
  old <- manifest_of(fac_dir)[file == key]
  if (nrow(old) == 1 && old$md5 != md5(path)) stop(key, ": md5 differs from its manifest row; the raw file changed")
  d <- fread(path, colClasses = "character", encoding = "UTF-8")
  cols_ok <- all(page_cols %in% names(d))
  check(sprintf("%s: the expected columns", key), paste(setdiff(page_cols, names(d)), collapse = " "), cols_ok)
  if (!cols_ok) stop(key, " lacks columns (above); nothing registered or geocoded")
  d[, precinct := suppressWarnings(as.integer(precinct))]
  set_ok <- !anyNA(d$precinct) && identical(sort(d$precinct), want)
  check(sprintf("%s: the expected precincts, none blank", key), sprintf("%d rows", nrow(d)), set_ok)
  n_bad <- d[is.na(address) | !nzchar(trimws(address)) | is.na(page_url) | !grepl("^https://www\\.nyc\\.gov/", page_url), .N]
  check(sprintf("%s: every row has an address and an nyc.gov page URL", key), n_bad, n_bad == 0)
  if (!set_ok || n_bad > 0) stop(key, " fails its checks (above); nothing registered or geocoded")
  if (nrow(old) == 0) {
    add_row(fac_dir, data.table(file = key, source = "NYPD precinct pages, read in a browser (nyc.gov refuses scripted requests); addresses copied as shown",
                       url = "https://www.nyc.gov/site/nypd/bureaus/patrol/precincts-landing.page",
                       retrieved = paste(sort(unique(d$retrieved)), collapse = " "),
                       bytes = as.character(file.size(path)), md5 = md5(path), rows = as.character(nrow(d))))
  }
  d
}
hand <- read_pages("stations_filled_by_hand.csv", need_page)
pages_all <- if (is.null(hand)) NULL else read_pages("stations_nypd_pages_all.csv", sort(pcts$Precinct))
stations <- NULL
if (!is.null(hand) && !is.null(pages_all)) {
  same <- merge(hand[, .(precinct, address, borough)], pages_all[, .(precinct, a2 = address, b2 = borough)], by = "precinct")
  check("the 12 hand rows equal their rows in the 78-row file", same[address != a2 | borough != b2, .N],
        nrow(same) == length(need_page) && same[address != a2 | borough != b2, .N] == 0)
  page_rows <- rbind(hand[, file := "stations_filled_by_hand.csv"],
                     pages_all[precinct %in% moved_use_page][, file := "stations_nypd_pages_all.csv"])
  setorder(page_rows, precinct)
  check("stations taken from a page", nrow(page_rows), identical(page_rows$precinct, used_page), paste(used_page, collapse = " "))
  check("page notes on those rows", page_rows[!is.na(note) & nzchar(note), .N], NULL,
        paste(page_rows[!is.na(note) & nzchar(note), sprintf("%d: %s", precinct, note)], collapse = " | "))
  print(page_rows[, .(precinct, page_name, address, borough, zip, page_url, retrieved, file)], class = FALSE)

  # GeoSearch (DCP, PAD-based), one saved answer per page address, all 78 (the comparison below uses them).
  # GeoSearch always answers, falling back to a nearby or unrelated address when it cannot parse the text
  # ("19 1/2 Pitt Street" gave "2 PITT STREET"). So an answer is used only if its house number, street and
  # borough equal the page's, after spelling out abbreviations: nothing is placed by guesswork.
  # NYPD pages may write Manhattan as "New York".
  norm_boro <- function(b) { b <- sub("^THE ", "", toupper(trimws(b))); fifelse(b == "NEW YORK", "MANHATTAN", b) }
  hn_pat <- "^\\s*([0-9]+(-[0-9]+)?( 1/2)?)\\s+(.*)$"
  geosearch <- function(fname, text) {
    url <- sprintf("https://geosearch.planninglabs.nyc/v2/search?text=%s&size=1", URLencode(text, reserved = TRUE))
    p <- fetch(fac_dir, fname, url, "DCP GeoSearch v2 (geosearch.planninglabs.nyc), PAD 26d",
               rows_of = function(f) length(fromJSON(f, simplifyVector = FALSE)$features))
    g <- fromJSON(p, simplifyVector = FALSE)$features
    if (length(g) == 0) return(list(label = "(no answer)", lon = NA_real_, lat = NA_real_, housenumber = "", street = "",
                                    borough = "", zip = "", bbl = "", bin = ""))
    pr <- g[[1]]$properties
    nz <- function(v) if (is.null(v)) "" else as.character(v)
    list(label = nz(pr$label), lon = g[[1]]$geometry$coordinates[[1]], lat = g[[1]]$geometry$coordinates[[2]],
         housenumber = toupper(nz(pr$housenumber)), street = nz(pr$street), borough = nz(pr$borough),
         zip = nz(pr$postalcode), bbl = nz(pr$addendum$pad$bbl), bin = nz(pr$addendum$pad$bin))
  }
  geo <- rbindlist(lapply(seq_len(nrow(pages_all)), function(i) {
    h <- pages_all[i]
    a <- sub(",\\s*$", "", trimws(h$address))   # several pages end the street line with a comma
    hn_page <- if (grepl(hn_pat, a)) toupper(sub(hn_pat, "\\1", a)) else ""
    street_page <- norm_street(if (grepl(hn_pat, a)) sub(hn_pat, "\\4", a) else a)
    r <- geosearch(sprintf("geosearch/pct_%03d.json", h$precinct), sprintf("%s, %s", a, h$borough))
    data.table(precinct = h$precinct, hn_page, street_page, boro_page = h$borough, zip_page = h$zip,
               geo_label = r$label, lon = r$lon, lat = r$lat, geo_housenumber = r$housenumber, geo_street = norm_street(r$street),
               geo_borough = r$borough, geo_zip = r$zip, geo_bbl = r$bbl, geo_bin = r$bin)
  }))
  geo[, geo_ok := !is.na(lon) & nzchar(hn_page) & geo_housenumber == hn_page & geo_street == street_page &
        norm_boro(geo_borough) == norm_boro(boro_page)]
  xy <- matrix(NA_real_, nrow(geo), 2)
  xy[!is.na(geo$lon), ] <- st_coordinates(st_transform(st_as_sf(geo[!is.na(lon)], coords = c("lon", "lat"), crs = 4326), 2263))
  geo[, `:=`(gx = xy[, 1], gy = xy[, 2])]
  cat("\nGeoSearch answers for the page addresses (page: number, street, borough; then GeoSearch's):\n")
  print(geo[, .(precinct, hn_page, street_page, boro_page, geo_label, geo_housenumber, geo_street, geo_borough, geo_ok)], nrows = 100, class = FALSE)
  check("GeoSearch: page addresses answered with their own number, street and borough (of 78)", geo[geo_ok == TRUE, .N], NULL,
        paste("not:", paste(geo[geo_ok == FALSE, precinct], collapse = " ")))

  # The city's place name for the station house, for the page addresses GeoSearch cannot place (author,
  # 2026-12-20). Used only if the label names that precinct's station house, in the page's borough.
  pn <- rbindlist(lapply(place_name_for, function(p) {
    r <- geosearch(sprintf("geosearch/name_pct_%03d.json", p), sprintf("%d PRECINCT STATIONHOUSE", p))
    data.table(precinct = p, pn_label = r$label, pn_lon = r$lon, pn_lat = r$lat, pn_borough = r$borough, pn_bbl = r$bbl, pn_bin = r$bin)
  }))
  pn <- merge(pn, pages_all[, .(precinct, borough)], by = "precinct")
  pn[, `:=`(px = NA_real_, py = NA_real_)]
  pn[, pn_ok := !is.na(pn_lon) & grepl(sprintf("^%d (PCT|PRECINCT) STATIONHOUSE,", precinct), pn_label) &
       norm_boro(pn_borough) == norm_boro(borough), by = precinct]
  if (nrow(pn) > 0 && any(!is.na(pn$pn_lon))) {
    pxy <- st_coordinates(st_transform(st_as_sf(pn[!is.na(pn_lon)], coords = c("pn_lon", "pn_lat"), crs = 4326), 2263))
    pn[!is.na(pn_lon), `:=`(px = pxy[, 1], py = pxy[, 2])]
  }
  cat("\nPlace-name lookups:\n")
  print(pn[, .(precinct, pn_label, pn_borough, pn_bbl, pn_bin, pn_ok)], class = FALSE)
  check("place names found for the stations GeoSearch cannot place by address", sprintf("%d of %d", sum(pn$pn_ok), length(place_name_for)),
        all(pn$pn_ok))

  pos <- merge(page_rows, geo, by = "precinct")
  pos <- merge(pos, pn[, .(precinct, pn_label, pn_ok, px, py, pn_bbl, pn_bin)], by = "precinct", all.x = TRUE)
  pos[, placed_by := fcase(geo_ok, "page address", precinct %in% place_name_for & fcoalesce(pn_ok, FALSE), "place name", default = NA_character_)]
  pos[, `:=`(x = fifelse(placed_by == "page address", gx, px), y = fifelse(placed_by == "page address", gy, py),
             geo_used = fifelse(placed_by == "page address", geo_label, pn_label))]
  check("every station taken from a page is placed", pos[is.na(placed_by), .N], pos[is.na(placed_by), .N] == 0,
        paste(pos[is.na(placed_by), precinct], collapse = " "))

  if (pos[is.na(placed_by), .N] == 0) {
    from_page <- pos[, .(precinct, name = page_name, address = sprintf("%s, %s", sub(",\\s*$", "", trimws(address)), borough), x, y,
                         placed_by,
                         source = sprintf("NYPD precinct page %s (read %s); placed by DCP GeoSearch, %s: %s", page_url, retrieved,
                                          fifelse(placed_by == "page address", "the page address", "the city's place name for the station house"),
                                          geo_used),
                         source_url = page_url)]
    from_fac <- matched[!pct_by_name %in% used_page,
                        .(precinct = pct_by_name, name = facname, address = sprintf("%s, %s", address, boro), x = xcoord, y = ycoord,
                          placed_by = "Facilities point",
                          source = sprintf("DCP Facilities Database 67g2-p84d, uid %s (portal rows updated %s)", uid, fac_updated),
                          source_url = sprintf("%s/resource/67g2-p84d.json?uid=%s", portal, uid))]
    stations <- rbindlist(list(from_fac, from_page), fill = TRUE)
    n_station_rows_in <- nrow(from_fac) + nrow(from_page)
    # The Facilities point each page address replaced (22nd, 33rd, 49th; the 40th, moved).
    repl <- matched[pct_by_name %in% c(replace_with_page, moved_use_page),
                    .(precinct = pct_by_name, replaced_facdb_name = facname, replaced_facdb_address = address,
                      replaced_facdb_x = xcoord, replaced_facdb_y = ycoord)]
    stations <- merge(stations, repl, by = "precinct", all.x = TRUE)
    stations[, replaced_ft := round(sqrt((x - replaced_facdb_x)^2 + (y - replaced_facdb_y)^2))]
    cat("\nFacilities points replaced by the NYPD page, and how far the station moved on the map:\n")
    print(stations[!is.na(replaced_facdb_x), .(precinct, replaced_facdb_name, replaced_facdb_address, address, placed_by, replaced_ft)], class = FALSE)

    # Reported, no rule: each Facilities point against the NYPD page address for the same precinct.
    cmp <- merge(stations[placed_by == "Facilities point", .(precinct, fac_address = address, x, y)],
                 merge(pages_all[, .(precinct, nypd_page_address = sub(",\\s*$", "", trimws(address)))], geo[, .(precinct, geo_ok, gx, gy)], by = "precinct"),
                 by = "precinct")
    cmp[, ft_facdb_to_page_geocode := fifelse(geo_ok, round(sqrt((x - gx)^2 + (y - gy)^2)), NA_real_)]
    cat("\nFacilities points against the NYPD page address (geocoded where GeoSearch matched), farthest first:\n")
    print(cmp[order(-ft_facdb_to_page_geocode), .(precinct, fac_address, nypd_page_address, ft_facdb_to_page_geocode)], nrows = 100, class = FALSE)
    check("Facilities points within 300 ft of the geocoded NYPD page address", cmp[ft_facdb_to_page_geocode <= 300, .N], NULL,
          sprintf("of %d with a geocode; farther: %s", cmp[!is.na(ft_facdb_to_page_geocode), .N],
                  paste(cmp[ft_facdb_to_page_geocode > 300, sprintf("%d (%s ft)", precinct, fmt(ft_facdb_to_page_geocode))], collapse = ", ")))
    stations <- merge(stations, cmp[, .(precinct, nypd_page_address, ft_facdb_to_page_geocode)], by = "precinct", all.x = TRUE)

    # Reported, no rule: the POLICE STATION row not matched by name that lies nearest each page-placed station
    # (several firehouse rows name a building the station shares).
    um <- st_rows[is.na(pct_by_name) | future]
    near <- stations[precinct %in% used_page, {
      d <- sqrt((um$xcoord - x)^2 + (um$ycoord - y)^2)
      .(nearest_unmatched_row = um$facname[which.min(d)], its_address = um$address[which.min(d)], ft = round(min(d)))
    }, by = .(precinct, address)]
    cat("\nNearest POLICE STATION row not matched by name, for each station taken from a page (reported, no rule):\n")
    print(near, class = FALSE)
  }
}

if (!is.null(stations)) {
  section("stations: checks")
  st_sf <- st_as_sf(stations, coords = c("x", "y"), crs = 2263, remove = FALSE)
  st_ok <- nrow(stations) == n_precincts && uniqueN(stations$precinct) == n_precincts && setequal(stations$precinct, pcts$Precinct)
  check("stations: 78, one per precinct", nrow(stations), st_ok)
  # Nothing is written from a station layer that fails this rule.
  if (!st_ok) stop("the station layer does not hold one station per precinct; no station table or figure written")
  check("stations layer is EPSG:2263", st_crs(st_sf)$epsg, isTRUE(st_crs(st_sf)$epsg == 2263))
  check("stations inside the map frame", sum(!in_frame(stations$x, stations$y)), all(in_frame(stations$x, stations$y)))
  # Each station against its own precinct polygon. An exception is a finding to report, not an error.
  hit <- st_intersects(st_sf, pcts)
  stations[, in_precinct := vapply(hit, function(i) paste(sort(pcts$Precinct[i]), collapse = " "), "")]
  stations[, inside_own_precinct := mapply(function(p, i) p %in% pcts$Precinct[i], precinct, hit)]
  own <- pcts[match(stations$precinct, pcts$Precinct), ]
  stations[, ft_from_own_precinct := round(as.numeric(st_distance(st_sf, own, by_element = TRUE)))]
  check("stations inside their own precinct polygon (nypp_26d)", sum(stations$inside_own_precinct), NULL,
        sprintf("%d exceptions", sum(!stations$inside_own_precinct)))
  cat("exceptions (a station outside its own precinct): \n")
  print(stations[inside_own_precinct == FALSE, .(precinct, name, address, in_precinct, ft_from_own_precinct, source)], class = FALSE)

  setorder(stations, precinct)
  out_st <- stations[, .(precinct, name, address, x = round(x, 1), y = round(y, 1), source, inside_own_precinct,
                         placed_by, in_precinct, ft_from_own_precinct, source_url, nypd_page_address, ft_facdb_to_page_geocode,
                         replaced_facdb_name, replaced_facdb_address,
                         replaced_facdb_x = round(replaced_facdb_x, 1), replaced_facdb_y = round(replaced_facdb_y, 1), replaced_ft)]
  fwrite(out_st, file.path(tab_dir, "map_stations.csv"))
  describe_saved(out_st, "4analysis/Tables/map_stations.csv", "precinct", n_station_rows_in,
                 sprintf("NYPD has 78 patrol precincts, each with one station house; the table has %d rows for %d precincts.",
                         nrow(out_st), uniqueN(out_st$precinct)))
}

# ---- version 2: major streets, LION 26D ----------------------------------------------------------
section("streets: LION 26D")
# Only the fields used; OGR SQL returns the geometry with them. The attributes go to a data.table with the
# row number, and the drawn layer is cut from the sf object by that number. LION stores curved segments as
# arcs (MULTICURVE), which ggplot2 cannot draw; type = 5 has GDAL turn every geometry into a MULTILINESTRING.
lion_sf <- st_read(lion_gdb, quiet = TRUE, type = 5,
                   query = "SELECT Street, FeatureTyp, Status, RB_Layer, RW_TYPE, TRUCK_ROUTE_TYPE, LBoro, RBoro, BoroBndry, SHAPE_Length FROM lion")
check("LION geometries are all MULTILINESTRING after reading", paste(unique(as.character(st_geometry_type(lion_sf))), collapse = " "),
      all(st_geometry_type(lion_sf) == "MULTILINESTRING"))
check("LION is EPSG:2263", st_crs(lion_sf)$epsg, isTRUE(st_crs(lion_sf)$epsg == 2263))
lion <- as.data.table(st_drop_geometry(lion_sf))[, row := .I]
check("LION rows", nrow(lion), nrow(lion) == 244164, "244,164 in LION 26D (st_layers)")
# Codes confirmed in the metadata embedded in lion.gdb (GDB_Items, created 2026-10-23, published 2026-11-16):
# RW_TYPE 2 = Highway; TRUCK_ROUTE_TYPE 1 Limited Local, 2 Local, 3 Through; RB_Layer B both, R roadbed,
# G generic, N neither. RW_TYPE is stored with a leading space (" 2"), and a blank TRUCK_ROUTE_TYPE or
# BoroBndry is one space, so all three are trimmed before use.
lion[, `:=`(rw_type = trimws(RW_TYPE), TRUCK_ROUTE_TYPE = trimws(TRUCK_ROUTE_TYPE), BoroBndry = trimws(BoroBndry))]
check("RW_TYPE codes, trimmed, are the documented ones or blank", paste(setdiff(unique(lion$rw_type), c("", as.character(1:14))), collapse = " "),
      all(lion$rw_type %in% c("", as.character(1:14))))
check("TRUCK_ROUTE_TYPE codes are 1, 2, 3 or blank", paste(sort(unique(lion$TRUCK_ROUTE_TYPE)), collapse = "|"),
      all(lion$TRUCK_ROUTE_TYPE %in% c("", "1", "2", "3")))
check("truck flags on generic-only segments (left out by the roadbed view)", lion[RB_Layer == "G" & TRUCK_ROUTE_TYPE %in% c("2", "3"), .N], NULL,
      sprintf("%.1f mi", lion[RB_Layer == "G" & TRUCK_ROUTE_TYPE %in% c("2", "3"), sum(SHAPE_Length)] / 5280))

rb <- lion[RB_Layer %in% c("B", "R")]
check("roadbed view (RB_Layer B or R): segments", nrow(rb))
rb[, major_class := fcase(rw_type == "2", "highway",
                          TRUCK_ROUTE_TYPE == "3", "truck route, through",
                          TRUCK_ROUTE_TYPE == "2", "truck route, local",
                          default = NA_character_)]
# Borough of a segment: both sides agree, or, for a segment on a borough line (stored once per borough),
# the side that is in the borough.
rb[, boro := fcase(!is.na(LBoro) & (is.na(RBoro) | LBoro == RBoro), lion_boro[as.character(LBoro)],
                   is.na(LBoro) & !is.na(RBoro), lion_boro[as.character(RBoro)],
                   default = NA_character_)]

section("streets: the five named streets (checked before drawing)")
five <- data.table(street = c("PENNSYLVANIA AVENUE", "EMPIRE BOULEVARD", "GUY R BREWER BOULEVARD", "BAISLEY BOULEVARD", "FARMERS BOULEVARD"),
                   boro = c("BROOKLYN", "BROOKLYN", "QUEENS", "QUEENS", "QUEENS"))
for (i in seq_len(nrow(five))) {
  s <- rb[toupper(trimws(Street)) == five$street[i] & boro == five$boro[i]]
  cat(sprintf("\n%s (%s): %d roadbed-view segments, %.2f mi; flagged major: %d segments, %.2f mi\n", five$street[i], five$boro[i],
              nrow(s), sum(s$SHAPE_Length) / 5280, s[!is.na(major_class), .N], s[!is.na(major_class), sum(SHAPE_Length)] / 5280))
  print(s[, .(segments = .N, miles = round(sum(SHAPE_Length) / 5280, 2)), keyby = .(RB_Layer, RW_TYPE = rw_type, TRUCK_ROUTE_TYPE, major_class)], class = FALSE)
  five[i, `:=`(segments = nrow(s), flagged = s[!is.na(major_class), .N])]
}
check("the five named streets are in the main layer", sprintf("%d of 5", sum(five$flagged > 0)), all(five$flagged > 0))
if (any(five$flagged == 0)) {
  stop("a named street is not flagged (", paste(five[flagged == 0, street], collapse = ", "),
       "): stopped before drawing, as the author's rule requires; report the fields above to the author")
}

# Reported, no rule: how much of some well-known arterials the rule takes, so the author can judge it.
wk <- data.table(street = c("BROADWAY", "AMSTERDAM AVENUE", "WEST 125 STREET", "EAST 125 STREET", "FREDERICK DOUGLASS BOULEVARD",
                            "GRAND CONCOURSE", "EAST FORDHAM ROAD", "JEROME AVENUE", "WEBSTER AVENUE", "SOUTHERN BOULEVARD",
                            "WESTCHESTER AVENUE", "BOSTON ROAD", "EASTERN PARKWAY", "OCEAN PARKWAY", "FLATBUSH AVENUE", "ATLANTIC AVENUE",
                            "LINDEN BOULEVARD", "KINGS HIGHWAY", "NOSTRAND AVENUE", "BEDFORD AVENUE", "FULTON STREET",
                            "QUEENS BOULEVARD", "NORTHERN BOULEVARD", "JAMAICA AVENUE", "HILLSIDE AVENUE", "MERRICK BOULEVARD",
                            "SUTPHIN BOULEVARD", "HYLAN BOULEVARD", "RICHMOND AVENUE", "VICTORY BOULEVARD", "FOREST AVENUE"),
                 boro = c(rep("MANHATTAN", 5), rep("BRONX", 7), rep("BROOKLYN", 9), rep("QUEENS", 6), rep("STATEN ISLAND", 4)))
wk_tab <- rb[, .(street = toupper(trimws(Street)), boro, major_class, SHAPE_Length)][wk, on = .(street, boro), nomatch = NULL][
  , .(roadbed_mi = round(sum(SHAPE_Length) / 5280, 1), in_layer_mi = round(sum(SHAPE_Length[!is.na(major_class)]) / 5280, 1)), by = .(boro, street)]
wk_tab[, share_in_layer := round(in_layer_mi / roadbed_mi, 2)]
cat("\nWell-known arterials: roadbed miles, and miles in the main layer (reported, no rule):\n")
print(wk_tab, class = FALSE)
check("well-known arterials found in LION by name", sprintf("%d of %d", nrow(wk_tab), nrow(wk)), NULL)

major <- rb[!is.na(major_class)]
major[, draw_class := fifelse(major_class == "highway", "Highway", "Truck route")]
check("major segments: borough known for every one", major[is.na(boro), .N], major[is.na(boro), .N] == 0)
check("major segments: on a borough line (stored once per borough)", major[BoroBndry != "", .N], NULL,
      sprintf("%.1f mi", major[BoroBndry != "", sum(SHAPE_Length)] / 5280))
cat("major segments by feature type and status (kept as LION flags them):\n")
print(major[, .(segments = .N, miles = round(sum(SHAPE_Length) / 5280, 1)), keyby = .(FeatureTyp, Status)], class = FALSE)
major_sf <- lion_sf[major$row, "Street"]
major_sf$draw_class <- major$draw_class
major_sf$major_class <- major$major_class
major_sf$boro <- major$boro
rm(lion_sf)
major_sf$miles <- as.numeric(st_length(major_sf)) / 5280
check("major layer miles: geometry length equals SHAPE_Length (within 0.1%)", sprintf("%.1f mi", sum(major_sf$miles)),
      abs(sum(major_sf$miles) - sum(major$SHAPE_Length) / 5280) < 0.001 * sum(major_sf$miles))
check("major streets layer is EPSG:2263", st_crs(major_sf)$epsg, isTRUE(st_crs(major_sf)$epsg == 2263))
n_out <- sum(!vapply(st_geometry(major_sf), bbox_in_frame, TRUE))
check("major street segments inside the map frame", n_out, n_out == 0)

section("streets: summary table, main rule")
# One summary layout for both rules: segments and miles by class and borough, a row for all classes, and a
# citywide row. Written after version 3, so the table holds both rules.
# The shape of each record, as a key: the sources store some stretches of road more than once (see the notes).
# A line stored in either direction is one stretch, so the key is the md5 of the smaller of its two WKBs.
shape_key <- function(x) {
  g <- st_geometry(x)
  fwd <- vapply(st_as_binary(g), function(b) as.character(openssl::md5(b)), "")
  rev <- vapply(st_as_binary(st_reverse(g)), function(b) as.character(openssl::md5(b)), "")
  pmin(fwd, rev)
}
# Each stretch of road (one shape) counts once in each cell of class and borough (the author, 2026-12-29); a
# stretch on a borough line counts in each borough and once citywide; "all major" sums the classes, so stacked
# roads of two classes count in both.
make_summary <- function(dt, class_levels, rule, note_cw) {
  once <- function(d) d[!duplicated(shape), .(segments = .N, miles = sum(miles))]
  by_boro <- dt[, once(.SD), keyby = .(major_class, boro)]
  by_cw <- dt[, once(.SD), keyby = .(major_class)]
  by_boro <- rbind(by_boro, copy(by_cw)[, boro := "CITYWIDE"], fill = TRUE)
  all_cls <- by_boro[, .(segments = sum(segments), miles = sum(miles)), keyby = .(boro)][, major_class := "all major"]
  s <- rbind(by_boro, all_cls, fill = TRUE)
  n_repeats <- nrow(dt) - sum(by_cw$segments)
  check(sprintf("summary (%s): records repeating a stretch already counted (reported)", substr(rule, 1, 24)), fmt(n_repeats), NULL,
        sprintf("%.1f mi", sum(dt$miles) - sum(by_cw$miles)))
  two_boro <- dt[!duplicated(dt[, .(major_class, boro, shape)])][, .(extra = .N - 1L), by = .(major_class, shape)][, .(extra = sum(extra)), keyby = major_class]
  s[, `:=`(rule = rule, boro = factor(boro, c(boro_order, "CITYWIDE"), c(boro_label, "Citywide")),
           major_class = factor(major_class, c(class_levels, "all major")))]
  setorder(s, major_class, boro)
  s[, `:=`(miles = round(miles, 1), note = fifelse(boro == "Citywide", note_cw, ""))]
  s <- s[, .(rule, class = as.character(major_class), borough = as.character(boro), segments, miles, note)]
  bsum <- s[borough != "Citywide" & class != "all major", .(t = sum(segments)), keyby = class]
  cw <- s[borough == "Citywide" & class != "all major", .(class, cw = segments)]
  two_boro[, class := as.character(major_class)]
  chk <- merge(merge(bsum, cw, by = "class"), two_boro[, .(class, extra)], by = "class", all.x = TRUE)
  chk[is.na(extra), extra := 0L]
  check(sprintf("summary (%s): borough rows sum to the citywide row plus the stretches on borough lines, each class", substr(rule, 1, 24)),
        fmt(sum(chk$extra)), nrow(chk) == length(unique(dt$major_class)) && all(chk$t == chk$cw + chk$extra))
  s
}
ms <- as.data.table(st_drop_geometry(major_sf))
ms[, shape := shape_key(major_sf)]
summ_lion <- make_summary(ms, c("highway", "truck route, through", "truck route, local"),
                          "LION 26D roadbed view: highway (RW_TYPE 2) or truck route (TRUCK_ROUTE_TYPE 2 local, 3 through)",
                          paste("each stretch of road counted once per class and borough, though LION stores some more than once (special-address",
                                "records, a second street name, a second address range, stacked levels, borough lines); a stretch on a borough line",
                                "counts in each borough and once citywide; divided roads count each carriageway; all major sums the classes"))
print(summ_lion[, !c("rule", "note")], class = FALSE)
stopifnot("major and its drawn rows line up" = nrow(major) == nrow(ms))
# Every truck-flagged record (truck routes, and highways that carry a truck flag), each stretch once.
truck_flag <- ms$major_class != "highway" | (ms$major_class == "highway" & major$TRUCK_ROUTE_TYPE %in% c("2", "3"))
truck_mi <- ms[truck_flag][!duplicated(shape), sum(miles)]
cat(sprintf(paste("\nBenchmark, main rule: NYC DOT describes its truck route network as nearly 1,000 miles (nyc.gov/html/dot/html/motorist/truckrouting.shtml),",
                  "counted along the street; every truck-flagged segment here, highways included, gives %s roadbed miles, which count each",
                  "carriageway of a divided road, so the figure is expected above 1,000.\n"), fmt(round(truck_mi))))
cat("\nNote for the log: NYC DOT redesigned the truck route network in October 2026. LION 26D was created on 2026-10-23\n",
    "and published on 2026-11-16 (its embedded metadata), so its truck flags can predate the redesign.\n", sep = "")

# ---- version 3: major streets, federal rule (NYSDOT functional class) -----------------------------
section("version 3: FHWA functional class (NYSDOT)")
# The author's choice 4: FHWA functional class principal arterial and above, New York State codes 11, 12, 14, from
# NYSDOT's own layer (no third-party copy). On 2026-12-10 every NYSDOT host reset the connection; on
# 2026-12-20 they answered and the layer was saved. The layer's legend gives the codes: 11 Principal Arterial
# Interstate, 12 Principal Arterial Expressway, 14 Principal Arterial Other (urban; the rural 1, 2, 4 have no
# record in the city's box). The layer keeps history: a record with a TO_DATE is an earlier version of a
# segment, and the author chose current records only (2026-12-20). The five boroughs are selected by the
# layer's own MUNICIPALITY_DESC. If the layer is neither saved nor reachable, version 3 is dropped.
fc_dir <- "1data/street_functional_class"
fc_layer <- "https://gisportalny.dot.ny.gov/hostingny/rest/services/FunctionalClass/MapServer/1"
src_fc <- "NYSDOT Functional Class map service (gisportalny.dot.ny.gov/hostingny/rest/services/FunctionalClass/MapServer), layer 1"
fc_label <- c(`11` = "Principal Arterial Interstate", `12` = "Principal Arterial Expressway", `14` = "Principal Arterial Other")
fc_where <- sprintf("FUNC_CLASS IN (11,12,14) AND MUNICIPALITY_DESC IN (%s)", paste0("'", boro_label, "'", collapse = ","))
fc_query <- function(args) paste0(fc_layer, "/query?", paste(names(args), vapply(args, URLencode, "", reserved = TRUE), sep = "=", collapse = "&"))
fc_made_dir <- !dir.exists(fc_dir)
# Once the layer is saved, a fault in a saved file stops the run; only a layer never saved and not reachable
# drops version 3. An ArcGIS error comes as HTTP 200 JSON, so each answer is checked before it is saved.
fc_saved <- file.exists(file.path(fc_dir, "manifest.csv"))
fc_before <- if (dir.exists(fc_dir)) list.files(fc_dir, all.files = TRUE, no.. = TRUE) else character(0)
layer_rows <- function(f) { j <- fromJSON(f, simplifyVector = FALSE)
  if (!is.null(j$error) || is.null(j$fields)) stop("the answer is not a layer description"); length(j$fields) }
count_rows <- function(f) { n <- fromJSON(f)$count
  if (is.null(n) || n == 0) stop("the count query answered without a count, or zero"); n }
fc_raw <- tryCatch({
  dir.create(fc_dir, showWarnings = FALSE)
  lyr <- fetch(fc_dir, "functional_class_layer.json", paste0(fc_layer, "?f=json"), src_fc, rows_of = layer_rows)
  j <- fromJSON(lyr, simplifyVector = FALSE)
  if (!is.null(j$error) || is.null(j$fields)) stop("the saved layer description is an error, not a layer")
  cnt <- fetch(fc_dir, "functional_class_nyc_count.json", fc_query(list(where = fc_where, returnCountOnly = "true", f = "json")), src_fc,
               rows_of = count_rows)
  n_fc <- fromJSON(cnt)$count
  if (is.null(n_fc) || n_fc == 0) stop("the count query answered without a count, or zero")
  # Every principal-arterial record in the city's box, by municipality and class, to show what the selection
  # by MUNICIPALITY_DESC leaves out (records outside the five boroughs, or with no municipality).
  box <- sprintf('{"xmin":%.0f,"ymin":%.0f,"xmax":%.0f,"ymax":%.0f,"spatialReference":{"wkid":2263}}', frame_x[1], frame_y[1], frame_x[2], frame_y[2])
  stats_q <- fc_query(list(where = "FUNC_CLASS IN (1,2,4,11,12,14)", geometry = box, geometryType = "esriGeometryEnvelope", inSR = "2263",
                           spatialRel = "esriSpatialRelIntersects", groupByFieldsForStatistics = "MUNICIPALITY_DESC,FUNC_CLASS",
                           outStatistics = '[{"statisticType":"count","onStatisticField":"OBJECTID","outStatisticFieldName":"n"}]', f = "json"))
  st_path <- fetch(fc_dir, "functional_class_box_stats.json", stats_q, src_fc,
                   rows_of = function(f) { d <- fromJSON(f); if (!is.null(d$error) || is.null(d$features)) stop("no statistics"); nrow(d$features) })
  # The server returns at most 1,000 records a request: pages ordered by OBJECTID.
  pages <- vapply(seq_len(ceiling(n_fc / 1000)), function(k) {
    fetch(fc_dir, sprintf("functional_class_nyc_%02d.geojson", k),
          fc_query(list(where = fc_where, outFields = "*", orderByFields = "OBJECTID", resultOffset = as.character((k - 1) * 1000),
                        resultRecordCount = "1000", outSR = "4326", f = "geojson")),
          src_fc, rows_of = function(p) nrow(st_read(p, quiet = TRUE)))
  }, "")
  list(j = j, n = n_fc, pages = pages, stats = st_path)
}, error = function(e) {
  if (fc_saved) stop("version 3: a saved NYSDOT file fails: ", conditionMessage(e))
  cat("version 3: the NYSDOT layer is neither saved nor reachable:", conditionMessage(e), "\n")
  # A first contact that saved some files before it failed leaves none of them (nor their manifest), so the
  # next run tries again from the start instead of stopping on a part of the layer.
  fc_new <- setdiff(list.files(fc_dir, all.files = TRUE, no.. = TRUE), fc_before)
  if (length(fc_new)) file.remove(file.path(fc_dir, fc_new))
  if (fc_made_dir && dir.exists(fc_dir) && length(list.files(fc_dir, all.files = TRUE, no.. = TRUE)) == 0) unlink(fc_dir, recursive = TRUE)
  NULL
})
check("version 3: NYSDOT layer saved in 1data/street_functional_class/", if (is.null(fc_raw)) "no" else "yes",
      if (fc_saved) !is.null(fc_raw) else NULL, if (is.null(fc_raw)) "version 3 dropped" else "")
f_fhwa <- file.path(fig_dir, "map_all_years_streets_fhwa.png")
if (is.null(fc_raw) && file.exists(f_fhwa)) file.remove(f_fhwa)   # no stale federal-rule map beside a table without it
if (!is.null(fc_raw)) {
  days <- unique(substr(manifest_of(fc_dir)$retrieved, 1, 10))
  check("NYSDOT files all retrieved on one day (one server state)", paste(days, collapse = " "), length(days) == 1)
  # The layer is fetched on every fresh build, as NYSDOT serves it that day (the author, 2026-12-29: a live
  # source, like NYPD's tables). Each file is compared with the copy saved on 2026-12-20, the one the two rules
  # were compared on, and a difference is reported: NYSDOT changed the layer, and the federal rule is built from
  # the layer as served.
  fc_md5_2026_12_20 <- c(
    `functional_class_layer.json` = "6694184f50adc4f774bb1059c376cac6",
    `functional_class_nyc_count.json` = "f6ecd1d5414c899898a213b29cb6d20f",
    `functional_class_nyc_01.geojson` = "9883081fb721b1daf4befcc57c8819ef",
    `functional_class_nyc_02.geojson` = "9e87b1a7e5f022c39f0b33aa6ed77e50",
    `functional_class_nyc_03.geojson` = "e8a531beea6f51e6a5074be3dbd8df48",
    `functional_class_nyc_04.geojson` = "121b2094c956fc0ba44acb2f2f658602",
    `functional_class_nyc_05.geojson` = "783babbf5ec4bc8df3b45fe5564b5423",
    `functional_class_nyc_06.geojson` = "7438e862b85717e14f21ed2c62ab8053",
    `functional_class_nyc_07.geojson` = "7d853e5f03ab080959174ec41f2238dc",
    `functional_class_nyc_08.geojson` = "5e6b808373ff1609190f9e1cc8e6fee2",
    `functional_class_nyc_09.geojson` = "1ecbc474915dfa72fb676381b6b0beab",
    `functional_class_nyc_10.geojson` = "22e983e4346a7c11592a400c0effc7d3",
    `functional_class_nyc_11.geojson` = "766afae194a2b572e715b2e1fadf2c97",
    `functional_class_box_stats.json` = "cdf4c8a56a0ef22fef61260d99aa48f9")
  fc_have <- setNames(manifest_of(fc_dir)$md5, manifest_of(fc_dir)$file)[names(fc_md5_2026_12_20)]
  fc_differ <- names(fc_md5_2026_12_20)[is.na(fc_have) | fc_have != fc_md5_2026_12_20]
  check("NYSDOT files: equal to the copy of 2026-12-20 (reported)", sprintf("%d of %d", length(fc_md5_2026_12_20) - length(fc_differ), length(fc_md5_2026_12_20)),
        NULL, if (length(fc_differ)) paste("NYSDOT changed the layer since 2026-12-20; differ:", paste(fc_differ, collapse = " ")) else "")
  sts <- as.data.table(fromJSON(fc_raw$stats)$features$attributes)
  sts[, in_selection := MUNICIPALITY_DESC %in% boro_label & FUNC_CLASS %in% c(11L, 12L, 14L)]
  cat("\nPrincipal-arterial records in the city's box, by municipality and class (rural codes 1, 2, 4 included):\n")
  print(sts[order(-in_selection, MUNICIPALITY_DESC, FUNC_CLASS)], nrows = 200, class = FALSE)
  check("records in the box with no municipality", sts[is.na(MUNICIPALITY_DESC) | MUNICIPALITY_DESC == "", sum(n)], NULL)
  check("records in the box with a rural code (1, 2, 4)", sts[FUNC_CLASS %in% c(1L, 2L, 4L), sum(n)], NULL)
}
fc_sf <- NULL
summ_fc <- NULL
if (!is.null(fc_raw)) {
  leg <- vapply(fc_raw$j$drawingInfo$renderer$uniqueValueInfos, function(u) sprintf("%s=%s", u$value, u$label), "")
  leg_ok <- vapply(names(fc_label), function(k) any(grepl(sprintf("^%s=.*%s", k, fc_label[[k]]), leg)), TRUE)
  check("FUNC_CLASS 11, 12, 14 are the principal arterials in the layer's legend", paste(leg[grepl("^1[124]=", leg)], collapse = " | "), all(leg_ok))
  keep_cols <- c("OBJECTID", "UNIQUE_ID", "FUNC_CLASS", "SEGMENT_NAME", "ROUTE_NO", "MUNICIPALITY_DESC", "FROM_DATE", "TO_DATE")
  fc_all <- do.call(rbind, lapply(fc_raw$pages, function(p) {
    g <- st_read(p, quiet = TRUE)
    for (v in setdiff(keep_cols, names(g))) g[[v]] <- NA
    for (v in keep_cols) g[[v]] <- as.character(g[[v]])
    st_cast(g[, keep_cols], "MULTILINESTRING")
  }))
  # Dates come as milliseconds since 1970 (ArcGIS), or as text if the reader parsed them.
  to_day <- function(x) {
    out <- as.Date(rep(NA_character_, length(x)))
    ms_ <- !is.na(x) & grepl("^[0-9.]+(e\\+?[0-9]+)?$", x)
    out[ms_] <- as.Date(as.POSIXct(as.numeric(x[ms_]) / 1000, origin = "1970-01-01", tz = "UTC"))
    tx <- !is.na(x) & !ms_
    out[tx] <- as.Date(substr(x[tx], 1, 10))
    out
  }
  fc_all$from_date <- to_day(fc_all$FROM_DATE)
  fc_all$to_date <- to_day(fc_all$TO_DATE)
  fc_all$FUNC_CLASS <- as.integer(fc_all$FUNC_CLASS)
  check("functional class records read equal the server's count", nrow(fc_all), nrow(fc_all) == fc_raw$n, sprintf("count %s", fmt(fc_raw$n)))
  check("functional class OBJECTID unique", uniqueN(fc_all$OBJECTID), uniqueN(fc_all$OBJECTID) == nrow(fc_all))
  check("every record is code 11, 12 or 14, in one of the five boroughs", sum(!fc_all$FUNC_CLASS %in% c(11L, 12L, 14L) | !fc_all$MUNICIPALITY_DESC %in% boro_label),
        all(fc_all$FUNC_CLASS %in% c(11L, 12L, 14L)) && all(fc_all$MUNICIPALITY_DESC %in% boro_label))
  ended <- !is.na(fc_all$TO_DATE) & nzchar(fc_all$TO_DATE)
  check("every end date reads as a date", sum(ended & is.na(fc_all$to_date)), sum(ended & is.na(fc_all$to_date)) == 0)
  check("records with an end date (earlier versions; not drawn)", sum(ended), NULL,
        sprintf("ended %s to %s", min(fc_all$to_date, na.rm = TRUE), max(fc_all$to_date, na.rm = TRUE)))
  fc_sf <- st_transform(fc_all[!ended, ], 2263)
  check("current records (no end date): the federal-rule layer", nrow(fc_sf), NULL,
        sprintf("start dates %s to %s", min(fc_sf$from_date, na.rm = TRUE), max(fc_sf$from_date, na.rm = TRUE)))
  check("current records: UNIQUE_ID unique", uniqueN(fc_sf$UNIQUE_ID), uniqueN(fc_sf$UNIQUE_ID) == nrow(fc_sf), sprintf("of %s", fmt(nrow(fc_sf))))
  check("federal-rule layer is EPSG:2263", st_crs(fc_sf)$epsg, isTRUE(st_crs(fc_sf)$epsg == 2263))
  check("federal-rule layer: no empty geometry", sum(st_is_empty(fc_sf)), sum(st_is_empty(fc_sf)) == 0)
  n_out_fc <- sum(!vapply(st_geometry(fc_sf), bbox_in_frame, TRUE))
  check("federal-rule segments inside the map frame", n_out_fc, n_out_fc == 0)
  fc_sf$miles <- as.numeric(st_length(fc_sf)) / 5280
  fc_sf$boro <- toupper(fc_sf$MUNICIPALITY_DESC)
  fc_sf$major_class <- c(`11` = "interstate (11)", `12` = "expressway (12)", `14` = "other principal arterial (14)")[as.character(fc_sf$FUNC_CLASS)]
  fc_sf$draw_class <- factor(fifelse(fc_sf$FUNC_CLASS %in% c(11L, 12L), "Interstate or expressway", "Other principal arterial"),
                             c("Interstate or expressway", "Other principal arterial"))
  fs <- as.data.table(st_drop_geometry(fc_sf))
  fs[, shape := shape_key(fc_sf)]
  summ_fc <- make_summary(fs, c("interstate (11)", "expressway (12)", "other principal arterial (14)"),
                          "NYSDOT functional class (FHWA), current records: principal arterial and above (codes 11, 12, 14)",
                          paste("segments as NYSDOT stores them, each stretch counted once per class and borough (two routes can share",
                                "a road, such as I-95 and US-1); borough is the layer's MUNICIPALITY_DESC"))
  print(summ_fc[, !c("rule", "note")], class = FALSE)

  # Reported, no rule: the two rules compared by street name (names normalized as for the station addresses;
  # a street named differently in the two sources does not match).
  section("the two street rules compared by street name")
  wk_tab <- merge(wk_tab, fs[, .(boro, street = norm_street(SEGMENT_NAME), miles)][, .(fhwa_mi = round(sum(miles), 1)), by = .(boro, street)],
                  by = c("boro", "street"), all.x = TRUE)
  wk_tab[is.na(fhwa_mi), fhwa_mi := 0]
  cat("Well-known arterials: miles in the main rule (LION roadbed) and in the federal rule (NYSDOT):\n")
  print(wk_tab[order(boro, street), .(boro, street, roadbed_mi, in_layer_mi, share_in_layer, fhwa_mi)], nrows = 100, class = FALSE)
  # Highways are in both rules (LION RW_TYPE 2; FHWA 11 and 12) but named differently in the two sources
  # ("SHORE PARKWAY" for the Belt Parkway), so the lists compare the other streets: truck routes that are not
  # highways against other principal arterials (14). Records without a name are left out of the lists.
  five_fc <- merge(five[, .(street, boro, main_rule_segments = flagged)],
                   fs[, .(boro, street = norm_street(SEGMENT_NAME), miles)][, .(federal_rule_mi = round(sum(miles), 1)), by = .(boro, street)],
                   by = c("boro", "street"), all.x = TRUE)
  five_fc[is.na(federal_rule_mi), federal_rule_mi := 0]
  cat("\nThe five named streets: main-rule segments flagged, and federal-rule miles of that name:\n")
  print(five_fc, class = FALSE)
  by_name_l <- ms[major_class != "highway", .(lion_mi = sum(miles)), by = .(boro, street = norm_street(Street))]
  by_name_f <- fs[FUNC_CLASS == 14L & !is.na(SEGMENT_NAME), .(fhwa_mi = sum(miles)), by = .(boro, street = norm_street(SEGMENT_NAME))]
  check("other principal arterials without a name (left out of the lists)", fs[FUNC_CLASS == 14L & is.na(SEGMENT_NAME), .N], NULL,
        sprintf("%.1f mi", fs[FUNC_CLASS == 14L & is.na(SEGMENT_NAME), sum(miles)]))
  both <- merge(by_name_l, by_name_f, by = c("boro", "street"), all = TRUE)
  both[is.na(lion_mi), lion_mi := 0][is.na(fhwa_mi), fhwa_mi := 0]
  cat("\nOther principal arterials (14) with the most miles and no truck-route segment of that name:\n")
  print(both[lion_mi == 0][order(-fhwa_mi)][1:20, .(boro, street, fhwa_mi = round(fhwa_mi, 1))], class = FALSE)
  cat("\nTruck routes (not highways) with the most miles and no other-principal-arterial (14) segment of that name:\n")
  print(both[fhwa_mi == 0][order(-lion_mi)][1:20, .(boro, street, lion_mi = round(lion_mi, 1))], class = FALSE)
  check("street names in both rules' arterial lists", both[lion_mi > 0 & fhwa_mi > 0, .N], NULL,
        sprintf("%d names in the truck rule only, %d in the federal rule only", both[fhwa_mi == 0, .N], both[lion_mi == 0, .N]))
}

section("streets: summary table (map_major_streets_summary.csv)")
summ <- rbind(summ_lion, summ_fc)
fwrite(summ, file.path(tab_dir, "map_major_streets_summary.csv"))
describe_saved(summ, "4analysis/Tables/map_major_streets_summary.csv", c("rule", "class", "borough"),
               nrow(major_sf) + if (is.null(fc_sf)) 0L else nrow(fc_sf),
               "main rule: see the truck-route benchmark above; federal rule: no benchmark available.")

# ---- figures -------------------------------------------------------------------------------------
section("figures")
base_layers <- function(boro_lw = 0.6, pct_lw = 0.15) {
  list(
    geom_sf(data = pcts, fill = NA, colour = col_pct, linewidth = pct_lw),
    geom_sf(data = boros, fill = NA, colour = col_boro, linewidth = boro_lw)
  )
}
map_coord <- coord_sf(crs = 2263, datum = NA, xlim = frame_x, ylim = frame_y, expand = FALSE)
map_theme <- theme_void(base_size = 11) +
  theme(plot.background = element_rect(fill = "white", colour = NA),
        plot.title = element_text(face = "bold", size = rel(1.3)),
        plot.caption = element_text(hjust = 0, size = rel(0.75), colour = "grey30"),
        plot.margin = margin(10, 10, 10, 10))
dots <- geom_point(data = inc_fig, aes(x_coord_cd, y_coord_cd), colour = col_dot, alpha = dot_alpha, size = size_all, stroke = 0)
title_all <- sprintf("Every shooting incident in New York City, %d-%d (%s incidents)", first_year, last_year, fmt(nrow(inc_fig)))
drawn <- function(p, i) nrow(na.omit(layer_data(p, i)[, c("x", "y")]))

if (!is.null(stations)) {
  n_fac <- stations[grepl("^DCP Facilities", source), .N]
  n_page <- stations[grepl("^NYPD precinct page", source), .N]
  p_st <- ggplot() +
    base_layers() +
    dots +
    geom_point(data = stations, aes(x, y), shape = 21, fill = col_station, colour = "white", size = 1.9, stroke = 0.35) +
    geom_label(data = stations, aes(x, y, label = precinct), size = 1.75, nudge_x = 1300, hjust = 0, colour = col_station,
               fill = alpha("white", 0.8), label.size = 0, label.padding = unit(0.05, "lines"), label.r = unit(0, "lines")) +
    map_coord + map_theme +
    labs(title = title_all,
         subtitle = sprintf("Blue: the %d precinct station houses, labelled with the precinct number. Red-orange: one dot per incident at %d%% opacity.",
                            nrow(stations), round(100 * dot_alpha)),
         caption = paste(paste("Source:", src_incidents), src_bounds,
                         sprintf("Stations: %d from the DCP Facilities Database (NYC Open Data 67g2-p84d, rows of %s), matched to precincts by name; %d from the precinct's NYPD page",
                                 n_fac, fac_updated, n_page),
                         sprintf("(read %s), placed with DCP GeoSearch (PAD): the %d precincts the database lacks, precinct %s (moved), and precincts %s. Current locations;",
                                 paste(sort(unique(page_rows$retrieved)), collapse = ", "), length(unmatched),
                                 paste(moved_use_page, collapse = ", "), paste(replace_with_page, collapse = ", ")),
                         sprintf("no housing, transit or satellite sites. Precincts %s are placed by the city's place name for the station house, as their page addresses cannot be geocoded.",
                                 paste(place_name_for, collapse = " and ")),
                         paste(unit_dot, "One marker per station house."), sep = "\n"))
  f_st <- file.path(fig_dir, "map_all_years_stations.png")
  ggsave(f_st, p_st, width = 10, height = 10.6, dpi = 250, type = "cairo")
  check("station map: dots drawn equal the incidents dated 2006-2025", drawn(p_st, 3), drawn(p_st, 3) == n_ref)
  check("station map: markers drawn, one per precinct", drawn(p_st, 4), drawn(p_st, 4) == n_precincts)
}

major_sf$draw_class <- factor(major_sf$draw_class, c("Highway", "Truck route"))
# Truck routes first, highways over them; both under the borough outlines and the dots.
major_sf <- major_sf[order(major_sf$draw_class, decreasing = TRUE), ]
n_hwy <- sum(major_sf$draw_class == "Highway")
p_tr <- ggplot() +
  geom_sf(data = pcts, fill = NA, colour = col_pct, linewidth = 0.15) +
  geom_sf(data = major_sf, aes(colour = draw_class, linewidth = draw_class)) +
  geom_sf(data = boros, fill = NA, colour = col_boro, linewidth = 0.6) +
  dots +
  scale_colour_manual(NULL, values = c(Highway = col_highway, `Truck route` = col_truck),
                      labels = c(Highway = "Highway (LION RW_TYPE 2)", `Truck route` = "Truck route, through or local (NYC DOT)")) +
  scale_linewidth_manual(NULL, values = c(Highway = lw_highway, `Truck route` = lw_truck),
                         labels = c(Highway = "Highway (LION RW_TYPE 2)", `Truck route` = "Truck route, through or local (NYC DOT)")) +
  map_coord + map_theme +
  theme(legend.position = "inside", legend.position.inside = c(0.02, 0.97), legend.justification = c(0, 1),
        legend.key.width = unit(1.6, "lines"), legend.text = element_text(size = rel(0.8))) +
  labs(title = title_all,
       subtitle = sprintf("With the major streets, for orientation: highways (heavy) and designated truck routes (light). Red-orange: one dot per incident at %d%% opacity.",
                          round(100 * dot_alpha)),
       caption = paste(paste("Source:", src_incidents), src_bounds,
                       "Streets: LION 26D (DCP, created 2026-10-23), roadbed view: a divided street or highway is drawn as its carriageways. A segment is drawn if it is a highway",
                       "or a designated truck route. A truck route is a regulatory designation by NYC DOT, not a measure of a street's width.",
                       paste(unit_dot, "Unit of the streets: LION segments."), sep = "\n"))
f_tr <- file.path(fig_dir, "map_all_years_streets_truck.png")
ggsave(f_tr, p_tr, width = 10, height = 10.6, dpi = 250, type = "cairo")
check("street map: dots drawn equal the incidents dated 2006-2025", drawn(p_tr, 4), drawn(p_tr, 4) == n_ref)
check("street map: segments drawn equal the major layer", nrow(layer_data(p_tr, 2)), nrow(layer_data(p_tr, 2)) == nrow(major_sf))

if (!is.null(fc_sf)) {
  fc_draw <- fc_sf[order(fc_sf$draw_class, decreasing = TRUE), ]   # other principal arterials first, then the heavier class
  fc_day <- substr(manifest_of(fc_dir)[file == "functional_class_layer.json", retrieved], 1, 10)
  lab_fc <- c(`Interstate or expressway` = "Principal arterial: interstate or expressway (FHWA 11, 12)",
              `Other principal arterial` = "Principal arterial, other (FHWA 14)")
  p_fc <- ggplot() +
    geom_sf(data = pcts, fill = NA, colour = col_pct, linewidth = 0.15) +
    geom_sf(data = fc_draw, aes(colour = draw_class, linewidth = draw_class)) +
    geom_sf(data = boros, fill = NA, colour = col_boro, linewidth = 0.6) +
    dots +
    scale_colour_manual(NULL, values = c(`Interstate or expressway` = col_highway, `Other principal arterial` = col_truck), labels = lab_fc) +
    scale_linewidth_manual(NULL, values = c(`Interstate or expressway` = lw_highway, `Other principal arterial` = lw_truck), labels = lab_fc) +
    map_coord + map_theme +
    theme(legend.position = "inside", legend.position.inside = c(0.02, 0.97), legend.justification = c(0, 1),
          legend.key.width = unit(1.6, "lines"), legend.text = element_text(size = rel(0.8))) +
    labs(title = title_all,
         subtitle = sprintf("With the principal arterials, for orientation: interstates and expressways (heavy), other principal arterials (light).\nRed-orange: one dot per incident at %d%% opacity.",
                            round(100 * dot_alpha)),
         caption = paste(paste("Source:", src_incidents), src_bounds,
                         sprintf("Streets: NYSDOT functional class layer (gisportalny.dot.ny.gov, FunctionalClass/MapServer, layer 1), downloaded %s; current records (no end date) in the five boroughs.", fc_day),
                         "A segment is drawn if its FHWA functional class is principal arterial or above (New York State codes 11, 12, 14). Functional class is a federal planning category",
                         "for a road's role in the network, not a measure of its width.",
                         paste(unit_dot, "Unit of the streets: NYSDOT segments."), sep = "\n"))
  f_fc <- file.path(fig_dir, "map_all_years_streets_fhwa.png")
  ggsave(f_fc, p_fc, width = 10, height = 10.6, dpi = 250, type = "cairo")
  check("federal-rule map: dots drawn equal the incidents dated 2006-2025", drawn(p_fc, 4), drawn(p_fc, 4) == n_ref)
  check("federal-rule map: segments drawn equal the federal-rule layer", nrow(layer_data(p_fc, 2)), nrow(layer_data(p_fc, 2)) == nrow(fc_sf))
}

# ---- outputs -------------------------------------------------------------------------------------
section("outputs")
outs <- c(file.path(fig_dir, "map_all_years_streets_truck.png"), file.path(tab_dir, "map_major_streets_summary.csv"))
if (!is.null(stations)) outs <- c(file.path(fig_dir, "map_all_years_stations.png"), file.path(tab_dir, "map_stations.csv"), outs)
if (!is.null(fc_sf)) outs <- c(outs, file.path(fig_dir, "map_all_years_streets_fhwa.png"))
for (f in outs) check(sprintf("written by this run, not empty: %s", basename(f)), sprintf("%.0f KB", file.size(f) / 1024),
                      file.exists(f) && file.size(f) > 0 && file.mtime(f) >= run_start - 1)

section("manifests")
for (d in names(manifests)) {
  cat(sprintf("%s/manifest.csv\n", d))
  print(manifests[[d]][, .(file, retrieved, bytes, rows)], nrows = 200, class = FALSE)
}

section("result")
res <- rbindlist(checks)
fails <- res[pass == FALSE]
cat(sprintf("%d checks with a rule: %d pass, %d fail\n", sum(!is.na(res$pass)), sum(res$pass, na.rm = TRUE), nrow(fails)))
if (nrow(fails) > 0) {
  print(fails[, .(check, value, note)], class = FALSE)
  stop("checks failed")
}
# The two street layers as drawn, written only once every check has passed. No rule changes here.
st_write(major_sf[, c("Street", "draw_class", "major_class", "boro", "miles")], "3edited/streets_truck_rule.gpkg", layer = "streets",
         delete_dsn = TRUE, quiet = TRUE)
if (!is.null(fc_sf)) {
  st_write(fc_sf[, c("SEGMENT_NAME", "FUNC_CLASS", "draw_class", "major_class", "boro", "miles")], "3edited/streets_federal_rule.gpkg",
           layer = "streets", delete_dsn = TRUE, quiet = TRUE)
} else if (file.exists("3edited/streets_federal_rule.gpkg")) file.remove("3edited/streets_federal_rule.gpkg")
cat("all checks pass\n")
