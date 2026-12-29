# 11_maps_shotspotter.R
#
# Shooting maps by year with the 14 precincts where ShotSpotter launched in 2015, and the 2022 coverage zones
# traced from the Comptroller's audit (Map III), as the author set them on 2026-12-23, with the amendments made
# while the trace was built. How the coverage was sourced: the NYC Comptroller's audit FP23-074A
# (https://comptroller.nyc.gov/wp-content/uploads/documents/FP23-074A.pdf); the 2022 zones are traced from its Map III.
# Describes only: nothing is estimated or tested. The launch precincts are related to the shooting data only by
# the yearly counts the author asked for; the archived table's 2022 points are used once more, to place the audit's map.
#
# Reads:   3edited/incidents.rds                          one row per incident (02_build.R)
#          3edited/archive.rds                            the archived NYPD table, one row per victim-offender pair (02_build.R)
#          3edited/victims.rds                            one row per victim (02_build.R; a check on Chart III)
#          4analysis/Tables/map_incidents_by_year_boro.csv   citywide counts by year (03_maps.R; a check on the table)
#          1data/precinct_boundaries/nybb_26d/            borough polygons (DCP, 2026 vintage)
#          1data/precinct_boundaries/nypp_26d/            police precinct polygons (DCP, 2026 vintage)
#          1data/precinct_boundaries/nypp_14d/            the same, late 2014: the last file before the launch (a check)
#          1data/hand/launch_precincts_2015.csv          the audit's list of the 14 launch precincts, with its sentence
#          1data/hand/map3_control_points.csv            11 points where three precinct lines meet, read by eye on the
#                                                         audit's map; they start the fit only
#          1data/hand/map3_gap_closures.csv              2 breaks in the marker line, closed straight across (read by eye)
#          1data/hand/map3_faces_not_covered.csv         1 enclosed area that is a gap between outlines, not a zone
#          The three map3_* files give pixels as 1-based column and row indices of PDF page 24 rendered at 220 dpi,
#          counted from the top-left corner: the indices of the render array in this script.
# Writes:  1data/shotspotter/FP23-074A.pdf                the audit, as served (raw, never edited)
#          1data/shotspotter/manifest.csv                 file, source, URL, retrieval time, bytes, md5, rows
#          3edited/shotspotter_zones_2022.gpkg            the traced 2022 coverage zones, on land, EPSG:2263
#          3edited/shotspotter_map3_fit.rds               the placement: both fits, the matched dots, the control points
#          4analysis/Figures/map_shotspotter_main.png     2006, 2013, 2015, 2016, 2025
#          4analysis/Figures/map_shotspotter_zones_by_year.png  2006-2025, 20 panels (not map_shotspotter_by_year.png, which is 07_murders_911_maps.R's)
#          4analysis/Figures/map_shotspotter_trace_check.png   the audit's map beside the traced zones
#          4analysis/Tables/map_shotspotter_launch_counts.csv  incidents by year inside and outside the launch precincts
#
# How the 2022 zones are traced (the author's step 2, as amended while the trace was built):
#   1. PDF page 24 (report p. 19) is rendered at 220 dpi. The photo is a fixed rectangle of 1,430 x 1,348 px, the size
#      pdfimages -list reported for the embedded image (220 ppi) on 2026-12-23.
#   2. The red marker is picked out by colour, small gaps are closed by thickening the lines 7 px (two wider breaks
#      are closed by hand), and each closed network of lines is filled, less the areas judged gaps between outlines
#      (hand file); the marker line counts as inside the zone. The thickening is then taken back.
#   3. Placement: the hand-read points give a starting fit. The map's black dots are the audit's 2022 confirmed
#      shootings, whose counts by borough (Chart III) equal the rows of the archived NYPD table. The dots are matched
#      to the archive's 2022 points (mutual nearest neighbours, the radius shrinking from 20 to 6 px, then repeated
#      until the matches no longer change), and the final fit, a third-degree polynomial from photo pixels to
#      EPSG:2263, uses the matched dots only. The current collection's points are matched too, as a comparison.
#   4. The zones are moved onto the city grid and clipped to land (nybb_26d), one zone per network.
#
# Every map is drawn in EPSG:2263 (NY Long Island state plane, feet).
# A raw file is fetched once; a rerun reads what is saved. To refresh one, delete it with its manifest row.
# No request carries personal information: R's default user agent, no token.
#
# Run from the repo root:  Rscript 2scripts/11_maps_shotspotter.R > 3logs/11_maps_shotspotter.log 2>&1

library(data.table)
library(sf)
# GeoPackages record when they were last changed; a fixed date makes a rebuild give the same bytes.
Sys.setenv(OGR_CURRENT_DATE = "2026-01-01T00:00:00.000Z")
library(ggplot2)
library(pdftools)
library(isoband)
library(patchwork)

# Midblock: run from the repo root; the build makes its own folders, which git ignores.
stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
for (d in c("1data", "3edited", "3logs", "4analysis")) dir.create(d, showWarnings = FALSE, recursive = TRUE)
fig_dir <- "4analysis/Figures"
tab_dir <- "4analysis/Tables"
ss_dir  <- "1data/shotspotter"
hand_dir <- "1data/hand"   # Midblock: the hand-built files, in git
for (d in c(fig_dir, tab_dir, ss_dir)) dir.create(d, showWarnings = FALSE, recursive = TRUE)
options(timeout = 120)
run_start <- Sys.time()
pk <- c("data.table", "sf", "ggplot2", "pdftools", "isoband", "patchwork")
cat(R.version.string, "|", paste(sprintf("%s %s", pk, sapply(pk, function(p) as.character(packageVersion(p)))), collapse = ", "),
    "| poppler", poppler_config()$version, "| run", format(run_start, "%Y-%m-%d %H:%M:%S %Z"), "\n")

# Checks: pass = NULL is reported with no rule; otherwise one TRUE or FALSE, and a rule that cannot be
# evaluated fails. The script stops at the end if any failed.
checks <- list()
check <- function(name, value, pass = NULL, note = "") {
  pass <- if (is.null(pass)) NA else length(pass) == 1 && isTRUE(pass)
  value <- if (length(value) == 1) as.character(value) else "(not one value)"
  checks[[length(checks) + 1]] <<- data.table(check = name, value = value, pass = pass, note = paste(note, collapse = " "))
  cat(sprintf("%-78s %-16s %s %s\n", name, value, ifelse(is.na(pass), "", ifelse(pass, "PASS", "FAIL")), paste(note, collapse = " ")))
}
section <- function(x) cat("\n==== ", x, " ", strrep("=", max(0, 90 - nchar(x))), "\n", sep = "")
fmt <- function(x) format(x, big.mark = ",", scientific = FALSE, trim = TRUE)
md5 <- function(path) unname(tools::md5sum(path))
flat <- function(s) gsub("\\s+", " ", s)

# Diagnostics printed after a dataset is saved: rows, key uniqueness, missing rates, ranges, benchmark.
describe_saved <- function(dt, label, key, rows_before, benchmark) {
  cat(sprintf("\n-- saved: %s\n", label))
  cat(sprintf("rows before: %s; rows after: %s\n", fmt(rows_before), fmt(nrow(dt))))
  cat(sprintf("key (%s) unique: %s\n", paste(key, collapse = ", "), uniqueN(dt, by = key) == nrow(dt)))
  miss <- sapply(dt, function(v) mean(is.na(v) | (is.character(v) & v == "")))
  cat("missing share by column:", paste(sprintf("%s %.3f", names(miss), miss), collapse = "; "), "\n")
  for (v in names(dt)[sapply(dt, is.numeric)]) {
    cat(sprintf("range of %s: %s to %s\n", v, format(min(dt[[v]], na.rm = TRUE)), format(max(dt[[v]], na.rm = TRUE))))
  }
  cat("benchmark:", benchmark, "\n")
}

# ---- settings ------------------------------------------------------------------------------------
first_year <- 2006L
last_year  <- 2025L          # figures end at 2025; later years are in the table only (the partial year is read from the data)
main_years <- c(2006L, 2013L, 2015L, 2016L, 2025L)   # the author's main comparison
launch_day <- "16 March 2015"                        # Bronx (mayor's release; AP); Brooklyn was to follow the next week (AP)
audit_url <- "https://comptroller.nyc.gov/wp-content/uploads/documents/FP23-074A.pdf"
audit_sqmi <- 90.33          # report p. 4: Phases IV-VI raised the coverage "to a total of 90.33 square miles"
n_launch <- 14L
boro_order <- c("BRONX", "BROOKLYN", "MANHATTAN", "QUEENS", "STATEN ISLAND")
# The audit's Chart III (report p. 16, PDF p. 21): total confirmed gunshot incidents by borough, in boro_order.
chart3 <- data.table(boro = boro_order, y2014 = c(446L, 614L, 143L, 218L, 43L), y2022 = c(535L, 568L, 307L, 266L, 40L))

# Tracing settings. They shape the traced zones; they were listed for the author's review,
# and the trace-check figure shows their effect. Tested in scratch on 2026-12-23.
map_page <- 24L; map_dpi <- 220
photo_cols <- 221:1650       # the Map III photo on the page render
photo_rows <- 312:1659
red_rule  <- list(hue_lo = 0.03, hue_hi = 0.97, sat_min = 0.40, val_min = 0.30)   # the red marker: hue within 0.03 of red
close_px  <- 7               # lines thickened by 7 px to close small gaps, then taken back
min_face_px <- 300           # an enclosed area under 300 px (about 0.1 sq mi) does not make a network a zone
dot_rule  <- list(val_max = 0.45, sat_max = 0.50, area_min = 6, area_max = 80, box_max = 11, aspect_max = 2.2)
icp_radii <- c(20, 15, 12, 10, 8, 6)   # match radius in px, by round; the last is repeated until the matches settle
fit_degree <- 3L
dot_year <- 2022L            # the year of the map's dots (report p. 19: "confirmed shootings in 2022")
expect <- list(red_px = 82704, dot_blobs = 894)   # this render on 2026-12-23 (poppler 26.01.0); a drift over 2% fails
cv_block_px <- 150           # tiles for the held-out placement check (5 interleaved folds)
null_shift_px <- 30          # dots shifted this far east give the null distance
deg_switch_n <- 60L          # fewer matches than this: an affine fit for the next round
simplify_px <- 0.5          # the traced outlines are simplified by this much before the thickening is taken back
speck_px <- 50               # red specks smaller than this are left out of the marker-width estimate
drift_tol <- 0.02            # the drift checks on red pixels and dot blobs

# Okabe-Ito colours. Dots and outlines as in 03_maps.R.
dot_alpha <- 0.30
col_dot    <- "#D55E00"   # vermillion
col_boro   <- "#000000"
col_pct    <- "grey80"
col_launch <- "#0072B2"   # blue
col_zone   <- "#009E73"   # bluish green
col_seed   <- "#E69F00"   # orange (trace check only)
sqft_per_sqmi <- 5280^2

src_incidents <- "NYPD Shootings (2006-Present), NYC Open Data 5ucz-vwe8, built in 3edited/incidents.rds."
src_bounds    <- "Outlines: DCP borough boundaries (nybb_26d, heavy) and police precincts (nypp_26d, faint; the 2026 precincts in every year)."
src_launch    <- paste("Blue: the 14 precincts where ShotSpotter launched in 2015, as listed by the NYC Comptroller's audit FP23-074A (June 2024, report p. 16):",
                       "Bronx 40, 41, 42, 46, 48; Brooklyn 67, 71, 73, 75, 77, 79, 81, 83, 90. The first coverage, about 15 sq mi (report p. 4), lay within parts of these precincts.")
# The unit (the author, 2026-12-25): NYPD places a shooting near an intersection at the intersection, and other
# shootings mostly at the middle of the nearest street segment (NYPD's footnotes to the shooting data).
unit_dot      <- "Unit: one dot per shooting incident, at the point NYPD records (an intersection or a midblock point); incidents at one point overlap."

# ---- manifest and fetch (the pattern of 08_nycha_download.R) --------------------------------------
manifest_path <- file.path(ss_dir, "manifest.csv")
manifest <- if (file.exists(manifest_path)) fread(manifest_path, colClasses = "character") else
  data.table(file = character(), source = character(), url = character(), retrieved = character(),
             bytes = character(), md5 = character(), rows = character())
add_row <- function(row) {
  manifest <<- rbind(manifest[file != row$file], row, fill = TRUE)
  fwrite(manifest, manifest_path)
}
fetch <- function(fname, url, source, rows_of = NULL) {
  path <- file.path(ss_dir, fname)
  if (file.exists(path) && !identical(manifest[file == fname, url], url)) {
    stop(fname, ": the saved file answers a different request; delete it and its manifest row, then rerun")
  }
  if (!file.exists(path)) {
    tmp <- paste0(path, ".part")
    on.exit(if (file.exists(tmp)) file.remove(tmp), add = TRUE)
    if (download.file(url, tmp, mode = "wb", quiet = TRUE) != 0) stop("download failed: ", url)
    n_rows <- if (is.null(rows_of)) "" else as.character(rows_of(tmp))
    file.rename(tmp, path)
    add_row(data.table(file = fname, source = source, url = url, retrieved = format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"),
                       bytes = as.character(file.size(path)), md5 = md5(path), rows = n_rows))
    cat(sprintf("fetched %s\n", fname))
  } else {
    row <- manifest[file == fname]
    if (row$md5 != md5(path)) stop(fname, ": md5 differs from its manifest row; the raw file changed")
    cat(sprintf("saved   %s (retrieved %s)\n", fname, row$retrieved))
  }
  path
}
# A hand-built raw file: read and checked first; registered in the manifest only after its checks pass, and its
# md5 checked on every later run.
read_hand <- function(fname, cols) {
  path <- file.path(hand_dir, fname)
  check(sprintf("%s present", fname), path, file.exists(path))
  if (!file.exists(path)) stop(fname, " is missing")
  old <- manifest[file == fname]
  if (nrow(old) == 1 && old$md5 != md5(path)) stop(fname, ": md5 differs from its manifest row; the raw file changed")
  d <- fread(path, encoding = "UTF-8")
  ok <- all(cols %in% names(d))
  check(sprintf("%s: the expected columns", fname), paste(setdiff(cols, names(d)), collapse = " "), ok)
  if (!ok) stop(fname, " lacks columns (above); nothing registered")
  d
}
register_hand <- function(fname, source, rows) {
  path <- file.path(hand_dir, fname)
  if (nrow(manifest[file == fname]) == 0) add_row(data.table(file = fname, source = source, url = "", retrieved = "hand-built; in git (1data/hand/)",
                                                            bytes = as.character(file.size(path)), md5 = md5(path), rows = as.character(rows)))
}

# Polynomial maps between photo pixels and EPSG:2263, inputs centred and scaled.
design <- function(a, b, deg) {
  cols <- list(rep(1, length(a)), a, b)
  if (deg >= 2) cols <- c(cols, list(a^2, a * b, b^2))
  if (deg >= 3) cols <- c(cols, list(a^3, a^2 * b, a * b^2, b^3))
  do.call(cbind, cols)
}
make_map <- function(u, v, tx, ty, deg) {
  m <- list(cu = mean(u), su = sd(u), cv = mean(v), sv = sd(v), deg = deg)
  X <- design((u - m$cu) / m$su, (v - m$cv) / m$sv, deg)
  m$bx <- lm.fit(X, tx)$coefficients
  m$by <- lm.fit(X, ty)$coefficients
  if (anyNA(m$bx) || anyNA(m$by)) stop("a polynomial fit has NA coefficients")
  m
}
apply_map <- function(m, u, v) {
  X <- design((u - m$cu) / m$su, (v - m$cv) / m$sv, m$deg)
  cbind(drop(X %*% m$bx), drop(X %*% m$by))
}
# Polygons of the TRUE cells of a logical matrix M[x, y] on the page grid (x = page column, y = page row).
polys_of <- function(M, xs, ys) {
  ib <- isobands(x = xs, y = ys, z = t(M * 1), levels_low = 0.5, levels_high = 1.5)
  st_cast(st_sfc(iso_to_sfg(ib)[[1]]), "POLYGON")
}
dilate <- function(M, r) {
  out <- M
  n1 <- nrow(M); n2 <- ncol(M)
  for (dx in -r:r) for (dy in -r:r) {
    if (dx^2 + dy^2 > r^2 || (dx == 0 && dy == 0)) next
    xs <- max(1, 1 + dx):min(n1, n1 + dx); ys <- max(1, 1 + dy):min(n2, n2 + dy)
    sh <- matrix(FALSE, n1, n2)
    sh[xs, ys] <- M[xs - dx, ys - dy]
    out <- out | sh
  }
  out
}
nearest_ft <- function(q, pts) vapply(seq_len(nrow(q)), function(i) sqrt(min((pts$x - q[i, 1])^2 + (pts$y - q[i, 2])^2)), 0)
md5_of <- function(obj) { tf <- tempfile(); on.exit(unlink(tf)); if (is.raw(obj)) writeBin(obj, tf) else fwrite(obj, tf); md5(tf) }

# ---- data ----------------------------------------------------------------------------------------
section("data")
inc <- readRDS("3edited/incidents.rds")
arc <- readRDS("3edited/archive.rds")
boros <- st_read("1data/precinct_boundaries/nybb_26d/nybb_26d/nybb.shp", quiet = TRUE)
pcts  <- st_read("1data/precinct_boundaries/nypp_26d/nypp_26d/nypp.shp", quiet = TRUE)
pcts14 <- st_read("1data/precinct_boundaries/nypp_14d/nypp_14d/nypp.shp", quiet = TRUE)
pcts$Precinct <- as.integer(pcts$Precinct); pcts14$Precinct <- as.integer(pcts14$Precinct)
check("boundary files are EPSG:2263", paste(st_crs(boros)$epsg, st_crs(pcts)$epsg, st_crs(pcts14)$epsg),
      st_crs(boros)$epsg == 2263 && st_crs(pcts)$epsg == 2263 && st_crs(pcts14)$epsg == 2263)
check("incident_key unique in incidents", uniqueN(inc$incident_key), uniqueN(inc$incident_key) == nrow(inc))
check("every incident has state-plane coordinates", sum(is.na(inc$x_coord_cd) | is.na(inc$y_coord_cd)), !anyNA(inc$x_coord_cd) && !anyNA(inc$y_coord_cd))
inc_fig <- inc[year >= first_year & year <= last_year]
n_ref <- inc[occur_date >= as.Date(sprintf("%d-01-01", first_year)) & occur_date <= as.Date(sprintf("%d-12-31", last_year)), .N]
check("incidents 2006-2025 (year) equal those dated 2006-2025", nrow(inc_fig), nrow(inc_fig) == n_ref, "23,988 in 3logs/03_maps.log")

# The frame of 03_maps.R: the bounding box of the five borough polygons, padded by 1,000 ft on each side.
bb <- st_bbox(boros)
frame_x <- c(bb[["xmin"]] - 1000, bb[["xmax"]] + 1000)
frame_y <- c(bb[["ymin"]] - 1000, bb[["ymax"]] + 1000)
in_frame <- function(x, y) x >= frame_x[1] & x <= frame_x[2] & y >= frame_y[1] & y <= frame_y[2]
bbox_in_frame <- function(g) { b <- st_bbox(g); in_frame(b[["xmin"]], b[["ymin"]]) && in_frame(b[["xmax"]], b[["ymax"]]) }
check("incidents 2006-2025 inside the frame", inc_fig[!in_frame(x_coord_cd, y_coord_cd), .N], all(inc_fig[, in_frame(x_coord_cd, y_coord_cd)]))

# ---- raw files -----------------------------------------------------------------------------------
section("raw files: the audit and the hand-built files")
pdf_path <- fetch("FP23-074A.pdf", audit_url, "NYC Comptroller, audit FP23-074A (June 20, 2024), full report PDF",
                  rows_of = function(p) sprintf("%d pages", pdf_info(p)$pages))
n_pages <- pdf_info(pdf_path)$pages
# Midblock: the audit is fetched on every fresh build, so it is checked against the copy the trace was made on.
check("audit PDF: md5 equals the copy of 2026-12-23", md5(pdf_path), md5(pdf_path) == "7e6550486ebc73e05890e5a271fbb6a6")
check("audit PDF: 48 pages", n_pages, n_pages == 48)
page_txt <- pdf_text(pdf_path)
quotes <- list(
  list(9,  "covering about 15 square miles within New York City for one year", "Phase I, about 15 sq mi (report p. 4)"),
  list(10, "to a total of 90.33 square miles", "the contracted total after Phases IV-VI (report p. 5)"),
  list(21, "Sensors were initially set up in the following precincts: 40, 41, 42, 46, and 48 in the Bronx; and 67, 71, 73, 75, 77, 79, 81, 83, and 90 in Brooklyn.", "the launch precincts (report p. 16)"),
  list(21, "Chart III: Total Confirmed Gunshot Incidents by Borough (2014 & 2022)", "Chart III (report p. 16)"),
  list(24, "Map III: ShotSpotter Coverage Areas (2022)", "the map traced here (report p. 19)"),
  list(24, "overlaying the ShotSpotter coverage areas on a map showing the number of confirmed shootings in 2022", "its dots are 2022 confirmed shootings (report p. 19)"),
  list(43, "with confirmed shooting incidents placed on it", "the NYPD's reply on Map III (PDF p. 43)"))
for (qq in quotes) check(sprintf("PDF page %d quotes %s", qq[[1]], qq[[3]]), qq[[1]], grepl(qq[[2]], flat(page_txt[qq[[1]]]), fixed = TRUE))
c3_text <- flat(page_txt[21])
c3_in <- sapply(c(chart3$y2014, chart3$y2022), function(n) grepl(sprintf("\\b%d\\b", n), c3_text))
check("every Chart III value used here appears on PDF page 21", sum(c3_in), all(c3_in))
launch_sentence <- quotes[[3]][[2]]

lp <- read_hand("launch_precincts_2015.csv", c("precinct", "borough", "source", "source_url", "source_page", "quote"))
nums_in_sentence <- as.integer(regmatches(launch_sentence, gregexpr("\\b[0-9]{2}\\b", launch_sentence))[[1]])
lp_ok <- c(rows = nrow(lp) == n_launch && uniqueN(lp$precinct) == n_launch,
           quote = all(lp$quote == launch_sentence),
           numbers = identical(sort(lp$precinct), sort(nums_in_sentence)),
           boroughs = identical(lp[borough == "BRONX", sort(precinct)], c(40L, 41L, 42L, 46L, 48L)) &&
                      identical(lp[borough == "BROOKLYN", sort(precinct)], c(67L, 71L, 73L, 75L, 77L, 79L, 81L, 83L, 90L)))
check("launch_precincts_2015.csv: 14 unique rows, the sentence, its numbers, its boroughs", paste(names(lp_ok)[!lp_ok], collapse = " "), all(lp_ok))
if (!all(lp_ok)) stop("launch_precincts_2015.csv fails its checks; not registered")
register_hand("launch_precincts_2015.csv", "hand-built from the audit FP23-074A, report p. 16 (PDF p. 21); one row per precinct, with the sentence", nrow(lp))

seed <- read_hand("map3_control_points.csv", c("point", "precincts", "page_x", "page_y"))
# True positions: the vertices of nypp_26d shared by exactly the named precincts.
vx <- rbindlist(lapply(seq_len(nrow(pcts)), function(i) {
  cc <- st_coordinates(pcts[i, ])
  unique(data.table(p = pcts$Precinct[i], x = round(cc[, 1]), y = round(cc[, 2])))
}))[, .(pp = paste(sort(unique(p)), collapse = "/")), by = .(x, y)]
seed[, c("x", "y", "n_vert", "spread_ft") := {
  v <- vx[pp == .BY$precincts]
  list(mean(v$x), mean(v$y), nrow(v), if (nrow(v) > 0) max(sqrt((v$x - mean(v$x))^2 + (v$y - mean(v$y))^2)) else NA_real_)
}, by = precincts]
seed_ok <- nrow(seed) == 11 && !anyNA(seed$x) && all(seed$spread_ft <= 10)
check("map3_control_points.csv: 11 points, each a single meeting point in nypp_26d (within 10 ft)",
      sprintf("max spread %.1f ft", max(seed$spread_ft)), seed_ok)
if (!seed_ok) stop("map3_control_points.csv fails its checks; not registered")
register_hand("map3_control_points.csv", "hand-read by Claude: points where three precinct lines meet on the audit's Map III (PDF page 24 at 220 dpi)", nrow(seed))

gaps <- read_hand("map3_gap_closures.csv", c("closure", "zone", "x1", "y1", "x2", "y2"))
gap_ok <- nrow(gaps) == 2 && all(gaps[, sqrt((x2 - x1)^2 + (y2 - y1)^2)] < 40) &&
  all(gaps[, c(x1, x2)] %in% photo_cols) && all(gaps[, c(y1, y2)] %in% photo_rows)
check("map3_gap_closures.csv: 2 closures, each under 40 px, inside the photo", nrow(gaps), gap_ok)
if (!gap_ok) stop("map3_gap_closures.csv fails its checks; not registered")
register_hand("map3_gap_closures.csv", "hand-read by Claude: two breaks in the marker line on the audit's Map III, closed straight across", nrow(gaps))

fnc <- read_hand("map3_faces_not_covered.csv", c("face", "page_x", "page_y"))
fnc_ok <- all(fnc$page_x %in% photo_cols) && all(fnc$page_y %in% photo_rows)
check("map3_faces_not_covered.csv: points inside the photo", nrow(fnc), fnc_ok)
if (!fnc_ok) stop("map3_faces_not_covered.csv fails its checks; not registered")
register_hand("map3_faces_not_covered.csv", "hand-judged by Claude: enclosed areas on the audit's Map III that are gaps between outlines, not zones", nrow(fnc))

# ---- launch precincts ----------------------------------------------------------------------------
section("launch precincts")
launch_sf <- pcts[pcts$Precinct %in% lp$precinct, ]
check("the 14 launch precincts are in nypp_26d", nrow(launch_sf), nrow(launch_sf) == n_launch)
l14 <- pcts14[pcts14$Precinct %in% lp$precinct, ]
check("the 14 launch precincts are in nypp_14d (late 2014)", nrow(l14), nrow(l14) == n_launch)
check("nypp_14d launch precincts: invalid geometries (GDAL's ring warnings come from nypp_14d)", sum(!st_is_valid(l14)), NULL,
      sprintf("precincts %s", paste(l14$Precinct[!st_is_valid(l14)], collapse = " ")))
cmp <- rbindlist(lapply(sort(lp$precinct), function(p) {
  a <- st_geometry(launch_sf[launch_sf$Precinct == p, ]); b <- st_make_valid(st_geometry(l14[l14$Precinct == p, ]))
  data.table(precinct = p, sqmi_2026 = sum(as.numeric(st_area(a))) / sqft_per_sqmi, sqmi_2014 = sum(as.numeric(st_area(b))) / sqft_per_sqmi,
             differ_sqmi = sum(as.numeric(st_area(st_sym_difference(st_union(a), st_union(b))))) / sqft_per_sqmi)
}))
print(cmp[, .(precinct, sqmi_2026 = round(sqmi_2026, 3), sqmi_2014 = round(sqmi_2014, 3), differ_sqmi = round(differ_sqmi, 3))], class = FALSE)
check("launch precincts: area that differs between nypp_14d and nypp_26d (sq mi, all 14)", round(sum(cmp$differ_sqmi), 3), NULL,
      sprintf("largest: precinct %d, %.3f sq mi", cmp[which.max(differ_sqmi), precinct], max(cmp$differ_sqmi)))
check("launch precincts: land area (sq mi, nypp_26d)", round(sum(cmp$sqmi_2026), 1), NULL, "the first coverage was about 15 sq mi (report p. 4)")

# ---- trace: the audit's map ----------------------------------------------------------------------
section("trace: Map III, PDF page 24")
bm <- pdf_render_page(pdf_path, page = map_page, dpi = map_dpi, numeric = FALSE)   # raw [channel, x, y]
check("page render size (px)", paste(dim(bm)[2], dim(bm)[3]), dim(bm)[2] == 1870 && dim(bm)[3] == 2420)
check("photo rectangle: 1,430 x 1,348 px", paste(length(photo_cols), length(photo_rows)), length(photo_cols) == 1430 && length(photo_rows) == 1348)
render_md5 <- md5_of(as.vector(bm[1:3, photo_cols, photo_rows]))
cat(sprintf("md5 of the photo's pixels in this render: %s\n", render_md5))
chan <- function(k) matrix(as.integer(bm[k, photo_cols, photo_rows]), length(photo_cols))   # [x, y]
R <- chan(1); G <- chan(2); B <- chan(3)
hsv <- rgb2hsv(rbind(as.vector(R), as.vector(G), as.vector(B)))
H <- matrix(hsv[1, ], nrow(R)); S <- matrix(hsv[2, ], nrow(R)); V <- matrix(hsv[3, ], nrow(R))
white_inside <- mean(R > 245 & G > 245 & B > 245)
edge <- function(xs, ys) { r <- as.integer(bm[1, xs, ys]); g <- as.integer(bm[2, xs, ys]); b <- as.integer(bm[3, xs, ys]); mean(r > 245 & g > 245 & b > 245) }
white_around <- mean(c(edge(photo_cols, min(photo_rows) - 3), edge(photo_cols, max(photo_rows) + 3),
                       edge(min(photo_cols) - 3, photo_rows), edge(max(photo_cols) + 3, photo_rows)))
check("photo rectangle: almost no white pixels inside", sprintf("%.4f", white_inside), white_inside < 0.01)
check("photo rectangle: white just outside it", sprintf("%.3f", white_around), white_around > 0.95)

red <- (H < red_rule$hue_lo | H > red_rule$hue_hi) & S > red_rule$sat_min & V > red_rule$val_min
check("red-marker pixels (drift against this render on 2026-12-23)", fmt(sum(red)), abs(sum(red) / expect$red_px - 1) < drift_tol,
      sprintf("recorded %s; %s more pixels have hue in [0.94, 0.97) and are not counted", fmt(expect$red_px),
              fmt(sum(H >= 0.94 & H < red_rule$hue_hi & S > red_rule$sat_min & V > red_rule$val_min))))
red_drawn <- red                   # the marker as drawn, before the hand closures (for its width)
for (i in seq_len(nrow(gaps))) {   # the two breaks the thickening does not close
  tt <- seq(0, 1, length.out = 200)
  gx <- round(gaps$x1[i] + tt * (gaps$x2[i] - gaps$x1[i])) - min(photo_cols) + 1
  gy <- round(gaps$y1[i] + tt * (gaps$y2[i] - gaps$y1[i])) - min(photo_rows) + 1
  red[cbind(gx, gy)] <- TRUE
}
net <- polys_of(dilate(red, close_px), photo_cols, photo_rows)
comp <- data.table(component = seq_along(net), line_px = as.numeric(st_area(net)),
                   outer_px = vapply(net, function(p) as.numeric(st_area(st_polygon(list(p[[1]])))), 0))
faces <- rbindlist(lapply(seq_along(net), function(i) {
  p <- net[[i]]
  if (length(p) < 2) return(NULL)
  data.table(component = i, ring = 2:length(p), area_px = vapply(p[-1], function(r) as.numeric(st_area(st_polygon(list(r)))), 0))
}))
faces[, large := area_px >= min_face_px]
comp[, faces_large := faces[large == TRUE][, .N, by = component][match(comp$component, component), N]]
comp[is.na(faces_large), faces_large := 0L]
comp[, kept := faces_large > 0]
fl <- faces[large == TRUE]
fl_poly <- st_sfc(lapply(seq_len(nrow(fl)), function(i) st_polygon(list(net[[fl$component[i]]][[fl$ring[i]]]))))
nc_pts <- st_sfc(lapply(seq_len(nrow(fnc)), function(i) st_point(c(fnc$page_x[i], fnc$page_y[i]))))
fl[, covered := lengths(st_intersects(fl_poly, nc_pts)) == 0]
fpos <- suppressWarnings(st_coordinates(st_point_on_surface(fl_poly)))
fl[, `:=`(face = .I, px = round(fpos[, 1]), py = round(fpos[, 2]))]
check("each face judged not covered lies in exactly one large face", nrow(fnc), all(lengths(st_intersects(nc_pts, fl_poly)) == 1))
print(comp[, .(network = component, line_px = round(line_px), outer_px = round(outer_px), faces_large, kept)], class = FALSE)
check("networks of marker lines / kept (with an enclosed area of at least 300 px)", sprintf("%d / %d", nrow(comp), comp[kept == TRUE, .N]), comp[kept == TRUE, .N] > 0)
drop_max <- if (any(!comp$kept)) max(comp[kept == FALSE, line_px]) else 0
check("largest dropped network (px of line) is smaller than the smallest kept one", sprintf("%.0f < %.0f", drop_max, min(comp[kept == TRUE, line_px])),
      drop_max < min(comp[kept == TRUE, line_px]), sprintf("%d networks dropped, %.0f px of line in all", comp[kept == FALSE, .N], sum(comp[kept == FALSE, line_px])))
check("small enclosed areas inside kept networks (filled with their zone)", faces[large == FALSE & component %in% comp[kept == TRUE, component], .N], NULL,
      sprintf("%d more in dropped networks", faces[large == FALSE & !(component %in% comp[kept == TRUE, component]), .N]))
kept_ids <- comp[kept == TRUE, component]
zones_px <- st_sfc(lapply(kept_ids, function(i) {
  g <- st_polygon(list(net[[i]][[1]]))
  out <- fl_poly[fl$component == i & !fl$covered]
  if (length(out) > 0) g <- st_difference(g, st_union(out)[[1]])
  g
}))
zones_px <- st_cast(st_buffer(st_simplify(zones_px, dTolerance = simplify_px), -close_px), "MULTIPOLYGON")
check("one traced zone per kept network, none empty (pixel space)", length(zones_px), length(zones_px) == length(kept_ids) && !any(st_is_empty(zones_px)))

# ---- placement: dots matched to the 2022 points --------------------------------------------------
section("placement: the map's dots matched to 2022 points")
dark <- V < dot_rule$val_max & S < dot_rule$sat_max
blobs <- polys_of(dark, photo_cols, photo_rows)
bl <- data.table(area = as.numeric(st_area(blobs)),
                 w = vapply(blobs, function(p) diff(range(p[[1]][, 1])), 0), h = vapply(blobs, function(p) diff(range(p[[1]][, 2])), 0))
cen <- suppressWarnings(st_coordinates(st_centroid(blobs)))
bl[, `:=`(px = cen[, 1], py = cen[, 2])]
dots <- bl[area >= dot_rule$area_min & area <= dot_rule$area_max & w <= dot_rule$box_max & h <= dot_rule$box_max &
           w / pmax(h, 1) < dot_rule$aspect_max & h / pmax(w, 1) < dot_rule$aspect_max]
check("dot-like blobs (drift against this render on 2026-12-23)", sprintf("%s of %s", fmt(nrow(dots)), fmt(nrow(bl))),
      abs(nrow(dots) / expect$dot_blobs - 1) < drift_tol, sprintf("recorded %s", fmt(expect$dot_blobs)))

# Which population the dots are: Chart III's counts by borough against the archive, the victims and the incidents.
vic <- readRDS("3edited/victims.rds")
pop <- function(dt, y) { n <- dt[year == y, .N, by = boro]; n[match(boro_order, boro), N] }
vy <- merge(vic[, .(incident_key)], inc[, .(incident_key, year, boro)], by = "incident_key")
pops <- data.table(boro = boro_order, chart_2014 = chart3$y2014, archive_2014 = pop(arc, 2014L), victims_2014 = pop(vy, 2014L), incidents_2014 = pop(inc, 2014L),
                   chart_2022 = chart3$y2022, archive_2022 = pop(arc, 2022L), victims_2022 = pop(vy, 2022L), incidents_2022 = pop(inc, 2022L))
print(pops, class = FALSE)
check("Chart III equals the archive's rows by borough, 2014 and 2022", "5 x 2",
      identical(pops$chart_2014, pops$archive_2014) && identical(pops$chart_2022, pops$archive_2022),
      "so the audit counted rows of the archived table (one per victim-offender pair)")
ev <- unique(arc[year == dot_year & !is.na(x_coord_cd) & !is.na(y_coord_cd), .(x = x_coord_cd, y = y_coord_cd)])
ev_c <- unique(inc[year == dot_year, .(x = x_coord_cd, y = y_coord_cd)])
check(sprintf("%d points: archive rows / distinct archive points / distinct collection points", dot_year),
      sprintf("%s / %s / %s", fmt(arc[year == dot_year, .N]), fmt(nrow(ev)), fmt(nrow(ev_c))), NULL,
      sprintf("md5 of the archive points: %s", md5_of(ev)))

match_dots <- function(pts, m0) {
  m <- m0; prev <- ""; it <- 0L
  repeat {
    it <- it + 1L
    r <- icp_radii[min(it, length(icp_radii))]
    q <- apply_map(m, pts$x, pts$y)
    D2 <- outer(dots$px, q[, 1], "-")^2 + outer(dots$py, q[, 2], "-")^2   # dots x points
    nd <- max.col(-D2, ties.method = "first")          # nearest point of each dot
    ni <- max.col(-t(D2), ties.method = "first")       # nearest dot of each point
    dd <- sqrt(D2[cbind(seq_len(nrow(dots)), nd)])
    ok <- dd < r & ni[nd] == seq_len(nrow(dots))
    if (sum(ok) < 10) stop("dot matching: fewer than 10 matches in round ", it)
    key <- paste(which(ok), nd[ok], collapse = ",")
    if (it >= length(icp_radii) && identical(key, prev)) break   # m was fitted to exactly these matches
    if (it >= 40L) stop("dot matching did not settle in 40 rounds")
    prev <- key
    m <- make_map(pts$x[nd[ok]], pts$y[nd[ok]], dots$px[ok], dots$py[ok], if (sum(ok) >= deg_switch_n) fit_degree else 1L)
  }
  mt <- data.table(dot = which(ok), px = dots$px[ok], py = dots$py[ok], x = pts$x[nd[ok]], y = pts$y[nd[ok]])
  m_p2r <- make_map(mt$px, mt$py, mt$x, mt$y, fit_degree)
  q <- apply_map(m_p2r, mt$px, mt$py)
  mt[, err_ft := sqrt((q[, 1] - x)^2 + (q[, 2] - y)^2)]
  list(m_r2p = m, m_p2r = m_p2r, mt = mt, rounds = it)
}
m0 <- make_map(seed$x, seed$y, seed$page_x, seed$page_y, 1L)    # starting fit: affine, from the hand-read points
fa <- match_dots(ev, m0)
fc <- tryCatch(match_dots(ev_c, m0), error = function(e) { cat("comparison matching failed:", conditionMessage(e), "\n"); NULL })
m_r2p <- fa$m_r2p; m_p2r <- fa$m_p2r; mt <- fa$mt
check("dot matching settled (rounds; the last radius repeated until the matches repeat)", fa$rounds, fa$rounds <= 40)
check("dots matched to the archive's 2022 points", nrow(mt), nrow(mt) >= 200,
      sprintf("median fit error %.0f ft, 90th percentile %.0f ft", median(mt$err_ft), quantile(mt$err_ft, 0.9)))
check("comparison: dots matched to the collection's 2022 points", if (is.null(fc)) "failed" else nrow(fc$mt), NULL,
      if (is.null(fc)) "" else sprintf("median fit error %.0f ft; %d rounds", median(fc$mt$err_ft), fc$rounds))
# Held-out check: 5 folds of interleaved 150-px tiles of the photo are left out of the fit in turn; each held-out dot's position under the
# other blocks' fit is compared with the nearest 2022 point (not its partner), and with the same dots shifted 30 px as
# a null. The held-out dots were still chosen by the full matching, so this tests the fit, not the choice of dots.
mt[, block := (floor(px / cv_block_px) + floor(py / cv_block_px)) %% 5 + 1]
cv <- rbindlist(lapply(sort(unique(mt$block)), function(k) {
  mk <- make_map(mt[block != k, px], mt[block != k, py], mt[block != k, x], mt[block != k, y], fit_degree)
  held <- mt[block == k]
  data.table(block = k, near_ft = nearest_ft(apply_map(mk, held$px, held$py), ev),
             null_ft = nearest_ft(apply_map(mk, held$px + null_shift_px, held$py), ev))
}))
cv_ft <- median(cv$near_ft); null_ft <- median(cv$null_ft)
check("held-out dots (5 folds of interleaved 150-px tiles): median distance to the nearest 2022 point, ft", round(cv_ft), cv_ft < null_ft / 3,
      sprintf("90th percentile %.0f ft; null (the same dots shifted %d px east): median %.0f ft", quantile(cv$near_ft, 0.9), null_shift_px, null_ft))
all_ft <- median(nearest_ft(apply_map(m_p2r, dots$px, dots$py), ev))
all_null_ft <- median(nearest_ft(apply_map(m_p2r, dots$px + null_shift_px, dots$py), ev))
check("all dot-like blobs, matched or not: median distance to the nearest 2022 point, ft", round(all_ft), NULL,
      sprintf("shifted %d px east: %.0f ft (a measure that does not depend on which dots were matched)", null_shift_px, all_null_ft))
hull <- st_convex_hull(st_union(st_sfc(lapply(seq_len(nrow(mt)), function(i) st_point(c(mt$px[i], mt$py[i]))))))
out_share <- sum(as.numeric(st_area(st_difference(st_union(zones_px), hull)))) / sum(as.numeric(st_area(st_union(zones_px))))
check("share of traced zone area outside the hull of the matched dots (extrapolated)", sprintf("%.3f", out_share), NULL)
qs <- apply_map(m_p2r, seed$page_x, seed$page_y)
qr <- apply_map(m_r2p, seed$x, seed$y)
seed[, `:=`(err_ft = sqrt((qs[, 1] - x)^2 + (qs[, 2] - y)^2), dx_px = qr[, 1] - page_x, dy_px = qr[, 2] - page_y)]
print(seed[, .(point, precincts, page_x, page_y, n_vert, err_ft = round(err_ft), dx_px = round(dx_px, 1), dy_px = round(dy_px, 1))], class = FALSE)
check("hand-read points under the final fit, ft: median", round(median(seed$err_ft)), NULL,
      sprintf("max %.0f ft; mean offset (fit minus reading) %.1f px across, %.1f px down; each is drawn as read and as placed on the trace check",
              max(seed$err_ft), mean(seed$dx_px), mean(seed$dy_px)))
zv <- st_coordinates(zones_px)[, 1:2]
back <- apply_map(m_r2p, apply_map(m_p2r, zv[, 1], zv[, 2])[, 1], apply_map(m_p2r, zv[, 1], zv[, 2])[, 2])
rt <- sqrt(rowSums((back - zv)^2))
rt_in_hull <- lengths(st_intersects(st_sfc(st_point(zv[which.max(rt), ])), hull)) > 0
check("zone vertices, photo -> feet -> photo round trip, px: max", round(max(rt), 2), max(rt) < 2,
      sprintf("median %.2f px; the largest at (%.0f, %.0f), %s the hull of the matched dots", median(rt), zv[which.max(rt), 1], zv[which.max(rt), 2], ifelse(rt_in_hull, "inside", "outside")))
# The marker's width, measured: twice the area over the outline length of the drawn strokes, at the local scale.
# Holes smaller than an enclosed area (dots printed under the marker, specks) are filled first, and the outline is
# simplified by 1 px, so neither adds outline length; the scale is the areal one (square root of the Jacobian).
rp <- polys_of(red_drawn, photo_cols, photo_rows)
rp <- rp[as.numeric(st_area(rp)) >= speck_px]
len_of <- function(g) sum(as.numeric(st_length(st_cast(st_boundary(g), "MULTILINESTRING"))))
w_px_raw <- 2 * sum(as.numeric(st_area(rp))) / len_of(rp)
rp <- st_sfc(lapply(rp, function(p) st_polygon(p[c(TRUE, vapply(p[-1], function(r) as.numeric(st_area(st_polygon(list(r)))) >= min_face_px, TRUE))])))
w_px <- 2 * sum(as.numeric(st_area(rp))) / len_of(st_simplify(rp, dTolerance = 1))
jac <- function(px, py) { q0 <- apply_map(m_p2r, px, py); qx <- apply_map(m_p2r, px + 1, py); qy <- apply_map(m_p2r, px, py + 1)
  abs((qx[, 1] - q0[, 1]) * (qy[, 2] - q0[, 2]) - (qx[, 2] - q0[, 2]) * (qy[, 1] - q0[, 1])) }
ft_px <- median(sqrt(jac(mt$px, mt$py)))
marker_ft <- w_px * ft_px
check("marker line width: px x ft per px = ft", sprintf("%.1f x %.0f = %.0f", w_px, ft_px, marker_ft), NULL,
      sprintf("before filling small holes and simplifying: %.1f px", w_px_raw))

# ---- zones on the city grid ----------------------------------------------------------------------
section("zones on the city grid")
to_real <- function(g) {
  # The last point is set to the first: on Linux the product can leave them a last digit apart, and sf refuses open rings.
  f <- function(rg) { q <- apply_map(m_p2r, rg[, 1], rg[, 2]); q <- cbind(q[, 1], q[, 2]); q[nrow(q), ] <- q[1, ]; q }
  if (inherits(g, "POLYGON")) st_polygon(lapply(g, f)) else st_multipolygon(lapply(g, function(p) lapply(p, f)))
}
zones_real <- st_sfc(lapply(zones_px, to_real), crs = 2263)
check("zones invalid after the move (repaired by st_make_valid)", sum(!st_is_valid(zones_real)), NULL)
zones_real <- st_make_valid(zones_real)
land <- st_union(boros)
zones_land <- st_sfc(lapply(seq_along(zones_real), function(i) {
  piece <- suppressWarnings(st_collection_extract(st_intersection(zones_real[i], land), "POLYGON"))
  st_cast(st_union(piece), "MULTIPOLYGON")[[1]]
}), crs = 2263)
check("one zone per kept network after clipping to land, none empty", length(zones_land),
      length(zones_land) == length(kept_ids) && all(as.numeric(st_area(zones_land)) > 0))
zones <- st_sf(zone_id = seq_along(zones_land), component = kept_ids, geometry = zones_land)
zones$sqmi_land <- as.numeric(st_area(zones)) / sqft_per_sqmi
zpos <- st_point_on_surface(st_geometry(zones))
zbi <- st_intersects(zpos, boros)
check("each zone's inside point falls in exactly one borough", sum(lengths(zbi) != 1), all(lengths(zbi) == 1))
zones$borough <- toupper(boros$BoroName[vapply(zbi, function(i) i[1], 0L)])
zc <- st_coordinates(zpos)
zones$x <- zc[, 1]; zones$y <- zc[, 2]
zone_union <- st_union(zones)
sqmi_total <- as.numeric(st_area(zone_union)) / sqft_per_sqmi
# The middle of the marker line: half the line is taken off before the land clip, so coastlines are not eroded.
mid_real <- st_buffer(st_union(zones_real), -marker_ft / 2)
sqmi_mid <- sum(as.numeric(st_area(st_intersection(mid_real, land)))) / sqft_per_sqmi
sqmi_mid_all <- as.numeric(st_area(mid_real)) / sqft_per_sqmi
sqmi_out_all <- as.numeric(st_area(st_union(zones_real))) / sqft_per_sqmi
check("traced zones on land, sq mi (union)", round(sqmi_total, 1), NULL,
      sprintf("audit: %.2f sq mi contracted (%+.0f%%). Middle of the marker line: %.1f sq mi on land, %.1f with water; outer edge with water %.1f",
              audit_sqmi, 100 * (sqmi_total / audit_sqmi - 1), sqmi_mid, sqmi_mid_all, sqmi_out_all))
# A zone is one closed network of marker lines, and one network can cross a borough line (upper Manhattan and the
# west Bronx are one), so the area by borough comes from overlaying the union on the borough polygons.
by_boro <- rbindlist(lapply(seq_len(nrow(boros)), function(i) {
  data.table(borough = toupper(boros$BoroName[i]),
             sqmi_zones = sum(as.numeric(st_area(st_intersection(zone_union, st_geometry(boros[i, ]))))) / sqft_per_sqmi,
             sqmi_land = as.numeric(st_area(boros[i, ])) / sqft_per_sqmi)
}))
by_boro[, borough := factor(borough, boro_order)]
setorder(by_boro, borough)
by_boro[, share_of_land := round(sqmi_zones / sqmi_land, 3)]
print(by_boro[, .(borough, sqmi_zones = round(sqmi_zones, 1), sqmi_land = round(sqmi_land, 1), share_of_land)], class = FALSE)
check("zones in every borough (area overlay)", by_boro[sqmi_zones > 0, .N], by_boro[sqmi_zones > 0, .N] == 5)
check("zones are EPSG:2263 and inside the frame", st_crs(zones)$epsg, st_crs(zones)$epsg == 2263 && bbox_in_frame(zones))
# The large enclosed areas, moved onto the grid, with the precinct each falls in.
fq <- apply_map(m_p2r, fl$px, fl$py)
fpi <- st_intersects(st_sfc(lapply(seq_len(nrow(fl)), function(i) st_point(fq[i, ])), crs = 2263), pcts)
fl[, precinct := vapply(fpi, function(i) if (length(i)) pcts$Precinct[i[1]] else NA_integer_, 0L)]
print(fl[, .(face, network = component, area_px = round(area_px), px, py, precinct, covered)], class = FALSE)
share_in <- vapply(sort(lp$precinct), function(p) {
  g <- st_geometry(launch_sf[launch_sf$Precinct == p, ])
  sum(as.numeric(st_area(st_intersection(g, zone_union)))) / sum(as.numeric(st_area(g)))
}, 0)
print(data.table(precinct = sort(lp$precinct), share_in_2022_zones = round(share_in, 2)), class = FALSE)
check("launch precincts that overlap the 2022 zones", sum(share_in > 0), sum(share_in > 0) == n_launch, "the audit reports no coverage removed")

zones_dt <- as.data.table(st_drop_geometry(zones))
# Both record files are written under temporary names and take their own names only once every check has passed.
zones_file <- "3edited/shotspotter_zones_2022.gpkg"
zones_tmp <- "3edited/shotspotter_zones_2022.part.gpkg"
st_write(zones, zones_tmp, layer = "zones", delete_dsn = TRUE, quiet = TRUE)
describe_saved(zones_dt, zones_file, "zone_id", length(kept_ids),
               sprintf("the audit's contracted total, %.2f sq mi; the traced union is %.1f sq mi on land. Rows before: the kept networks (%d of %d)",
                       audit_sqmi, sqmi_total, length(kept_ids), nrow(comp)))
fit_file <- "3edited/shotspotter_map3_fit.rds"
fit_tmp <- "3edited/shotspotter_map3_fit.part.rds"
saveRDS(list(m_p2r = m_p2r, m_r2p = m_r2p, matches = mt, dots = dots, seed = seed, faces = fl, networks = comp, heldout = cv,
             comparison_collection = if (is.null(fc)) NULL else fc[c("mt", "rounds")],
             render_md5 = render_md5, archive_points_md5 = md5_of(ev), photo_cols = range(photo_cols), photo_rows = range(photo_rows),
             settings = list(red_rule = red_rule, close_px = close_px, min_face_px = min_face_px, dot_rule = dot_rule,
                             icp_radii = icp_radii, fit_degree = fit_degree, dot_year = dot_year, deg_switch_n = deg_switch_n,
                             cv_block_px = cv_block_px, null_shift_px = null_shift_px, simplify_px = simplify_px, speck_px = speck_px,
                             drift_tol = drift_tol, expect = expect)), fit_tmp)
describe_saved(mt[, .(dot, px, py, x, y, err_ft, block)], paste(fit_file, "(the matched dots)"), "dot", nrow(dots),
               sprintf("no benchmark available for the matches; held-out dots land a median %.0f ft from the nearest 2022 point", cv_ft))

# ---- table: incidents inside and outside the launch precincts ------------------------------------
section("table: map_shotspotter_launch_counts.csv")
inc[, in_launch := precinct %in% lp$precinct]
tab <- inc[, .(incidents = .N, inside_launch = sum(in_launch & !is.na(precinct)), no_precinct = sum(is.na(precinct))), by = year][order(year)]
tab[, outside_launch := incidents - inside_launch - no_precinct]
tab[, share_inside := round(inside_launch / (inside_launch + outside_launch), 4)]
# The latest year is partial unless its incidents reach 31 December (as in 03_maps.R; NA: no partial year).
latest_year <- max(inc$year)
year_partial <- if (max(inc$occur_date) < as.Date(sprintf("%d-12-31", latest_year))) latest_year else NA_integer_
check("no incident dated after today", format(max(inc$occur_date)), max(inc$occur_date) <= Sys.Date())
check(sprintf("the figures' last year, %d, is complete (incidents dated later)", last_year), latest_year, latest_year > last_year)
check("latest year: partial unless its incidents reach 31 December", sprintf("%d, %s", latest_year,
      if (is.na(year_partial)) "complete" else "partial"), NULL, sprintf("last incident %s", max(inc$occur_date)))
tab[, partial_year := year %in% year_partial]
part_note <- if (is.na(year_partial)) "" else
  sprintf("partial year: %s to %s", min(inc[year == year_partial, occur_date]), max(inc[year == year_partial, occur_date]))
tab[, note := fifelse(partial_year, part_note, "")]
setcolorder(tab, c("year", "partial_year", "incidents", "inside_launch", "outside_launch", "no_precinct", "share_inside", "note"))
print(tab[, !"note"], class = FALSE)
check("table rows sum to the incidents in incidents.rds", sum(tab$incidents), sum(tab$incidents) == nrow(inc))
check("inside + outside + no precinct = incidents, every year", tab[inside_launch + outside_launch + no_precinct != incidents, .N],
      tab[inside_launch + outside_launch + no_precinct != incidents, .N] == 0)
ref <- fread(file.path(tab_dir, "map_incidents_by_year_boro.csv"))
cmp_ref <- merge(tab[, .(year, incidents)], ref[, .(year, citywide)], by = "year")
check("citywide counts equal map_incidents_by_year_boro.csv (03_maps.R), every year", cmp_ref[incidents != citywide, .N],
      nrow(cmp_ref) == nrow(tab) && cmp_ref[incidents != citywide, .N] == 0)
# The same split by the incident's point: how many fall the other way, by year.
pts <- st_as_sf(inc[, .(incident_key, year, in_launch, x_coord_cd, y_coord_cd)], coords = c("x_coord_cd", "y_coord_cd"), crs = 2263)
pts$in_launch_xy <- lengths(st_intersects(pts, st_union(launch_sf))) > 0
n_diff <- sum(pts$in_launch != pts$in_launch_xy)
check("incidents whose point and recorded precinct disagree on 'inside'", n_diff, NULL,
      sprintf("%d recorded inside but point outside; %d the reverse", sum(pts$in_launch & !pts$in_launch_xy), sum(!pts$in_launch & pts$in_launch_xy)))
dis <- as.data.table(st_drop_geometry(pts))[in_launch != in_launch_xy, .N, by = year][order(year)]
cat("disagreements by year:", paste(dis$year, dis$N, sep = " ", collapse = "; "), "\n")
fwrite(tab, file.path(tab_dir, "map_shotspotter_launch_counts.csv"))
describe_saved(tab[, !"note"], "4analysis/Tables/map_shotspotter_launch_counts.csv", "year", uniqueN(inc$year),
               "no benchmark available for counts by launch precinct; the citywide counts equal map_incidents_by_year_boro.csv (checked above)")

# ---- figures -------------------------------------------------------------------------------------
section("figures")
outl <- rbind(st_sf(layer = "zones", geometry = st_geometry(zones)),       # zones first, so the launch outline is drawn over them
              st_sf(layer = "launch", geometry = st_geometry(launch_sf)))
outl$layer <- factor(outl$layer, c("launch", "zones"))
lab_outl <- c(launch = "The 14 precincts where ShotSpotter launched in 2015 (audit list)",
              zones = "ShotSpotter coverage zones as of 2022, traced from the audit's Map III (approximate)")
outline_layers <- function(lw_launch, lw_zone) list(
  geom_sf(data = outl, aes(colour = layer, linetype = layer, linewidth = layer), fill = NA),
  scale_colour_manual(NULL, values = c(launch = col_launch, zones = col_zone), labels = lab_outl),
  scale_linetype_manual(NULL, values = c(launch = "solid", zones = "22"), labels = lab_outl),
  scale_linewidth_manual(NULL, values = c(launch = lw_launch, zones = lw_zone), labels = lab_outl)
)
map_coord <- coord_sf(crs = 2263, datum = NA, xlim = frame_x, ylim = frame_y, expand = FALSE)
map_theme <- theme_void(base_size = 11) +
  theme(plot.background = element_rect(fill = "white", colour = NA),
        plot.title = element_text(face = "bold", size = rel(1.3)),
        plot.caption = element_text(hjust = 0, size = rel(0.75), colour = "grey30"),
        plot.margin = margin(10, 10, 10, 10),
        strip.text = element_text(face = "bold", size = rel(1.1), margin = margin(4, 0, 4, 0)),
        panel.spacing = unit(6, "pt"),
        legend.position = "bottom", legend.direction = "vertical", legend.key.width = unit(2.2, "lines"),
        legend.text = element_text(size = rel(0.9)))
src_zones <- paste("The 2022 zones come from the audit's Map III (report p. 19), a photo of a printed map on which the zones appear to be drawn by hand in red; traced by colour.",
                   sprintf("The map is placed by matching %d of its dots (the audit's 2022 confirmed shootings, which are rows of NYPD's archived table) to that table's 2022 points;", nrow(mt)),
                   sprintf("dots held out of the fit land a median %.0f ft from the nearest 2022 point, against %.0f ft for the same dots moved about %.0f ft east.", round(cv_ft, -1), round(null_ft, -1), round(null_shift_px * ft_px, -2)),
                   sprintf("Each zone runs to the outer edge of the marker line, about %.0f ft wide, so zone edges are approximate to a block or two. Clipped to land.", round(marker_ft, -1)))
src_zones_map <- strwrap(paste("Green dashed:", src_zones), 250)
src_zones <- strwrap(src_zones, 250)
year_counts <- tab[year >= first_year & year <= last_year, .(year, incidents)]
panel_lab <- function(ys, launch_note) setNames(sprintf("%d: %s incidents%s", ys, fmt(year_counts[match(ys, year), incidents]),
                                                        ifelse(ys == 2015L, launch_note, "")), ys)
dots_drawn_by_panel <- function(p, i) {   # panels are in the order of the sorted facet values
  ld <- layer_data(p, i)
  ld <- ld[!is.na(ld$x) & !is.na(ld$y), ]
  as.integer(table(factor(ld$PANEL, levels = seq_along(levels(ld$PANEL)))))
}
caption_all <- paste(paste("Source:", src_incidents), src_bounds, src_launch, paste(src_zones_map, collapse = "\n"),
                     sprintf("ShotSpotter went live in the Bronx on %s, and Brooklyn was to follow the next week (mayor's press release; AP). %s", launch_day, unit_dot), sep = "\n")

sm_main <- inc_fig[year %in% main_years, .(panel = year, x_coord_cd, y_coord_cd)]
p_main <- ggplot() +
  geom_sf(data = pcts, fill = NA, colour = col_pct, linewidth = 0.1) +
  geom_sf(data = boros, fill = NA, colour = col_boro, linewidth = 0.35) +
  geom_point(data = sm_main, aes(x_coord_cd, y_coord_cd), colour = col_dot, alpha = dot_alpha, size = 0.9, stroke = 0) +
  outline_layers(0.55, 0.35) +
  facet_wrap(~panel, ncol = 3, labeller = as_labeller(panel_lab(main_years, sprintf(" (launch %s)", launch_day)))) +
  map_coord + map_theme +
  labs(title = "Shooting incidents in New York City in five years, with the precincts where ShotSpotter launched in 2015",
       subtitle = sprintf("Each panel: that year's incidents only, one dot per incident at %d%% opacity. Panel title: year and number of incidents.", round(100 * dot_alpha)),
       caption = caption_all)
f_main <- file.path(fig_dir, "map_shotspotter_main.png")
ggsave(f_main, p_main, width = 15, height = 13, dpi = 200, type = "cairo")
d_main <- dots_drawn_by_panel(p_main, 3)
check("main figure: 5 panels", length(d_main), length(d_main) == 5)
check("main figure: dots drawn in each panel equal that year's incidents", paste(d_main, collapse = " "),
      identical(d_main, year_counts[match(sort(main_years), year), incidents]))

sm_all <- inc_fig[, .(panel = year, x_coord_cd, y_coord_cd)]
years <- first_year:last_year
p_all <- ggplot() +
  geom_sf(data = pcts, fill = NA, colour = col_pct, linewidth = 0.08) +
  geom_sf(data = boros, fill = NA, colour = col_boro, linewidth = 0.3) +
  geom_point(data = sm_all, aes(x_coord_cd, y_coord_cd), colour = col_dot, alpha = dot_alpha, size = 0.7, stroke = 0) +
  outline_layers(0.4, 0.25) +
  facet_wrap(~panel, ncol = 5, labeller = as_labeller(panel_lab(years, " (launch)"))) +
  map_coord + map_theme +
  labs(title = sprintf("Shooting incidents in New York City by year, %d-%d, with the precincts where ShotSpotter launched in 2015", first_year, last_year),
       subtitle = sprintf("Each panel: that year's incidents only, one dot per incident at %d%% opacity. Panel title: year and number of incidents.", round(100 * dot_alpha)),
       caption = caption_all)
f_all <- file.path(fig_dir, "map_shotspotter_zones_by_year.png")
ggsave(f_all, p_all, width = 15, height = 15.5, dpi = 200, type = "cairo")
d_all <- dots_drawn_by_panel(p_all, 3)
check("by-year figure: 20 panels", length(d_all), length(d_all) == 20)
check("by-year figure: dots drawn in each panel equal that year's incidents", sum(d_all), identical(d_all, year_counts[match(years, year), incidents]))
check("by-year figure: all dots equal the incidents dated 2006-2025", sum(d_all), sum(d_all) == n_ref)

# Trace check: left, the photo with the traced zones (green), the face judged a gap (dark), the precinct lines moved
# from feet onto the photo (pink), and each hand-read point as read (orange) and as the fit places it (blue);
# right, the zones on the city grid with the launch precincts.
sub <- aperm(bm[1:3, photo_cols, photo_rows], c(3, 2, 1))
photo <- as.raster(array(as.integer(sub) / 255, dim = dim(sub)))
flip <- function(g) {   # pixel space drawn with y pointing up: y -> -y
  f <- function(rg) cbind(rg[, 1], -rg[, 2])
  if (inherits(g, "POLYGON")) st_polygon(lapply(g, f)) else st_multipolygon(lapply(g, function(p) lapply(p, f)))
}
zpx <- st_sfc(lapply(zones_px, flip))
gap_faces <- st_sfc(lapply(fl_poly[!fl$covered], flip))
pl <- as.data.table(st_coordinates(st_cast(st_boundary(pcts), "MULTILINESTRING")))
pl[, grp := do.call(paste, .SD), .SDcols = grep("^L", names(pl), value = TRUE)]
qp <- apply_map(m_r2p, pl$X, pl$Y)
pl[, `:=`(px = qp[, 1], py = -qp[, 2])]
pl[px < min(photo_cols) | px > max(photo_cols) | -py < min(photo_rows) | -py > max(photo_rows), `:=`(px = NA, py = NA)]   # break the lines at the edge
sd_pts <- seed[, .(point, rx = page_x, ry = -page_y, fx = qr[, 1], fy = -qr[, 2])]
p_left <- ggplot() +
  annotation_raster(photo, xmin = min(photo_cols) - 0.5, xmax = max(photo_cols) + 0.5, ymin = -max(photo_rows) - 0.5, ymax = -min(photo_rows) + 0.5) +
  geom_path(data = pl, aes(px, py, group = grp), colour = "#CC79A7", linewidth = 0.25, na.rm = TRUE) +
  geom_sf(data = zpx, fill = NA, colour = col_zone, linewidth = 0.5) +
  geom_sf(data = gap_faces, fill = alpha("black", 0.45), colour = NA) +
  geom_segment(data = sd_pts, aes(x = rx, y = ry, xend = fx, yend = fy), colour = "black", linewidth = 0.3) +
  geom_point(data = sd_pts, aes(rx, ry), colour = col_seed, size = 1.6) +
  geom_point(data = sd_pts, aes(fx, fy), colour = col_launch, size = 1.6) +
  geom_text(data = sd_pts, aes(rx, ry, label = point), colour = "black", size = 2.3, nudge_y = 9) +
  coord_sf(xlim = range(photo_cols), ylim = -rev(range(photo_rows)), expand = FALSE, datum = NA) +
  theme_void(base_size = 11) +
  labs(title = "The audit's Map III (photo) with the trace",
       subtitle = paste("Green: traced zones. Dark fill: an enclosed area judged a gap between outlines.",
                        "Pink: the 2026 precinct lines, moved onto the photo by the fit.",
                        "Orange: hand-read points as read; blue: where the fit puts them.", sep = "\n"))
p_right <- ggplot() +
  geom_sf(data = pcts, fill = NA, colour = col_pct, linewidth = 0.15) +
  geom_sf(data = zones, fill = alpha(col_zone, 0.35), colour = col_zone, linewidth = 0.3) +
  geom_sf(data = launch_sf, fill = NA, colour = col_launch, linewidth = 0.5) +
  geom_sf(data = boros, fill = NA, colour = col_boro, linewidth = 0.4) +
  map_coord + theme_void(base_size = 11) +
  labs(title = "The traced zones on the city grid (EPSG:2263)",
       subtitle = sprintf("Green: %.1f sq mi on land (the audit's contracted total is %.2f sq mi).\nBlue: the 14 launch precincts.", sqmi_total, audit_sqmi))
p_check <- (p_left | p_right) +
  plot_annotation(title = "Checking the trace of the 2022 ShotSpotter coverage zones",
                  caption = paste("Source: NYC Comptroller, audit FP23-074A (June 2024), Map III, report p. 19 (PDF p. 24), rendered at 220 dpi; precincts nypp_26d, boroughs nybb_26d (DCP).",
                                  paste(src_zones, collapse = "\n"),
                                  sprintf("Unit: one outline per traced network of marker lines (%d); photo pixels on the left, feet (EPSG:2263) on the right.", nrow(zones)), sep = "\n"),
                  theme = theme(plot.title = element_text(face = "bold", size = 15), plot.caption = element_text(hjust = 0, size = 8, colour = "grey30"),
                                plot.background = element_rect(fill = "white", colour = NA))) &
  theme(plot.background = element_rect(fill = "white", colour = NA))
f_check <- file.path(fig_dir, "map_shotspotter_trace_check.png")
ggsave(f_check, p_check, width = 18, height = 9.5, dpi = 200, type = "cairo")
check("trace check: zones drawn on each side equal the zones saved", paste(nrow(layer_data(p_left, 3)), nrow(layer_data(p_right, 2))),   # left: layer 1 is the photo
      nrow(layer_data(p_left, 3)) == nrow(zones) && nrow(layer_data(p_right, 2)) == nrow(zones))

# ---- outputs -------------------------------------------------------------------------------------
section("outputs")
outs <- c(f_main, f_all, f_check, file.path(tab_dir, "map_shotspotter_launch_counts.csv"), zones_tmp, fit_tmp)
for (f in outs) check(sprintf("written by this run, not empty: %s", basename(f)), sprintf("%.0f KB", file.size(f) / 1024),
                      file.exists(f) && file.size(f) > 0 && file.mtime(f) >= run_start - 1)

section("manifest")
print(manifest[, .(file, retrieved, bytes, rows)], class = FALSE)

section("result")
res <- rbindlist(checks)
fails <- res[pass == FALSE]
cat(sprintf("%d checks with a rule: %d pass, %d fail\n", sum(!is.na(res$pass)), sum(res$pass, na.rm = TRUE), nrow(fails)))
if (nrow(fails) > 0) {
  print(fails[, .(check, value, note)], class = FALSE)
  stop("checks failed; the zones and the fit are left under their temporary names")
}
for (k in list(c(zones_tmp, zones_file), c(fit_tmp, fit_file))) {
  if (file.exists(k[2])) file.remove(k[2])
  stopifnot(file.rename(k[1], k[2]))
}
cat("written:", zones_file, fit_file, "\n")
cat("all checks pass\n")
