# 01_download.R
#
# Downloads the sources of the first steps of the build: the four NYPD shooting tables from NYC Open Data,
# the borough and police precinct files of the NYC Department of City Planning (DCP), its LION street
# centreline file, and two count queries to the portal that 05_murders_911_download.R and
# 06_murders_911_build.R compare their downloads with. The only script that reads the network for these
# files. Later scripts fetch their own sources (stations, NYCHA, the 911 calls and murders, the audit).
#
# Reads:   NYC Open Data (data.cityofnewyork.us), the SODA resource endpoint of each table
#          DCP (s-media.nyc.gov), the zipped boundary files and LION
# Writes:  1data/nypd_shootings/<name>_<id>.csv     one file per table, as served, never edited
#          1data/nypd_shootings/manifest.csv        id, title, rows, portal update date, download time
#          1data/precinct_boundaries/nybb_26d/      borough polygons, DCP vintage 26D
#          1data/precinct_boundaries/nypp_26d/      police precinct polygons, DCP vintage 26D
#          1data/precinct_boundaries/nypp_25a/      the same, vintage 25A (13_precincts_25a_26d.R compares the two)
#          1data/precinct_boundaries/nypp_14d/      the same, vintage 14D, late 2014 (a check in 11_maps_shotspotter.R)
#          1data/precinct_boundaries/manifest.csv   url, retrieval time, zip bytes and md5, fingerprint of the files
#          1data/street_centerline/nyclion_26d/     LION 26D, DCP's street centreline file
#          1data/street_centerline/manifest.csv     url, retrieval time, zip bytes and md5, segments
#          1data/source_queries/<id>_<name>.json    count queries to the portal, as served (raw, never edited)
#          1data/source_queries/manifest.csv        file, dataset id, query, URL, retrieval time, portal update date
#
# The DCP files are static: each name is one release, so a download must equal the copy the scripts were
# written against (downloaded 2026-12-10). Each is checked by its fingerprint, the md5 of its files' md5s;
# a file DCP re-posted under the same name fails, and the build stops.
#
# A rerun skips a table whose file exists, and checks the file against the md5 its manifest row records; a file
# that differs stops the run. (A manifest row written before the md5 column, added 2026-12-29, gains the md5 of
# the file as it is.) To refresh, delete the files of ALL three collection tables (incidents, victims,
# offenders) together, so they stay one vintage; 02_build.R checks that they are.
# A refresh replaces the earlier vintage, which the portal does not serve again.
# No request carries personal information: no app token, no user name.
# Run from the repo root:  Rscript 2scripts/01_download.R > 3logs/01_download.log 2>&1
# (2scripts/00_run_all.R runs every script of the build in order.)

library(jsonlite)
library(data.table)

# Midblock: run from the repo root; the build makes its own folders, which git ignores.
stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
dir.create("1data", showWarnings = FALSE)
out_dir <- "1data/nypd_shootings"
dir.create(out_dir, showWarnings = FALSE)
portal <- "https://data.cityofnewyork.us"

# Checks of the downloads (Midblock). pass = NULL: reported, no rule. The script stops at the end if any failed.
checks <- list()
check <- function(name, value, pass = NULL, note = "") {
  pass <- if (is.null(pass)) NA else length(pass) == 1 && isTRUE(pass)
  value <- if (length(value) == 1) as.character(value) else "(not one value)"
  checks[[length(checks) + 1]] <<- data.table(check = name, value = value, pass = pass, note = paste(note, collapse = " "))
  cat(sprintf("%-66s %-34s %s %s\n", name, value, ifelse(is.na(pass), "", ifelse(pass, "PASS", "FAIL")), paste(note, collapse = " ")))
}
section <- function(x) cat("\n==== ", x, " ", strrep("=", max(0, 90 - nchar(x))), "\n", sep = "")
md5 <- function(path) unname(tools::md5sum(path))
# One hash for a folder of files (md5 of its files' md5s), so two copies can be compared.
# The recorded fingerprints below were made on Windows. So that they hold on any system and in any locale, the
# files are put in an order that ignores the locale (case folded, as Windows sorted these names), and the list
# is written with Windows line ends.
fingerprint <- function(dir) {
  f <- list.files(dir, recursive = TRUE, full.names = TRUE)
  f <- f[order(tolower(f), f, method = "radix")]
  tmp <- tempfile()
  on.exit(unlink(tmp))
  con <- file(tmp, "wb")
  writeLines(paste(basename(f), tools::md5sum(f)), con, sep = "\r\n")
  close(con)
  unname(tools::md5sum(tmp))
}
now <- function() format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z")

# ---- Shooting tables -------------------------------------------------------------------------------
section("NYPD shooting tables (NYC Open Data)")
tables <- c(
  incidents = "5ucz-vwe8", # Shootings (2006-Present): one row per incident
  victims   = "pztn-9bne", # Shooting Victims (2006-Present): one row per victim
  offenders = "gdk4-mbsv", # Shooting Offenders (2006-Present): one row per recorded offender
  archive   = "833y-fsy8"  # ARCHIVED_NYPD Shooting Incident Data (Historic): frozen at 2024-12-31
)

manifest_path <- file.path(out_dir, "manifest.csv")
manifest <- if (file.exists(manifest_path)) fread(manifest_path, colClasses = "character") else NULL

# A file without a manifest row has lost its download date; refuse to go on rather than skip it.
have <- names(tables)[file.exists(file.path(out_dir, sprintf("%s_%s.csv", names(tables), tables)))]
orphan <- setdiff(have, manifest$name)
if (length(orphan) > 0) stop("raw file without a manifest row (delete the file and rerun): ", paste(orphan, collapse = ", "))

if (!is.null(manifest) && !"md5" %in% names(manifest)) manifest[, md5 := NA_character_]
for (name in names(tables)) {
  id <- tables[[name]]
  path <- file.path(out_dir, sprintf("%s_%s.csv", name, id))
  if (file.exists(path)) {
    i <- which(manifest$name == name)
    if (is.na(manifest$md5[i]) || !nzchar(manifest$md5[i])) {
      set(manifest, i = i, j = "md5", value = md5(path))
      fwrite(manifest, manifest_path)
      cat(sprintf("%-10s %s: file exists, skipped; its md5 recorded now (the manifest row had none)\n", name, id))
    } else {
      cat(sprintf("%-10s %s: file exists, skipped\n", name, id))
    }
    next
  }

  meta <- fromJSON(sprintf("%s/api/views/%s.json", portal, id))
  portal_rows <- as.integer(fromJSON(sprintf("%s/resource/%s.json?$select=count(*)", portal, id))[[1]])

  # :id is the portal's own row id; ordering by it makes one request return every row once.
  url <- sprintf("%s/resource/%s.csv?$limit=%d&$order=:id", portal, id, portal_rows + 1000L)
  tmp <- paste0(path, ".part")
  if (download.file(URLencode(url), tmp, mode = "wb", quiet = TRUE) != 0) stop(name, ": download failed: ", url)

  got <- nrow(fread(tmp, colClasses = "character", showProgress = FALSE))
  if (got != portal_rows) {
    file.remove(tmp)
    stop(sprintf("%s: downloaded %d rows, the portal counts %d", name, got, portal_rows))
  }
  file.rename(tmp, path)

  new <- data.table(
    name = name, id = id, title = meta$name, rows = as.character(got),
    portal_rows_updated = format(as.POSIXct(meta$rowsUpdatedAt, origin = "1970-01-01", tz = "UTC"), "%Y-%m-%d"),
    downloaded = format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"),
    file = basename(path), md5 = md5(path)
  )
  # The manifest is written with each file, so a later failure cannot leave a file without its row.
  manifest <- rbind(manifest[!name %in% new$name], new, fill = TRUE)
  manifest <- manifest[order(match(name, names(tables)))]
  fwrite(manifest, manifest_path)
  cat(sprintf("%-10s %s: %s rows, portal rows updated %s\n", name, id, format(got, big.mark = ","), new$portal_rows_updated))
}

for (name in names(tables)) {
  path <- file.path(out_dir, sprintf("%s_%s.csv", name, tables[[name]]))
  check(sprintf("%s: md5 equals its manifest row", name), md5(path), identical(manifest$md5[manifest$name == name], md5(path)),
        if (identical(manifest$md5[manifest$name == name], md5(path))) "" else
          sprintf("the raw file changed; to fetch it again, delete the three collection tables and their rows, then rerun"))
}

# ---- Boundary files of the Department of City Planning (DCP) ---------------------------------------
# Borough polygons (02_build.R) and the current precinct polygons (the maps). Vintage 26D. Midblock adds
# 25A, the 2025 release (13_precincts_25a_26d.R), and 14D, late 2014 (11_maps_shotspotter.R checks the
# launch precincts against it), at the addresses DCP gives for its archived releases.
dcp <- "https://s-media.nyc.gov/agencies/dcp/assets/files/zip/data-tools/bytes"
boundaries <- c(
  nybb_26d = paste0(dcp, "/borough-boundaries/nybb_26d.zip"),
  nypp_26d = paste0(dcp, "/police-precincts/nypp_26d.zip"),
  nypp_25a = paste0(dcp, "/police-precincts/nypp_25a.zip"),
  nypp_14d = paste0(dcp, "/police-precincts/nypp_14d.zip")
)
# Fingerprints of the files as downloaded on 2026-12-10, the copies the scripts were written against.
boundary_fingerprint <- c(
  nybb_26d = "096d40f64d093d41627c4613db5bdf3b",
  nypp_26d = "206d140b21331f1f4b5e75f5cd4cd1e3",
  nypp_25a = "906fcc5ac4986ee98371bd30657a5b4b",
  nypp_14d = "28734c3e25af19c8cdae7d20456864a6"
)
stopifnot(identical(names(boundaries), names(boundary_fingerprint)))
b_dir <- "1data/precinct_boundaries"
dir.create(b_dir, showWarnings = FALSE)
b_manifest_path <- file.path(b_dir, "manifest.csv")
b_manifest <- if (file.exists(b_manifest_path)) fread(b_manifest_path, colClasses = "character") else NULL
section("DCP boundary files")
for (name in names(boundaries)) {
  dest <- file.path(b_dir, name)
  if (length(list.files(dest, pattern = "\\.shp$", recursive = TRUE)) == 1) {
    cat(sprintf("%-10s boundary file exists, skipped\n", name))
    next
  }
  zip <- file.path(b_dir, paste0(name, ".zip"))
  if (download.file(boundaries[[name]], zip, mode = "wb", quiet = TRUE) != 0) stop(name, ": download failed: ", boundaries[[name]])
  got <- suppressWarnings(unzip(zip, exdir = dest))
  if (length(got) == 0) stop(name, ": the download is not a zip file (DCP may have moved it): ", boundaries[[name]])
  row <- data.table(file = name, url = boundaries[[name]], retrieved = now(), zip_bytes = as.character(file.size(zip)),
                    zip_md5 = md5(zip), fingerprint = fingerprint(dest))
  file.remove(zip)
  b_manifest <- rbind(b_manifest[b_manifest$file != name], row, fill = TRUE)
  fwrite(b_manifest, b_manifest_path)
  cat(sprintf("%-10s downloaded from %s on %s\n", name, boundaries[[name]], format(Sys.Date())))
}
for (name in names(boundaries)) {
  dest <- file.path(b_dir, name)
  check(sprintf("%s: one shapefile", name), length(list.files(dest, pattern = "\\.shp$", recursive = TRUE)),
        length(list.files(dest, pattern = "\\.shp$", recursive = TRUE)) == 1)
  check(sprintf("%s: fingerprint equals the copy of 2026-12-10", name), fingerprint(dest), fingerprint(dest) == boundary_fingerprint[[name]],
        if (fingerprint(dest) == boundary_fingerprint[[name]]) "" else sprintf("to fetch again, delete %s and its manifest row, then rerun", dest))
  check(sprintf("%s: one manifest row", name), sum(b_manifest$file == name), sum(b_manifest$file == name) == 1)
}

# ---- Street centerline file (LION 26D) ------------------------------------------------------------
# LION 26D: the download and its checks.
section("Street centerline file (LION 26D)")
street_dir <- "1data/street_centerline"
lion_url <- "https://s-media.nyc.gov/agencies/dcp/assets/files/zip/data-tools/bytes/lion/nyclion_26d.zip"
lion_dir <- file.path(street_dir, "nyclion_26d")
lion_manifest <- file.path(street_dir, "manifest.csv")
# Segments in LION 26D as downloaded (about 244,000). A truncated geodatabase or a file DCP re-posted
# under the same name fails this and the fingerprint.
lion_expected <- c(all = 244164L)
lion_fingerprint <- "dd3387b69aa4e2833ca12c756b06ce96" # gdb_fingerprint() of LION 26D as downloaded

find_gdb <- function() list.files(lion_dir, pattern = "\\.gdb$", recursive = TRUE, include.dirs = TRUE, full.names = TRUE)

# One hash for the whole geodatabase (md5 of its files' md5s), so two copies can be compared: the same
# function as the boundary files' fingerprint above.
gdb_fingerprint <- function(gdb) fingerprint(gdb)

lion_layer_count <- function(gdb) {
  layers <- sf::st_layers(gdb)
  layers$features[layers$name == "lion"]
}

# Downloads and unzips into a temporary folder and checks the copy there: the zip's listing against the files
# unzipped, the segment count and the fingerprint. Only a copy that passes is copied into
# 1data/street_centerline/, and only then does the manifest gain a row (earlier rows are kept). A LION folder
# without a geodatabase stops the run: it is left for a person to remove, never overwritten.
fetch_lion <- function() {
  if (length(find_gdb()) == 0) {
    if (dir.exists(lion_dir)) stop(lion_dir, " exists but holds no geodatabase: remove it by hand, then rerun")
    tmp <- tempfile("lion_")
    dir.create(tmp)
    on.exit(unlink(tmp, recursive = TRUE), add = TRUE)
    zip <- file.path(tmp, "nyclion_26d.zip")
    old <- options(timeout = max(900, getOption("timeout")))
    on.exit(options(old), add = TRUE)
    if (download.file(lion_url, zip, mode = "wb", quiet = TRUE) != 0) stop("LION download failed: ", lion_url)
    listing <- unzip(zip, list = TRUE) # an HTML error page or a truncated zip stops here
    files_in_zip <- listing$Name[!grepl("/$", listing$Name)]
    if (!any(grepl("\\.gdb/", files_in_zip))) stop("the LION zip holds no file geodatabase")
    staged <- file.path(tmp, "nyclion_26d")
    unzip(zip, exdir = staged)
    n_got <- length(list.files(staged, recursive = TRUE, all.files = TRUE))
    if (n_got != length(files_in_zip)) stop("LION unzip incomplete: ", n_got, " of ", length(files_in_zip), " files")
    staged_gdb <- list.files(staged, pattern = "\\.gdb$", recursive = TRUE, include.dirs = TRUE, full.names = TRUE)
    if (length(staged_gdb) != 1) stop("expected one geodatabase in the LION zip")
    n_seg <- lion_layer_count(staged_gdb)
    if (length(n_seg) != 1 || n_seg != lion_expected[["all"]]) stop("downloaded LION has ", n_seg, " segments, not ", lion_expected[["all"]])
    if (gdb_fingerprint(staged_gdb) != lion_fingerprint) stop("downloaded LION differs from the 26D file this script was written against")
    dir.create(street_dir, recursive = TRUE, showWarnings = FALSE)
    if (!file.copy(staged, street_dir, recursive = TRUE)) stop("could not copy LION into ", street_dir)
    n_copied <- length(list.files(lion_dir, recursive = TRUE, all.files = TRUE))
    if (n_copied != length(files_in_zip)) stop("LION copy incomplete: ", n_copied, " of ", length(files_in_zip), " files in ", lion_dir)
    fwrite(data.table(
      file = "nyclion_26d", url = lion_url, retrieved = now(),
      zip_bytes = file.size(zip), zip_md5 = unname(tools::md5sum(zip)), segments = n_seg
    ), lion_manifest, append = file.exists(lion_manifest))
    cat("downloaded", lion_url, "\n")
  }
  gdb <- find_gdb()
  stopifnot("expected exactly one geodatabase in the LION folder" = length(gdb) == 1)
  gdb
}

gdb <- fetch_lion()
n_lion <- lion_layer_count(gdb)
lion_fp <- gdb_fingerprint(gdb)
check("LION: geodatabase fingerprint equals the copy of 2026-12-10", lion_fp, lion_fp == lion_fingerprint)
check("LION: segments in the lion layer", n_lion, length(n_lion) == 1 && n_lion == lion_expected[["all"]])
n_lion_rows <- if (file.exists(lion_manifest)) nrow(fread(lion_manifest)) else 0L
check("LION: manifest rows", n_lion_rows, n_lion_rows >= 1)

# ---- Count queries to the portal --------------------------------------------------------------------------
# The two count queries that later scripts compare their downloads with. The murder summary of each complaint table
# (05_murders_911_download.R) and the rows by shot-related radio code of each 911 table
# (05_murders_911_download.R, 06_murders_911_build.R). They are the portal's own counts, not an outside source.
# Radio codes queried: every code in 10S0-10S9, 24S0-24S9 and 34S0-34S9, by equality, because LIKE and range
# filters time out on the historic 911 table (54.9 million rows).
section("Count queries to the portal (1data/source_queries/)")
q_dir <- "1data/source_queries"
dir.create(q_dir, showWarnings = FALSE)
# The slowest query (over 54.9 million rows) can take minutes.
old_opt <- options(timeout = 1800, HTTPUserAgent = sprintf("R (%s)", getRversion()))
q_manifest_path <- file.path(q_dir, "manifest.csv")
q_manifest <- if (file.exists(q_manifest_path)) fread(q_manifest_path, colClasses = "character") else NULL

# A file without a manifest row has lost its query and retrieval time; refuse to go on.
orphan <- setdiff(list.files(q_dir, pattern = "\\.json$"), q_manifest$file)
if (length(orphan) > 0) stop("saved response without a manifest row (delete it and rerun): ", paste(orphan, collapse = ", "))

portal_updated <- function(id) {
  m <- fromJSON(sprintf("%s/api/views/%s.json", portal, id))
  format(as.POSIXct(m$rowsUpdatedAt, origin = "1970-01-01", tz = "UTC"), "%Y-%m-%d")
}
# A SoQL $query, saved once; a rerun reads the saved answer and sends no request.
fetch_query <- function(id, name, query) {
  f <- sprintf("%s_%s.json", id, name)
  path <- file.path(q_dir, f)
  if (file.exists(path)) {
    saved <- q_manifest$query[q_manifest$file == f]
    if (length(saved) != 1 || !identical(saved, query)) stop(f, ": the saved response does not answer this query; delete it and rerun")
  } else {
    url <- sprintf("%s/resource/%s.json?$query=%s", portal, id, URLencode(query, reserved = TRUE, repeated = TRUE))
    tmp <- paste0(path, ".part")
    t0 <- Sys.time()
    # A dropped connection on a long query is common; try three times.
    for (attempt in 1:3) {
      ok <- tryCatch({
        download.file(url, tmp, mode = "wb", quiet = TRUE)
        TRUE
      }, error = function(e) {
        message(sprintf("%s: attempt %d failed: %s", f, attempt, conditionMessage(e)))
        FALSE
      })
      if (ok) break
      Sys.sleep(30)
    }
    if (!ok) stop(f, ": the request failed three times")
    secs <- round(as.numeric(difftime(Sys.time(), t0, units = "secs")))
    res <- fromJSON(tmp, simplifyVector = FALSE)
    # A SoQL answer is an unnamed array; an error is an object.
    if (!is.null(names(res))) {
      file.remove(tmp)
      stop(sprintf("%s: the portal did not return an answer: %s", f, paste(unlist(res[c("message", "errorCode")]), collapse = " ")))
    }
    upd <- portal_updated(id) # fetched before the move, so a failure here cannot leave an answer without its row
    if (!file.rename(tmp, path)) stop(f, ": could not move the response into place")
    q_manifest <<- rbind(q_manifest[q_manifest$file != f], data.table(
      file = f, id = id, name = name, query = query, url = url,
      retrieved = now(), seconds = as.character(secs), portal_rows_updated = upd
    ), fill = TRUE)
    fwrite(q_manifest, q_manifest_path) # written with each file, so a failure cannot orphan one
    cat(sprintf("fetched %-50s %5d s\n", f, secs))
  }
  as.data.table(fromJSON(path))
}
in_list <- function(x) paste0("'", x, "'", collapse = ", ")

murder_where <- "ky_cd = 101"
for (id in c(historic = "qgea-i56i", current = "5uac-w243")) {
  summ <- fetch_query(id, "murder_summary", paste(
    "SELECT count(*) AS n_rows, min(rpt_dt) AS first_report, max(rpt_dt) AS last_report,",
    "min(cmplnt_fr_dt) AS first_occur, max(cmplnt_fr_dt) AS last_occur,",
    "count(addr_pct_cd) AS with_precinct, count(cmplnt_fr_tm) AS with_time WHERE", murder_where
  ))
  check(sprintf("%s: murder summary, rows", id), summ$n_rows, nrow(summ) == 1 && isTRUE(as.numeric(summ$n_rows) > 0))
}
candidates <- c(paste0("10S", 0:9), paste0("24S", 0:9), paste0("34S", 0:9))
for (id in c(historic = "d6zx-ckhd", year_to_date = "n2zq-pubd")) {
  codes <- fetch_query(id, "shot_codes", paste(
    "SELECT radio_code, typ_desc, count(*) AS n WHERE radio_code IN (", in_list(candidates), ")",
    "GROUP BY radio_code, typ_desc ORDER BY radio_code"
  ))
  check(sprintf("%s: rows by shot-related radio code", id), sprintf("%d codes, %s rows", nrow(codes), format(sum(as.numeric(codes$n)), big.mark = ",")),
        nrow(codes) > 0 && all(codes$radio_code %in% candidates) && !anyDuplicated(codes$radio_code) && !anyNA(codes$typ_desc))
}
options(old_opt)
q_hours <- as.numeric(diff(range(as.POSIXct(substr(q_manifest$retrieved, 1, 19), format = "%Y-%m-%d %H:%M:%S"))), units = "hours")
check("source queries: retrieved within 24 hours of each other (one vintage)", sprintf("%.1f h", q_hours), !is.na(q_hours) && q_hours <= 24,
      if (!is.na(q_hours) && q_hours <= 24) "" else "to fetch them again, delete every file in 1data/source_queries/ (its manifest included), then rerun")
check("source queries: every saved answer has a manifest row", nrow(q_manifest),
      setequal(list.files(q_dir, pattern = "\\.json$"), q_manifest$file))

section("manifests")
for (p in c(manifest_path, b_manifest_path, lion_manifest, q_manifest_path)) {
  cat("\n", p, "\n", sep = "")
  if (file.exists(p)) print(fread(p, colClasses = "character")) else cat("(missing)\n")
}

section("result")
res <- rbindlist(checks)
cat(sprintf("%d checks with a rule: %d pass, %d fail\n", sum(!is.na(res$pass)), sum(res$pass, na.rm = TRUE), sum(!res$pass, na.rm = TRUE)))
if (any(!res$pass, na.rm = TRUE)) {
  print(res[pass == FALSE], class = FALSE)
  stop("at least one check failed")
}
cat("all checks pass\n")
