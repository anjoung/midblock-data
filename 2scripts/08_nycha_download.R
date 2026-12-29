# 08_nycha_download.R
#
# Raw data for the NYCHA housing layer (the author's choices of 2026-12-10). Two datasets come from NYC Open
# Data by this script. Two sources were saved by hand, because their sites refuse scripted requests: the
# annual NYCHA Development Data Books (PDF) and Columbia University Libraries' 2011 NYCHA development
# outlines. They are not in git: a person copies them into 1data/nycha/data_books/ and
# 1data/nycha/columbia_2011/, and the manifest in git (1data/hand/nycha_hand_saved.csv) gives each file's
# name, source address, md5 and SHA-256, and marks the 20 the build reads (`required`: the Data Books of 2006 to
# 2025 and the Columbia zip; the older editions are listed for the record). This script fetches the Open Data
# and, when the 20 are present, registers and checks every hand-saved file present. Without them (a public
# build, such as GitHub's) it fetches only the Open Data, and 09_nycha_build.R reads the Data Book facts and
# Columbia points committed in 1data/hand/. It stops if some of the 20 are present and some absent (the
# author, 2026-12-29).
#
# The PLUTO lots, NYCHA residential addresses and tax-lot shapes of the amended choice P7 are no longer fetched
# (the author, 2026-12-29): no script reads them, since 09's tax-lot step is not run.
#
# Reads:   NYC Open Data (data.cityofnewyork.us)
#            phvi-damg  NYCHA Public Housing Developments: one polygon per development (current portfolio)
#            evjd-dqpz  NYCHA Development Data Book: the current edition as a table (as of 1/1/2025)
#          1data/nycha/data_books/*.pdf                 the Data Books 1947-2025, saved by hand (not in git; when present;
#                                                       2006-2025 required, the older ones optional)
#          1data/nycha/columbia_2011/cul_nycha_developments_2011.zip   Columbia's 2011 outlines (GeoPackage), saved by
#                                                       hand (when present)
#          1data/hand/nycha_hand_saved.csv              the manifest of both: file, source address, md5, SHA-256 (in git)
# Writes:  1data/nycha/phvi-damg_developments.geojson   as served (raw, never edited)
#          1data/nycha/phvi-damg_meta.json              portal metadata (update date)
#          1data/nycha/evjd-dqpz_data_book.csv          as served (raw, never edited)
#          1data/nycha/evjd-dqpz_meta.json              portal metadata (update date)
#          1data/nycha/manifest.csv                     file, source, URL, retrieval time, bytes, md5, rows,
#                                                       pages, edition year
#
# A file is fetched once; a rerun reads what is saved and sends no request. To refresh, delete the Open
# Data files together with their manifest rows. A PDF whose md5 differs from its manifest row stops the
# run: raw files are never replaced silently.
# No request carries personal information: no app token, no user name, R's default user agent.
#
# Run from the repo root:  Rscript 2scripts/08_nycha_download.R > 3logs/08_nycha_download.log 2>&1

library(data.table)
library(jsonlite)
library(sf)
library(pdftools)
library(openssl)

# Midblock: run from the repo root; the build makes its own folders, which git ignores.
stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
for (d in c("1data", "3edited", "3logs", "4analysis")) dir.create(d, showWarnings = FALSE, recursive = TRUE)
raw_dir <- "1data/nycha"
pdf_dir <- file.path(raw_dir, "data_books")
dir.create(pdf_dir, showWarnings = FALSE, recursive = TRUE)
portal <- "https://data.cityofnewyork.us"
options(timeout = 600)

cat("R", R.version$major, ".", R.version$minor, " | data.table ", as.character(packageVersion("data.table")),
    " | sf ", as.character(packageVersion("sf")), " | pdftools ", as.character(packageVersion("pdftools")),
    " | run ", format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"), "\n", sep = "")

checks <- list()
# pass = NULL: reported, no rule. Otherwise one TRUE or FALSE; a rule that cannot be evaluated fails.
check <- function(name, value, pass = NULL, note = "") {
  pass <- if (is.null(pass)) NA else length(pass) == 1 && isTRUE(pass)
  value <- if (length(value) == 1) as.character(value) else "(not one value)"
  checks[[length(checks) + 1]] <<- data.table(check = name, value = value, pass = pass, note = paste(note, collapse = " "))
  cat(sprintf("%-66s %-14s %s %s\n", name, value, ifelse(is.na(pass), "", ifelse(pass, "PASS", "FAIL")), paste(note, collapse = " ")))
}
section <- function(x) cat("\n==== ", x, " ", strrep("=", max(0, 90 - nchar(x))), "\n", sep = "")
fmt <- function(x) format(x, big.mark = ",", scientific = FALSE, trim = TRUE)
md5 <- function(path) unname(tools::md5sum(path))

# ---- Manifest ---------------------------------------------------------------------------------------
manifest_path <- file.path(raw_dir, "manifest.csv")
manifest <- if (file.exists(manifest_path)) fread(manifest_path, colClasses = "character") else
  data.table(file = character(), source = character(), url = character(), retrieved = character(),
             bytes = character(), md5 = character(), rows = character(), pages = character(), edition = character())

# An Open Data file without a manifest row has lost its retrieval time; refuse to go on.
od_files <- list.files(raw_dir, pattern = "\\.(geojson|csv|json)$")
orphan <- setdiff(setdiff(od_files, "manifest.csv"), manifest$file)
if (length(orphan) > 0) stop("raw file without a manifest row (delete it and rerun): ", paste(orphan, collapse = ", "))

# Midblock: the hand-saved files (Data Book PDFs, Columbia zip) are all present or all absent. Without them
# (a public build, such as GitHub's) the open data is still fetched, and 09_nycha_build.R reads the Data
# Book facts and Columbia points committed in 1data/hand/ (the author's choices of 2026-12-25 to -27).
hand_saved <- fread("1data/hand/nycha_hand_saved.csv", colClasses = "character")
required <- hand_saved[required == "yes"]
absent <- required[!file.exists(file.path(raw_dir, folder, file_name))]
hand_present <- nrow(absent) == 0
if (nrow(absent) > 0 && nrow(absent) < nrow(required)) {
  stop(sprintf("only some of the required hand-saved NYCHA files are present: %d of %d absent (first: %s). Copy all of them into 1data/nycha/ as listed (required = yes) in 1data/hand/nycha_hand_saved.csv, or none.",
               nrow(absent), nrow(required), file.path(raw_dir, absent$folder[1], absent$file_name[1])))
}
check("required hand-saved NYCHA files (1data/hand/nycha_hand_saved.csv)", sprintf("%d of %d", nrow(required) - nrow(absent), nrow(required)), NULL,
      if (hand_present) "all present" else "none present: the PDFs and the Columbia zip are not checked; 09 reads the committed facts")

add_row <- function(row) {
  manifest <<- rbind(manifest[file != row$file], row, fill = TRUE)
  fwrite(manifest, manifest_path) # written with each file, so a failure cannot orphan one
}

# Fetch a URL once into raw_dir/file; return the path. A saved file must answer the same URL.
fetch <- function(file, url, rows_of = NULL) {
  path <- file.path(raw_dir, file)
  if (file.exists(path) && !identical(manifest[file == basename(path), url], url)) {
    stop(file, ": the saved file answers a different request; delete it and its manifest row, then rerun")
  }
  if (!file.exists(path)) {
    tmp <- paste0(path, ".part")
    on.exit(if (file.exists(tmp)) file.remove(tmp), add = TRUE) # a failed download leaves no .part file
    if (download.file(url, tmp, mode = "wb", quiet = TRUE) != 0) stop("download failed: ", url)
    # Rows are counted on the temporary copy (its extension stripped for the readers), so a file that
    # cannot be read never reaches 1data/ without a manifest row.
    probe <- file.path(tempdir(), basename(path))
    file.copy(tmp, probe, overwrite = TRUE)
    n_rows <- if (is.null(rows_of)) "" else as.character(rows_of(probe))
    file.remove(probe)
    file.rename(tmp, path)
    add_row(data.table(file = file, source = "NYC Open Data", url = url,
                       retrieved = format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"),
                       bytes = as.character(file.size(path)), md5 = md5(path), rows = n_rows, pages = "", edition = ""))
    cat(sprintf("fetched %s\n", file))
  } else {
    row <- manifest[file == basename(path)]
    if (row$md5 != md5(path)) stop(file, ": md5 differs from its manifest row; the raw file changed")
    cat(sprintf("saved   %s (retrieved %s)\n", file, row$retrieved))
  }
  path
}

# ---- Open Data ------------------------------------------------------------------------------------
section("NYC Open Data")
# $limit far above the expected rows, so the portal's default page of 1,000 rows never truncates silently.
poly_path <- fetch("phvi-damg_developments.geojson",
                   sprintf("%s/resource/phvi-damg.geojson?$limit=50000", portal),
                   rows_of = function(p) nrow(st_read(p, quiet = TRUE)))
poly_meta <- fetch("phvi-damg_meta.json", sprintf("%s/api/views/phvi-damg.json", portal))
book_path <- fetch("evjd-dqpz_data_book.csv",
                   sprintf("%s/resource/evjd-dqpz.csv?$limit=50000", portal),
                   rows_of = function(p) nrow(fread(p, colClasses = "character")))
book_meta <- fetch("evjd-dqpz_meta.json", sprintf("%s/api/views/evjd-dqpz.json", portal))

poly <- st_read(poly_path, quiet = TRUE)
book <- fread(book_path, colClasses = "character")
pm <- fromJSON(poly_meta)
bm <- fromJSON(book_meta)
# A saved description must be the portal's description of that dataset, not an error page.
meta_ok <- function(m, id) identical(m$id, id) && is.numeric(m$rowsUpdatedAt) && length(m$rowsUpdatedAt) == 1
check("polygons: saved portal description is phvi-damg's, with an update date", pm$id, meta_ok(pm, "phvi-damg"))
check("Data Book table: saved portal description is evjd-dqpz's, with an update date", bm$id, meta_ok(bm, "evjd-dqpz"))
as_day <- function(secs) format(as.POSIXct(secs, origin = "1970-01-01", tz = "America/New_York"), "%Y-%m-%d")

check("polygons: rows", nrow(poly), nrow(poly) > 0, "214 on 2026-12-10")
check("polygons: below the $limit (not truncated)", nrow(poly), nrow(poly) < 50000)
check("polygons: portal update date", as_day(pm$rowsUpdatedAt))
check("polygons: every row has a geometry", sum(st_is_empty(poly)), sum(st_is_empty(poly)) == 0)
check("polygons: every row has a TDS number", sum(is.na(poly$tds_num) | poly$tds_num == ""),
      sum(is.na(poly$tds_num) | poly$tds_num == "") == 0)
check("Data Book table: rows", nrow(book), nrow(book) > 0, "346 on 2026-12-10")
check("Data Book table: below the $limit (not truncated)", nrow(book), nrow(book) < 50000)
check("Data Book table: portal update date", as_day(bm$rowsUpdatedAt))
check("Data Book table: one 'data as of' date", paste(unique(book$data_as_of), collapse = "; "),
      uniqueN(book$data_as_of) == 1)
check("Data Book table: completion date present", sum(book$completion_date != ""), NULL,
      sprintf("of %s rows", fmt(nrow(book))))
check("Data Book table: PACT/RAD date present", sum(book$rad_transferred_date != ""))

if (hand_present) {
  # ---- Data Book PDFs (saved by hand) ----------------------------------------------------------------
  # The author downloaded every edition listed on NYCHA's archives page; their manifest, in git, is
  # 1data/hand/nycha_hand_saved.csv: edition year and month (from the link label or the PDF's "As of"
  # header), source URL, md5, SHA-256 and retrieval time. Here each PDF must have a row in that manifest and
  # match its SHA-256 and md5; nothing is downloaded.
  section("Data Book PDFs (1data/nycha/data_books/, saved by hand)")
  ddb_manifest <- hand_saved[folder == "data_books"]
  pdfs <- sort(list.files(pdf_dir, pattern = "\\.pdf$", ignore.case = TRUE))
  check("PDFs in the folder", length(pdfs), length(pdfs) > 0, sprintf("of %d listed; the %d required are checked below",
                                                                     nrow(ddb_manifest), nrow(required[folder == "data_books"])))
  check("PDFs: every required edition present", sum(required[folder == "data_books", file_name] %in% pdfs),
        all(required[folder == "data_books", file_name] %in% pdfs))
  check("PDFs: every file has a manifest row", sum(!pdfs %in% ddb_manifest$file_name), all(pdfs %in% ddb_manifest$file_name),
        paste(setdiff(pdfs, ddb_manifest$file_name), collapse = " "))
  check("PDFs: no download failed", sum(grepl("FAILED", ddb_manifest$status)), !any(grepl("FAILED", ddb_manifest$status)))

  sha_ok <- logical(0)
  for (f in pdfs) {
    path <- file.path(pdf_dir, f)
    mrow <- ddb_manifest[file_name == f]
    reg_key <- file.path("data_books", f)
    is_pdf <- identical(rawToChar(readBin(path, "raw", 5)), "%PDF-")
    sha <- as.character(openssl::sha256(file(path)))
    attributes(sha) <- NULL # as.character() keeps the "hash" class, which identical() would see
    sha_ok[f] <- is_pdf && nrow(mrow) == 1 && identical(sha, mrow$sha256)
    old <- manifest[file == reg_key]
    if (nrow(old) == 1 && old$md5 != md5(path)) stop(reg_key, ": md5 differs from its manifest row; the raw file changed")
    if (nrow(old) == 0 && sha_ok[f]) {
      add_row(data.table(file = reg_key, source = "NYCHA archives page (nyc.gov/site/nycha/about/developments/archives.page), saved by hand",
                         url = mrow$source_url, retrieved = mrow$retrieved_utc, bytes = as.character(file.size(path)),
                         md5 = md5(path), rows = "", pages = as.character(pdf_info(path)$pages),
                         edition = sprintf("%s-%02d", mrow$edition_year, as.integer(mrow$edition_month))))
    }
  }
  check("PDFs: each starts with %PDF- and matches its SHA-256", sum(sha_ok), all(sha_ok),
        paste(names(sha_ok)[!sha_ok], collapse = " "))
  md5_pdf <- vapply(pdfs, function(f) md5(file.path(pdf_dir, f)), "")
  check("PDFs: each matches its md5 in the manifest", sum(md5_pdf == ddb_manifest$md5[match(pdfs, ddb_manifest$file_name)]),
        identical(unname(md5_pdf), ddb_manifest$md5[match(pdfs, ddb_manifest$file_name)]))

  years_have <- sort(unique(ddb_manifest$edition_year))
  years_need <- as.character(2006:2025)
  missing <- setdiff(years_need, years_have)
  # NYCHA posts no 2017 edition: its 2017 link serves the 2018 edition (the manifest's note column).
  known_gap <- "2017"
  check("PDFs: editions 2006-2025 present, except the known 2017 gap", length(intersect(years_need, years_have)),
        setequal(missing, known_gap), paste("missing:", paste(missing, collapse = " ")))
  check("PDFs: editions not dated January (2006-2025)",
        paste(ddb_manifest[edition_year %in% years_need & edition_month != "1", paste0(edition_year, "-", edition_month)], collapse = " "))
  both <- ddb_manifest[edition_year %in% years_need, .N, by = edition_year][N > 1, edition_year]
  check("PDFs: years 2006-2025 with two files (the second not used)", length(both), NULL,
        paste(ddb_manifest[edition_year %in% both & note != "", file_name], collapse = " "))

  # ---- Columbia University Libraries, NYCHA Developments 2011 (saved by hand) -------------------------
  # The author's choice P7, amended: outlines for the developments the current polygon file lacks. The catalog's
  # download sits behind a bot check, so the author saved the zip by hand (not in git). It holds a GeoPackage, read from a temporary
  # copy; the zip itself is never unpacked in 1data.
  # Columbia's own catalog record: https://geodata.library.columbia.edu/catalog/cul_nycha_developments_2011; the
  # address in the manifest row below is where the author downloaded the zip.
  section("Columbia 2011 NYCHA developments (1data/nycha/columbia_2011/)")
  cul_key <- "columbia_2011/cul_nycha_developments_2011.zip"
  cul_zip <- file.path(raw_dir, cul_key)
  check("Columbia zip saved", file.exists(cul_zip), file.exists(cul_zip))
  if (file.exists(cul_zip)) {
    check("Columbia zip: md5 equals the manifest", md5(cul_zip), identical(md5(cul_zip), hand_saved[folder == "columbia_2011", md5]))
    old <- manifest[file == cul_key]
    if (nrow(old) == 1 && old$md5 != md5(cul_zip)) stop(cul_key, ": md5 differs from its manifest row; the raw file changed")
    if (nrow(old) == 0) {
      add_row(data.table(file = cul_key, source = "Columbia University Libraries, New York City Housing Authority Developments, 2011; saved by hand",
                         url = "https://geodiscovery.uwm.edu/catalog/sde-columbia-cul_nycha_developments_2011",
                         retrieved = hand_saved[folder == "columbia_2011", retrieved_utc], bytes = as.character(file.size(cul_zip)),
                         md5 = md5(cul_zip), rows = "", pages = "", edition = "2011"))
    }
    tmp <- tempfile("cul_")
    unzip(cul_zip, exdir = tmp)
    gpkg <- list.files(tmp, pattern = "\\.gpkg$", recursive = TRUE, full.names = TRUE)
    check("Columbia zip: one GeoPackage", length(gpkg), length(gpkg) == 1)
    cul <- st_read(gpkg[1], quiet = TRUE)
    check("Columbia: developments", nrow(cul), nrow(cul) == 346, "346 in the catalog record")
    check("Columbia: all MULTIPOLYGON", paste(unique(st_geometry_type(cul)), collapse = " "), all(st_geometry_type(cul) == "MULTIPOLYGON"))
    check("Columbia: CRS is EPSG:2263", st_crs(cul)$epsg, isTRUE(st_crs(cul)$epsg == 2263))
    check("Columbia: TDS numbers unique and present", uniqueN(cul$TDS_NUM), uniqueN(cul$TDS_NUM) == nrow(cul) && !anyNA(cul$TDS_NUM))
    unlink(tmp, recursive = TRUE)
  }

}

section("Manifest")
print(manifest[, .(file, source, retrieved, bytes, rows, pages, edition)], nrows = 200, class = FALSE)

# ---- Result -------------------------------------------------------------------------------------------
section("Result")
res <- rbindlist(checks)
fails <- res[pass == FALSE]
cat(sprintf("%d checks with a rule: %d pass, %d fail\n", sum(!is.na(res$pass)), sum(res$pass, na.rm = TRUE), nrow(fails)))
if (nrow(fails) > 0) {
  print(fails[, .(check, value, note)], class = FALSE)
  stop("checks failed")
}
cat("all checks pass\n")
