# 05_murders_911_download.R
#
# Downloads the murder rows of the NYPD complaint data and the shot-related rows of NYPD Calls for
# Service from NYC Open Data (the author's choice 5 of 2026-12-10). The only script that reads the network
# for these two sources.
#
# Reads:   NYC Open Data (data.cityofnewyork.us), the SODA resource endpoint of each table
#            qgea-i56i  NYPD Complaint Data Historic             rows with ky_cd = 101
#            5uac-w243  NYPD Complaint Data Current (Year To Date) rows with ky_cd = 101
#            d6zx-ckhd  NYPD Calls for Service (Historic)        rows of the twenty shot radio codes
#            n2zq-pubd  NYPD Calls for Service (Year to Date)    rows of the twenty shot radio codes
#          1data/source_queries/<id>_shot_codes.json   counts by code that 01_download.R saved (benchmark)
# Writes:  1data/nypd_murders/murders_<table>_<id>.csv           as served, never edited
#          1data/nypd_murders/NYPD_Complaint_Incident_Level_Data_Footnotes.pdf   the portal's attachment
#          1data/nypd_murders/manifest.csv
#          1data/nypd_calls/calls_<table>_<id>_<code>.csv        one file per table and radio code, as served
#          1data/nypd_calls/manifest.csv
#          Each manifest row: file, dataset id and title, the SoQL filter, URL, the portal's count for the
#          same filter, rows downloaded, portal update date, retrieval time, seconds, bytes, md5.
#
# Filters. Murders: `ky_cd = 101` (MURDER & NON-NEGL. MANSLAUGHTER). Calls: `radio_code = '<code>'`, one
# request per code. An equality filter answers in seconds; a LIKE scan of the 54.9-million-row historic
# table times out, and the unfiltered table is never downloaded. The twenty codes (the author's choice 8):
#   caller-initiated (19): 10S1 10S2 10S5 10S8 10S9 24S1 24S2 24S5-24S9 34S1 34S2 34S5-34S9
#   ShotSpotter (1):       10S4
# 24S7 had no row in the year-to-date table on 2026-12-10; its file then holds the header only.
#
# A rerun skips a file that exists and checks it against its manifest row (md5 and filter). A file
# without a manifest row, or a leftover .part file, stops the run. To refresh, delete a folder's files and
# its manifest.csv together. One vintage of the portal per table is checked, not assumed: one portal
# update date per table, every file of a table retrieved within 24 hours,
# the historic and current tables meeting at a year boundary, and, after a run that downloaded, no
# portal update during the run. Rows are ordered by the portal's row id (:id), so one request returns
# every row once.
# No request carries personal information: no app token, no user name, a user agent naming only R.
#
# Run from the repo root:  Rscript 2scripts/05_murders_911_download.R > 3logs/05_murders_911_download.log 2>&1

library(jsonlite)
library(data.table)
library(pdftools)

# Midblock: run from the repo root; the build makes its own folders, which git ignores.
stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
for (d in c("1data", "3logs")) dir.create(d, showWarnings = FALSE, recursive = TRUE)
portal <- "https://data.cityofnewyork.us"
options(timeout = 1800, HTTPUserAgent = sprintf("R (%s)", getRversion()))
cat(R.version.string, "| data.table", as.character(packageVersion("data.table")), "| jsonlite",
    as.character(packageVersion("jsonlite")), "| run", format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"), "\n")

checks <- list()
# pass = NULL: reported, no rule. Otherwise one TRUE or FALSE; a rule that cannot be evaluated fails.
check <- function(name, value, pass = NULL, note = "") {
  pass <- if (is.null(pass)) NA else length(pass) == 1 && isTRUE(pass)
  value <- if (length(value) == 1) as.character(value) else "(not one value)"
  note <- paste(note, collapse = " ")
  checks[[length(checks) + 1]] <<- data.table(check = name, value = value, pass = pass, note = note)
  cat(sprintf("%-66s %-14s %s %s\n", name, value, ifelse(is.na(pass), "", ifelse(pass, "PASS", "FAIL")), note))
}
section <- function(x) cat("\n==== ", x, " ", strrep("=", max(0, 90 - nchar(x))), "\n", sep = "")
fmt <- function(x) format(x, big.mark = ",", scientific = FALSE, trim = TRUE)
md5 <- function(path) unname(tools::md5sum(path))

# ---- What to download ---------------------------------------------------------------------------------
murder_tables <- c(historic = "qgea-i56i", current = "5uac-w243")
calls_tables  <- c(historic = "d6zx-ckhd", year_to_date = "n2zq-pubd")
codes_caller  <- c("10S1", "10S2", "10S5", "10S8", "10S9", "24S1", "24S2", "24S5", "24S6", "24S7", "24S8", "24S9",
                   "34S1", "34S2", "34S5", "34S6", "34S7", "34S8", "34S9")
code_shotspotter <- "10S4"
codes <- sort(c(codes_caller, code_shotspotter))
stopifnot(length(codes_caller) == 19, length(codes) == 20, !anyDuplicated(codes))

murder_filter <- "ky_cd = 101"
requests <- rbind(
  data.table(dir = "1data/nypd_murders", table = names(murder_tables), id = unname(murder_tables), code = NA_character_,
             filter = murder_filter, file = sprintf("murders_%s_%s.csv", names(murder_tables), murder_tables)),
  CJ(table = names(calls_tables), code = codes, sorted = FALSE)[, .(
    dir = "1data/nypd_calls", table, id = calls_tables[table], code,
    filter = sprintf("radio_code = '%s'", code), file = sprintf("calls_%s_%s_%s.csv", table, calls_tables[table], code))]
)
stopifnot(!anyDuplicated(requests$file), nrow(requests) == 2 + 2 * 20)
# Every request carries a filter: the unfiltered 911 tables (54.9 million rows) are never downloaded.
stopifnot(!anyNA(requests$filter), all(nzchar(requests$filter)))
saved_codes <- sprintf("1data/source_queries/%s_shot_codes.json", calls_tables)
stopifnot("run 01_download.R first: its saved counts are the benchmark" = all(file.exists(saved_codes)))
max_hours_apart <- 24   # one table, one vintage

# ---- Manifests --------------------------------------------------------------------------------------
manifest_cols <- c("file", "dataset_id", "title", "filter", "url", "portal_rows", "rows", "portal_rows_updated",
                   "retrieved", "seconds", "bytes", "md5")
empty_manifest <- function() setnames(as.data.table(replicate(length(manifest_cols), character(), simplify = FALSE)), manifest_cols)
manifests <- list()
for (d in unique(requests$dir)) {
  dir.create(d, showWarnings = FALSE)
  mp <- file.path(d, "manifest.csv")
  manifests[[d]] <- if (file.exists(mp)) fread(mp, colClasses = "character") else empty_manifest()
  # A file without a manifest row has lost its retrieval time and filter; a .part file is an unfinished
  # download. Either stops the run.
  orphan <- setdiff(list.files(d, pattern = "\\.(csv|pdf|part)$"), c("manifest.csv", manifests[[d]]$file))
  if (length(orphan) > 0) stop(d, ": raw file without a manifest row, or an unfinished download: ", paste(orphan, collapse = ", "),
                               "; delete every file in ", d, " and its manifest.csv, then rerun")
}
add_manifest_row <- function(d, row) {
  manifests[[d]] <<- rbind(manifests[[d]][file != row$file], row, fill = TRUE)
  fwrite(manifests[[d]], file.path(d, "manifest.csv")) # written with each file, so a failure cannot orphan one
}

# ---- Portal requests ----------------------------------------------------------------------------------
# A dropped connection is common on the large tables; try three times, 30 s apart.
download_url <- function(url, dest) {
  for (attempt in 1:3) {
    ok <- tryCatch({
      status <- download.file(url, dest, mode = "wb", quiet = TRUE)
      if (status != 0) message(sprintf("attempt %d: download status %d", attempt, status))
      status == 0
    }, error = function(e) {
      message(sprintf("attempt %d failed: %s", attempt, conditionMessage(e)))
      FALSE
    })
    if (ok) return(invisible(TRUE))
    if (attempt < 3) Sys.sleep(30)
  }
  stop("the request failed three times: ", url)
}
soql_url <- function(id, ext, params) {
  if (id %in% calls_tables && !("$where" %in% names(params) && nzchar(params[["$where"]]))) stop(id, ": a 911 request must carry $where")
  q <- paste(sprintf("%s=%s", names(params), vapply(params, URLencode, "", reserved = TRUE, repeated = TRUE)), collapse = "&")
  sprintf("%s/resource/%s.%s?%s", portal, id, ext, q)
}
meta_cache <- list()
meta_of <- function(id) {
  if (is.null(meta_cache[[id]])) {
    tmp <- tempfile(fileext = ".json")
    download_url(sprintf("%s/api/views/%s.json", portal, id), tmp)
    meta_cache[[id]] <<- fromJSON(tmp)
    if (!identical(meta_cache[[id]]$id, id)) stop(id, ": the portal returned no metadata")
  }
  meta_cache[[id]]
}
portal_count <- function(id, filter) {
  tmp <- tempfile(fileext = ".json")
  download_url(soql_url(id, "json", c(`$select` = "count(*) AS n", `$where` = filter)), tmp)
  res <- fromJSON(tmp)
  n <- if (is.data.frame(res) && nrow(res) == 1 && !is.null(res$n)) suppressWarnings(as.integer(res$n)) else NA_integer_
  if (is.na(n)) stop(id, ": the count query returned no count: ", paste(unlist(res), collapse = " "))
  n
}
day_of <- function(secs) format(as.POSIXct(secs, origin = "1970-01-01", tz = "America/New_York"), "%Y-%m-%d")

refresh_msg <- function(d) sprintf("; to refresh, delete every file in %s and its manifest.csv, then rerun", d)
# Downloads one request into a .part file, checks it, and only then moves it into place. On any failure
# the .part file is removed, so 1data/ never keeps a partial download.
# `limit_headroom`: rows added between the count and the download show as a mismatch, never a truncation.
limit_headroom <- 1000L
fetch_request <- function(r, path) {
  t0 <- Sys.time()
  meta <- meta_of(r$id)
  n_portal <- portal_count(r$id, r$filter)
  url <- soql_url(r$id, "csv", c(`$where` = r$filter, `$order` = ":id", `$limit` = as.character(n_portal + limit_headroom)))
  tmp <- paste0(path, ".part")
  on.exit(if (file.exists(tmp)) file.remove(tmp), add = TRUE)
  download_url(url, tmp)
  got <- fread(tmp, colClasses = "character", showProgress = FALSE)
  if (nrow(got) != n_portal) stop(sprintf("%s: downloaded %d rows, the portal counts %d for the same filter", r$file, nrow(got), n_portal))
  # The content answers the filter: the filtered column is present and every row holds the filtered value.
  col <- sub(" .*$", "", r$filter)
  val <- if (is.na(r$code)) "101" else r$code
  if (!col %in% names(got) || any(got[[col]] != val)) stop(r$file, ": rows outside the filter, or no column ", col)
  if (!file.rename(tmp, path)) stop(r$file, ": could not move the download into place")
  secs <- round(as.numeric(difftime(Sys.time(), t0, units = "secs")))
  add_manifest_row(r$dir, data.table(
    file = r$file, dataset_id = r$id, title = meta$name, filter = r$filter, url = url,
    portal_rows = as.character(n_portal), rows = as.character(nrow(got)), portal_rows_updated = day_of(meta$rowsUpdatedAt),
    retrieved = format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"), seconds = as.character(secs),
    bytes = as.character(file.size(path)), md5 = md5(path)
  ))
  cat(sprintf("fetched  %-48s %9s rows %5d s\n", r$file, fmt(nrow(got)), secs))
}

section("downloads")
for (i in seq_len(nrow(requests))) {
  r <- requests[i]
  path <- file.path(r$dir, r$file)
  if (file.exists(path)) {
    row <- manifests[[r$dir]][file == r$file]
    if (nrow(row) != 1 || !identical(row$filter, r$filter)) stop(r$file, ": the saved file answers a different filter", refresh_msg(r$dir))
    if (row$md5 != md5(path)) stop(r$file, ": md5 differs from its manifest row; the raw file changed", refresh_msg(r$dir))
    cat(sprintf("saved    %-48s %9s rows (retrieved %s)\n", r$file, fmt(as.integer(row$rows)), row$retrieved))
    next
  }
  fetch_request(r, path)
}

# The footnotes that NYPD attaches to the complaint tables: the station-house rule (footnote 11) is quoted
# in the murder maps' caption. The attachment's id is read from the historic table's metadata.
foot_name <- "NYPD_Complaint_Incident_Level_Data_Footnotes.pdf"
foot_path <- file.path("1data/nypd_murders", foot_name)
if (file.exists(foot_path)) {
  row <- manifests[["1data/nypd_murders"]][file == foot_name]
  if (nrow(row) != 1 || row$md5 != md5(foot_path)) stop(foot_name, ": no manifest row, or md5 differs from it", refresh_msg("1data/nypd_murders"))
  cat(sprintf("saved    %-48s (retrieved %s)\n", foot_name, row$retrieved))
} else {
  fetch_footnotes <- function() {
    meta <- meta_of(murder_tables[["historic"]])
    att <- as.data.table(meta$metadata$attachments)
    att <- att[filename == foot_name]
    if (nrow(att) != 1) stop("the historic complaint table lists no attachment named ", foot_name)
    url <- sprintf("%s/api/views/%s/files/%s?download=true&filename=%s", portal, murder_tables[["historic"]], att$assetId, foot_name)
    tmp <- paste0(foot_path, ".part")
    on.exit(if (file.exists(tmp)) file.remove(tmp), add = TRUE)
    download_url(url, tmp)
    readable <- !is.null(tryCatch(pdf_info(tmp), error = function(e) NULL))
    if (!identical(rawToChar(readBin(tmp, "raw", 5)), "%PDF-") || !readable) stop(foot_name, ": the download is not a readable PDF")
    if (!file.rename(tmp, foot_path)) stop(foot_name, ": could not move the download into place")
    add_manifest_row("1data/nypd_murders", data.table(
      file = foot_name, dataset_id = murder_tables[["historic"]], title = paste(meta$name, "attachment"), filter = "", url = url,
      portal_rows = "", rows = "", portal_rows_updated = day_of(meta$rowsUpdatedAt),
      retrieved = format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"), seconds = "", bytes = as.character(file.size(foot_path)), md5 = md5(foot_path)
    ))
    cat(sprintf("fetched  %s\n", foot_name))
  }
  fetch_footnotes()
}

# ---- Checks ---------------------------------------------------------------------------------------------
section("checks: every file against the portal's count, and its content against its filter")
man <- rbindlist(manifests, idcol = "dir")
data_rows <- man[filter != ""]
check("files with a manifest row", nrow(data_rows), nrow(data_rows) == nrow(requests) && all(requests$file %in% data_rows$file))
check("every file: rows downloaded equal the portal's count for its filter", sum(data_rows$rows == data_rows$portal_rows),
      all(data_rows$rows == data_rows$portal_rows), paste(data_rows[rows != portal_rows, file], collapse = " "))
recount <- vapply(seq_len(nrow(data_rows)), function(i) nrow(fread(file.path(data_rows$dir[i], data_rows$file[i]), colClasses = "character", showProgress = FALSE)), 0L)
check("every file: rows on disk equal the manifest", sum(recount == as.integer(data_rows$rows)), all(recount == as.integer(data_rows$rows)))
check("every file: md5 on disk equals the manifest", nrow(man), all(vapply(seq_len(nrow(man)), function(i) md5(file.path(man$dir[i], man$file[i])), "") == man$md5))
foot_pages <- tryCatch(pdf_info(foot_path)$pages, error = function(e) NA_integer_)
check("footnotes PDF: readable, pages", foot_pages, isTRUE(foot_pages > 0))

# One vintage per table: one portal update date, every file retrieved within max_hours_apart, and the
# historic and current tables meeting at a year boundary (the portal splits them at 1 January).
section("checks: one vintage of the portal per table")
vint <- data_rows[, .(files = .N, updates = uniqueN(portal_rows_updated), update = paste(unique(portal_rows_updated), collapse = " "),
                      hours = as.numeric(diff(range(as.POSIXct(substr(retrieved, 1, 19), format = "%Y-%m-%d %H:%M:%S"))), units = "hours")),
                  by = dataset_id]
print(vint, class = FALSE)
refetch_note <- function(ok) if (ok) "" else
  "to fetch them again, delete every file in 1data/nypd_murders/ and 1data/nypd_calls/ (manifests included), then run the build from 05"
check("one vintage: one portal update date per table", paste(vint$updates, collapse = " "), all(vint$updates == 1), refetch_note(all(vint$updates == 1)))
check(sprintf("one vintage: a table's files retrieved within %d hours", max_hours_apart), sprintf("%.1f", max(vint$hours)),
      !anyNA(vint$hours) && all(vint$hours <= max_hours_apart), refetch_note(!anyNA(vint$hours) && all(vint$hours <= max_hours_apart)))
# NYPD serves each source as a historic table and a table of the current year. Around the new year (often for
# weeks) NYPD can serve the two out of step: a current-year table that starts later than the historic one ends,
# or both ending in the same year. The checks below then stop a fresh build, so that it never mixes two of NYPD's
# releases (the author, 2026-12-29: the check stays). A rerun reads the saved files again, so waiting is not
# enough: after NYPD's next update, delete every file in 1data/nypd_murders/ and 1data/nypd_calls/ (manifests
# included) and run the build from 05; or rebuild a release from its raw archive.
year_step_note <- function(ok) if (ok) "" else
  paste("NYPD's two tables are out of step (as around the new year): after NYPD's next update, delete every file in",
        "1data/nypd_murders/ and 1data/nypd_calls/ (manifests included) and run `Rscript 2scripts/00_run_all.R --from 05`;",
        "or rebuild a release from its raw archive")
year_range <- function(dir, files, col) {
  y <- unlist(lapply(files, function(f) substr(fread(file.path(dir, f), select = col, colClasses = "character", showProgress = FALSE)[[1]], 1, 4)))
  y <- y[nzchar(y)]
  if (length(y) == 0) return(c(NA_integer_, NA_integer_))   # an empty table: the check fails with its note
  as.integer(range(y))
}
m_hist <- year_range("1data/nypd_murders", requests[dir == "1data/nypd_murders" & table == "historic", file], "rpt_dt")
m_curr <- year_range("1data/nypd_murders", requests[dir == "1data/nypd_murders" & table == "current", file], "rpt_dt")
check("one vintage: murders, the current table's first report year follows the historic table's last",
      sprintf("%d / %d", m_hist[2], m_curr[1]), isTRUE(m_curr[1] == m_hist[2] + 1L && m_curr[2] == m_curr[1]),
      year_step_note(isTRUE(m_curr[1] == m_hist[2] + 1L && m_curr[2] == m_curr[1])))
c_hist <- year_range("1data/nypd_calls", requests[dir == "1data/nypd_calls" & table == "historic", file], "create_date")
c_ytd <- year_range("1data/nypd_calls", requests[dir == "1data/nypd_calls" & table == "year_to_date", file], "create_date")
check("one vintage: calls, the year-to-date table's call year follows the historic table's last",
      sprintf("%d / %d", c_hist[2], c_ytd[1]), isTRUE(c_ytd[1] == c_hist[2] + 1L && c_ytd[2] == c_ytd[1]),
      year_step_note(isTRUE(c_ytd[1] == c_hist[2] + 1L && c_ytd[2] == c_ytd[1])))
# After a run that downloaded, the portal must not have updated a table during the run.
for (id in names(meta_cache)) {
  tmp <- tempfile(fileext = ".json")
  download_url(sprintf("%s/api/views/%s.json", portal, id), tmp)
  check(sprintf("one vintage: %s not updated during this run", id), day_of(meta_cache[[id]]$rowsUpdatedAt),
        identical(fromJSON(tmp)$rowsUpdatedAt, meta_cache[[id]]$rowsUpdatedAt))
}

section("murders (ky_cd = 101)")
for (nm in names(murder_tables)) {
  f <- requests[table == nm & dir == "1data/nypd_murders", file]
  m <- fread(file.path("1data/nypd_murders", f), colClasses = "character", showProgress = FALSE)
  check(sprintf("murders %s: rows", nm), fmt(nrow(m)), NULL, sprintf("portal updated %s", man[file == f, portal_rows_updated]))
  check(sprintf("murders %s: every row has ky_cd 101", nm), sum(m$ky_cd == "101"), all(m$ky_cd == "101"))
  check(sprintf("murders %s: columns", nm), ncol(m), NULL, paste(names(m), collapse = " "))
}
# Benchmark: the counts that 01_download.R saved from the portal (its murder summary). They are
# the portal's own counts, not an outside source.
saved_murders <- vapply(murder_tables, function(id) as.integer(fromJSON(sprintf("1data/source_queries/%s_murder_summary.json", id))$n_rows), 0L)
for (nm in names(saved_murders)) {
  n <- as.integer(man[file == requests[table == nm & dir == "1data/nypd_murders", file], rows])
  check(sprintf("benchmark: murders %s against the portal's murder summary", nm), fmt(n), NULL,
        sprintf("summary %s, difference %+d", fmt(saved_murders[[nm]]), n - saved_murders[[nm]]))
}

section("911 calls (twenty shot radio codes)")
calls_man <- man[dir == "1data/nypd_calls"]
calls_man[, `:=`(table = requests[match(calls_man$file, requests$file), table], code = requests[match(calls_man$file, requests$file), code])]
other_code <- vapply(seq_len(nrow(calls_man)), function(i) {
  m <- fread(file.path("1data/nypd_calls", calls_man$file[i]), colClasses = "character", showProgress = FALSE)
  as.integer(sum(m$radio_code != calls_man$code[i]))
}, 0L)
check("calls: rows whose radio code is not their file's code", sum(other_code), all(other_code == 0),
      paste(calls_man$file[other_code > 0], collapse = " "))
calls_man[, group := fifelse(code == code_shotspotter, "shotspotter", "caller")]
# The counts by code that 01_download.R saved (1data/source_queries/<id>_shot_codes.json).
for (nm in names(calls_tables)) {
  saved <- as.data.table(fromJSON(sprintf("1data/source_queries/%s_shot_codes.json", calls_tables[[nm]])))
  cm <- merge(calls_man[table == nm, .(code, rows = as.integer(rows))], saved[, .(code = radio_code, saved = as.integer(n))], by = "code", all = TRUE)
  cm[is.na(saved), saved := 0L]
  cat(sprintf("\n%s (%s): rows by code, against the counts 01_download.R saved\n", nm, calls_tables[[nm]]))
  print(cm[, .(code, rows, saved_by_01_download = saved, difference = rows - saved)])
  check(sprintf("calls %s: rows", nm), fmt(sum(cm$rows, na.rm = TRUE)), NULL,
        sprintf("caller %s, ShotSpotter %s; portal updated %s", fmt(calls_man[table == nm & group == "caller", sum(as.integer(rows))]),
                fmt(calls_man[table == nm & group == "shotspotter", sum(as.integer(rows))]), calls_man[table == nm, portal_rows_updated[1]]))
  check(sprintf("benchmark: calls %s against the portal's counts by code", nm), fmt(sum(cm$rows, na.rm = TRUE)), NULL,
        sprintf("query %s, difference %+d; codes that differ: %s", fmt(sum(cm$saved)), sum(cm$rows, na.rm = TRUE) - sum(cm$saved),
                paste(cm[is.na(rows) | rows != saved, code], collapse = " ")))
}

section("manifests")
print(man[, .(file, filter, portal_rows, rows, portal_rows_updated, retrieved, seconds)], nrows = 100, class = FALSE)

section("result")
res <- rbindlist(checks)
cat(sprintf("%d checks with a rule: %d pass, %d fail; %d reported without a rule\n",
            sum(!is.na(res$pass)), sum(res$pass, na.rm = TRUE), sum(!res$pass, na.rm = TRUE), sum(is.na(res$pass))))
if (any(!res$pass, na.rm = TRUE)) {
  print(res[pass == FALSE], class = FALSE)
  stop("at least one check failed")
}
cat("all checks pass\n")
