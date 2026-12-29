# 09_nycha_build.R
#
# Builds the NYCHA housing layer (the author's choices of 2026-12-10): one row per development per Data Book
# edition, one row per development, and one footprint (or point) per development. Description only; no shooting data is read.
#
# Reads:   1data/nycha/manifest.csv                     what 08_nycha_download.R registered
#          1data/nycha/data_books/*.pdf                 NYCHA Development Data Books (editions 2006-2025), saved by
#                                                       hand (when present; see "Data Book facts" below)
#          1data/hand/nycha_hand_saved.csv              their manifest: the edition of each file (in git)
#          1data/nycha/evjd-dqpz_data_book.csv          the 2025 Data Book as a table (completion, PACT/RAD dates)
#          1data/nycha/phvi-damg_developments.geojson   current development outlines (NYC Open Data)
#          1data/nycha/columbia_2011/cul_nycha_developments_2011.zip   outlines as of 2011 (Columbia; when present)
#          1data/hand/nycha_databook_*.csv, nycha_databook_parser.txt, nycha_columbia_points.csv   without the PDFs
#                                                       and the zip: what a build with them wrote, read in their place
#          2scripts/09_nycha_build.R                    this script's own parser code: without the hand-saved files,
#                                                       its md5 must equal nycha_databook_parser.txt, so any edit
#                                                       between the parser markers, even to a comment, stops such a
#                                                       build until a build with the files recommits the facts
#          1data/street_centerline/nyclion_26d/         LION: street names, nodes, community districts
#          1data/precinct_boundaries/nybb_26d, nypp_26d borough and 2026 precinct outlines
# Writes:  3edited/nycha_dev_year.rds      one row per development (TDS number) per edition it appears in
#          3edited/nycha_stated_totals.rds NYCHA's stated totals (borough pages 2016 on; introduction 2020 on)
#          3edited/nycha_developments.rds  one row per development in scope (see "Scope")
#          3edited/nycha_footprints.rds    sf, EPSG:2263: one outline per development that has one (without the
#                                          Columbia zip, only NYCHA's current outlines; 10_nycha_maps.R reads it)
#          3edited/nycha_databook_*.csv, nycha_databook_parser.txt, nycha_columbia_points.csv   with the hand-saved
#                                          files only: what the parse read, and the points inside Columbia's
#                                          outlines (copies in 1data/hand/)
#
# Choices (the author's, 2026-12-10; the P-numbers are the author's):
#   Scope   every development in an edition's alphabetical guide, or in an operating section of its data
#           pages, in any edition 2006-2025. Developments converted under PACT/RAD stay in, flagged.
#           Midblock (the author, 2026-12-25): the guide's FHA rows of 2006-2019, printed without a borough,
#           are now read, so the ten FHA groups are in the portfolio in those editions as from 2020. The 2020
#           book leaves FHA Group I (TDS 209) off its FHA page by a misprint; it counts in the 2020 portfolio
#           with blank counts (the panel's portfolio_note says so).
#   P3      the edition dated early in year Y describes the portfolio at the start of Y; a development
#           "left during Y" if it is in edition Y's guide and not in the next edition's. There is no 2017
#           edition, so a departure between the 2016 and 2018 editions is dated "2016-2017".
#   P4      dot size: total apartments in the last edition that lists the development.
#   P6      exit type: the section of the data pages that lists the development in the first edition
#           after it left the guide (converted to PACT/RAD; transferred to Triborough Preservation LLC;
#           disposed or sold; vacant for redevelopment; no longer sponsored). What happened to each
#           development that left other than by PACT/RAD, and whether its buildings were demolished, is a
#           table typed in this script from NYCHA's notes in the Data Books (and news reports where a Data
#           Book is silent on a demolition), each row with its source.
#   P7      footprint, in this order: the current outline (phvi-damg) by TDS number; Columbia's 2011
#           outline by TDS number; otherwise a point where two listed streets cross (LION), kept only if a
#           street at that crossing lies in the Data Book's community district. Not used: the consolidated
#           TDS number (a management grouping; the parent's outline can lie blocks away, as for Metro North
#           Rehab) and the tax-lot step (it placed no development; review of 2026-12-10).
#
# Every check is printed; the outputs are written only when every check with a rule passes (except the
# 3edited/nycha_databook_* and nycha_columbia_points.csv files, written as they are made so that they can be
# compared with the copies in 1data/hand/; copy them there only after a run in which every check passed).
# Run from the repo root:  Rscript 2scripts/09_nycha_build.R > 3logs/09_nycha_build.log 2>&1

library(data.table)
library(sf)
library(pdftools)

# Midblock: run from the repo root; the build makes its own folders, which git ignores.
stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
for (d in c("1data", "3edited", "3logs")) dir.create(d, showWarnings = FALSE, recursive = TRUE)
raw_dir <- "1data/nycha"
pdf_dir <- file.path(raw_dir, "data_books")
first_ed <- 2006L
last_ed <- 2025L
area_tol <- 0.25   # report only: outline area within 25% of the Data Book's total area

cat("R", R.version$major, ".", R.version$minor, " | data.table ", as.character(packageVersion("data.table")),
    " | sf ", as.character(packageVersion("sf")), " | pdftools ", as.character(packageVersion("pdftools")),
    " | run ", format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"), "\n", sep = "")

checks <- list()
check <- function(name, value, pass = NULL, note = "") {
  pass <- if (is.null(pass)) NA else length(pass) == 1 && isTRUE(pass)
  value <- if (length(value) == 1) as.character(value) else "(not one value)"
  checks[[length(checks) + 1]] <<- data.table(check = name, value = value, pass = pass, note = paste(note, collapse = " "))
  cat(sprintf("%-70s %-12s %s %s\n", name, value, ifelse(is.na(pass), "", ifelse(pass, "PASS", "FAIL")), paste(note, collapse = " ")))
}
section <- function(x) cat("\n==== ", x, " ", strrep("=", max(0, 90 - nchar(x))), "\n", sep = "")
fmt <- function(x) format(x, big.mark = ",", scientific = FALSE, trim = TRUE)
boro_code <- c(MANHATTAN = 1L, BRONX = 2L, BROOKLYN = 3L, QUEENS = 4L, "STATEN ISLAND" = 5L)

# ---- Data Book facts and Columbia points (Midblock, the author's choices of 2026-12-25 to 2026-12-27) -----
# A public build (GitHub's) has no hand-saved PDFs or Columbia zip. With them, this script parses the Data
# Books as before and writes what it read to 3edited/ (the values with their edition and page, the parse's
# counts per edition, and a fingerprint of the parser); those files are committed in 1data/hand/, and a
# build with the files checks that they still equal what it reads. Without
# the files, it reads the committed tables in place of the parse, so every step after the parse runs the
# same. The Columbia 2011 outlines are handled the same way: what is committed is one point inside each of
# Columbia's 346 outlines (rounded to 0.1 ft), never the outline itself, so both builds place a development
# alike whichever outlines NYCHA's current map holds (the author's choice of 2026-12-27). A fingerprint of
# the parser code is committed with the tables, so a build without the files stops if the parser changed
# after the tables were made.
# The build reads 20 of the hand-saved files, marked required in their list: the Data Books of 2006 to 2025 and
# the Columbia zip (the author, 2026-12-29). The older editions are listed for the record and not read.
hand <- fread("1data/hand/nycha_hand_saved.csv", colClasses = "character")
req <- hand[required == "yes"]
n_hand <- sum(file.exists(file.path(raw_dir, req$folder, req$file_name)))
if (n_hand > 0 && n_hand < nrow(req)) {
  stop(sprintf("only %d of the %d required hand-saved NYCHA files are present: copy all of them into 1data/nycha/ as listed (required = yes) in 1data/hand/nycha_hand_saved.csv, or none",
               n_hand, nrow(req)))
}
hand_present <- n_hand == nrow(req)
facts_file <- c(pages = "nycha_databook_pages.csv", guide = "nycha_databook_guide.csv",
                stated = "nycha_databook_stated.csv", parse = "nycha_databook_parse.csv",
                parser = "nycha_databook_parser.txt")
cul_points_file <- "nycha_columbia_points.csv"
na_mark <- "<NA>"
# The parser code: from the Parsers section to the end of the parse loop, line endings set aside.
parser_md5 <- function() {
  src <- readLines("2scripts/09_nycha_build.R", encoding = "UTF-8", warn = FALSE)
  a <- grep("^# ---- Parsers ", src)
  b <- grep("^  # What the parse read, written with its editions and pages", src)
  stopifnot("parser section markers not found" = length(a) == 1 && length(b) == 1 && a < b)
  f <- tempfile()
  on.exit(unlink(f))
  writeBin(charToRaw(enc2utf8(paste(src[a:b], collapse = "\n"))), f)
  unname(tools::md5sum(f))
}
write_facts <- function(dir, dp, gd, st, acct) {
  w <- function(x, f) fwrite(x, file.path(dir, f), na = na_mark, eol = "\n", quote = TRUE)   # quoted, so text with quotes reads back
  writeBin(charToRaw(paste0(parser_md5(), "\n")), file.path(dir, facts_file[["parser"]]))
  w(dp, facts_file[["pages"]])
  w(gd, facts_file[["guide"]])
  w(acct, facts_file[["parse"]])
  w(rbindlist(lapply(names(st), function(y) {
    b <- st[[y]]$by_boro
    if (nrow(b)) data.table(edition = as.integer(y), intro = st[[y]]$intro, intro_page = st[[y]]$intro_page, has_boro = TRUE, b)
    else data.table(edition = as.integer(y), intro = st[[y]]$intro, intro_page = st[[y]]$intro_page, has_boro = FALSE,
                    page = NA_integer_, boro = NA_character_, n_dev = NA_real_, cur_units = NA_real_, pop = NA_real_)
  }), use.names = TRUE), facts_file[["stated"]])
}
read_facts <- function(dir) {
  r <- function(f, int = character(), lgl = character(), dbl = character()) {
    # read.csv, not fread: fread 1.18 leaves doubled quotes inside quoted text as they are
    x <- as.data.table(utils::read.csv(file.path(dir, f), colClasses = "character", na.strings = na_mark, strip.white = FALSE,
                                       check.names = FALSE, encoding = "UTF-8", fill = FALSE))
    for (cc in intersect(int, names(x))) set(x, j = cc, value = as.integer(x[[cc]]))
    for (cc in intersect(lgl, names(x))) set(x, j = cc, value = as.logical(x[[cc]]))
    for (cc in intersect(dbl, names(x))) set(x, j = cc, value = as.numeric(x[[cc]]))
    x
  }
  dp <- r(facts_file[["pages"]], int = c("page", "col", "ed"), lgl = c("values_above", "full_op"))
  gd <- r(facts_file[["guide"]], int = c("page", "ed"))
  acct <- r(facts_file[["parse"]], int = c("ed", "pages", "no_text", "label_no_cols", "combined_pages", "pages_values_above", "tds_distinct"))
  s <- r(facts_file[["stated"]], int = c("edition", "intro", "intro_page", "page"), lgl = "has_boro", dbl = c("n_dev", "cur_units", "pop"))
  st <- lapply(split(s, by = "edition"), function(e) list(intro = e$intro[1], intro_page = e$intro_page[1],
               by_boro = if (e$has_boro[1]) e[, .(page, boro, n_dev, cur_units, pop)] else data.table()))
  list(dp = dp, gd = gd, st = st, acct = acct)
}
same_dt <- function(a, b) identical(names(a), names(b)) && nrow(a) == nrow(b) &&
  identical(unname(vapply(a, function(z) class(z)[1], "")), unname(vapply(b, function(z) class(z)[1], ""))) &&
  isTRUE(all.equal(as.data.frame(a), as.data.frame(b), check.attributes = FALSE))
diff_cols <- function(a, b) {   # for the log: the columns that differ between two tables
  if (!identical(names(a), names(b))) return(sprintf("names: %s", paste(setdiff(union(names(a), names(b)), intersect(names(a), names(b))), collapse = ",")))
  if (nrow(a) != nrow(b)) return(sprintf("rows %d vs %d", nrow(a), nrow(b)))
  d <- names(a)[vapply(names(a), function(cc) !identical(class(a[[cc]])[1], class(b[[cc]])[1]) ||
                         !isTRUE(all.equal(a[[cc]], b[[cc]], check.attributes = FALSE)), TRUE)]
  paste(vapply(d, function(cc) sprintf("%s (%s/%s)", cc, class(a[[cc]])[1], class(b[[cc]])[1]), ""), collapse = ", ")
}
same_file <- function(f) file.exists(file.path("1data/hand", f)) &&
  identical(unname(tools::md5sum(file.path("3edited", f))), unname(tools::md5sum(file.path("1data/hand", f))))
copy_note <- "if the change is intended and every other check passes, copy the 3edited/ file(s) into 1data/hand/ and commit them with the script"

# ---- Editions ------------------------------------------------------------------------------------------
section("Editions")
ddb <- hand[folder == "data_books"]
reg <- fread(file.path(raw_dir, "manifest.csv"), colClasses = "character")
eds <- ddb[as.integer(edition_year) %between% c(first_ed, last_ed) & note == ""][order(as.integer(edition_year))]
eds[, ed := as.integer(edition_year)]
check("editions used: 2006-2025 without 2017", nrow(eds), setequal(eds$ed, setdiff(first_ed:last_ed, 2017L)), "NYCHA posted no 2017 edition")
check("required hand-saved files present (Data Books 2006-2025 and Columbia zip)", sprintf("%d of %d", n_hand, nrow(req)), NULL,
      if (hand_present) "the Data Books are parsed" else "absent: the committed Data Book facts and Columbia points are read instead")
if (hand_present) check("editions registered by 08_nycha_download.R", sum(file.path("data_books", eds$file_name) %in% reg$file),
                       all(file.path("data_books", eds$file_name) %in% reg$file))
next_ed <- setNames(c(eds$ed[-1], NA_integer_), eds$ed)

# ---- Parsers -------------------------------------------------------------------------------------------
# Helpers the parsers use (inside the fingerprinted range, so a change to them changes the md5).
pad3 <- function(x) { v <- suppressWarnings(as.integer(x)); ifelse(is.na(v), NA_character_, sprintf("%03d", v)) }
num <- function(x) suppressWarnings(as.numeric(gsub("[,$%]", "", x)))
boro_names <- c("BRONX", "BROOKLYN", "MANHATTAN", "QUEENS", "STATEN ISLAND")
# Tokens of a text line: runs of words separated by single spaces; two or more spaces end a token.
toks <- function(line) {
  m <- gregexpr("\\S+(?: \\S+)*", line, perl = TRUE)[[1]]
  if (m[1] == -1) return(data.table(t = character(), s = integer(), e = integer()))
  data.table(t = regmatches(line, list(m))[[1]], s = as.integer(m), e = as.integer(m + attr(m, "match.length") - 1L))
}

# Data pages: fields are rows, developments are columns. A column is anchored by its TDS number; every
# other value is assigned to the nearest anchor, and dropped if more than half a column width away.
rx <- c(
  tds   = "^\\s*(T\\.\\s*D\\.\\s*S\\.\\s*#|TDS\\s*#)",
  ctds  = "^\\s*CONSOLIDATED\\s+T\\.?\\s*D\\.?\\s*S\\.?\\s*#",
  cur   = "^\\s*(NUMBER OF CURRENT APARTMENTS|# OF CURRENT (APARTMENTS|UNITS))",
  tot   = "^\\s*(NUMBER OF AS-BUILT APARTMENTS|TOTAL NUMBER OF (APARTMENTS|UNITS))",
  pop   = "^\\s*(POPULATION(\\s*\\(EST\\.\\))?(\\s{2,}|\\s*$)|TOTAL POPULATION)",
  resb  = "^\\s*(NUMBER OF |# OF )?RESIDENTIAL BUILDINGS",
  stor  = "^\\s*(NUMBER OF|# OF) STORIES",
  acres = "^\\s*ACRES",
  dens  = "^\\s*DENSITY",
  prog  = "^\\s*PROGRAM",
  boro  = "^\\s*BOROUGH",
  cd    = "^\\s*COMMUNITY DISTRICT",
  compl = "^\\s*COMPLETION DATE",
  loc   = "^\\s*LOCATION"
)
# Blank out a row label with spaces of the same length, so the values keep their character positions.
blank_label <- function(line, pattern) {
  m <- regexpr(pattern, line, perl = TRUE)
  if (m[1] == -1) return(line)
  paste0(substr(line, 1, m - 1), strrep(" ", attr(m, "match.length")), substr(line, m + attr(m, "match.length"), nchar(line)))
}
row_values <- function(line, anc, gap) {
  out <- rep(NA_character_, nrow(anc))
  vt <- toks(line)
  if (!nrow(vt)) return(out)
  vt[, c := (s + e) / 2]
  for (k in seq_len(nrow(vt))) {
    j <- which.min(abs(anc$c - vt$c[k]))
    if (abs(anc$c[j] - vt$c[k]) < gap / 2) out[j] <- if (is.na(out[j])) vt$t[k] else paste(out[j], vt$t[k])
  }
  out
}
no_cols <- integer(0) # pages with a T.D.S. label but no column read (set by parse_pages, checked per edition)
agg_pages <- integer(0) # pages whose TDS cells are combined entries ("082, 582", "079*"): summary rows, skipped
value_line <- function(x) grepl("^\\s", x) && grepl("\\d", x) && !grepl("[A-Z]{3,}.*#", x) # indented values, not a label
parse_pages <- function(tx) {
  no_cols <<- integer(0); agg_pages <<- integer(0)
  rbindlist(lapply(seq_along(tx), function(i) {
    L <- strsplit(tx[i], "\n")[[1]]
    it <- grep(rx[["tds"]], L)[1]
    if (is.na(it)) return(NULL)
    # A TDS cell is a number of 1-3 digits (some pages drop leading zeros, "52" for 052); on pages with an
    # explanatory note the note can follow the number on the same line, so only the number is kept.
    anc <- toks(L[it])[-1][grepl("^\\d{1,3}( |$)", t)]
    # Some 2010 pages print each row's values on the line above its label; then every row is read there.
    above <- FALSE
    if (!nrow(anc) && it > 1 && value_line(L[it - 1])) {
      anc <- toks(L[it - 1])[grepl("^\\d{1,3}( |$)", t)]
      above <- nrow(anc) > 0
    }
    anc[, `:=`(t = sub("^(\\d{1,3}).*$", "\\1", t))][, e := s + nchar(t) - 1L]
    if (!nrow(anc)) {
      # A data page has a CONSOLIDATED T.D.S. row and numbers near its TDS label; guide pages with a "TDS #"
      # header and the 2025 legend page do not. Combined entries are counted apart.
      if (grepl("\\d{3}(, \\d{3})+|\\d{3}\\*", L[it])) agg_pages <<- c(agg_pages, i)
      else if (any(grepl(rx[["ctds"]], L)) && any(grepl("\\b\\d{3}\\b", L[max(1, it - 1):min(length(L), it + 3)]))) no_cols <<- c(no_cols, i)
      return(NULL)
    }
    anc[, c := (s + e) / 2]
    gap <- if (nrow(anc) > 1) min(diff(anc$c)) else 40 # one column: a value within 20 characters of it
    res <- data.table(page = i, title = trimws(L[nzchar(trimws(L))][1]), col = seq_len(nrow(anc)), tds = pad3(anc$t), values_above = above)
    for (v in setdiff(names(rx), c("tds", "loc"))) {
      il <- grep(rx[[v]], L)[1]
      line <- if (is.na(il)) NA_character_ else if (above) { if (il > 1 && value_line(L[il - 1])) L[il - 1] else NA_character_ }
              else blank_label(L[il], rx[[v]])
      res[[v]] <- if (is.na(line)) NA_character_ else row_values(line, anc, gap)
    }
    # Bordering streets: the lines from LOCATION down to the BOROUGH row (not read on pages printed above).
    il <- grep(rx[["loc"]], L)[1]
    ib <- grep(rx[["boro"]], L)[1]
    res$location <- NA_character_
    if (!above && !is.na(il) && !is.na(ib) && ib > il) {
      parts <- lapply(il:(ib - 1), function(k) row_values(blank_label(L[k], rx[["loc"]]), anc, gap))
      res$location <- apply(do.call(cbind, parts), 1, function(x) paste(x[!is.na(x)], collapse = " | "))
    }
    res
  }))
}

# Alphabetical guide: one record per line that holds borough, TDS number and consolidated TDS number.
# Names wrap onto the lines above and below; a line belongs to the nearest record line in its block.
# The "managed by" column can run into the borough with one space ("TAYLOR STREET-WYTHE AVENUE BROOKLYN",
# 2006-2015), and a record line can end right after the consolidated TDS number.
guide_rx <- paste0("\\s(", paste(boro_names, collapse = "|"), "|VARIOUS|[A-Z]+ ?/ ?[A-Z]+)\\s{2,}(\\d{1,3})\\s+(\\d{1,3})(\\s|$)")
# Midblock (the author's OK of 2026-12-25): through 2019 the guide prints the ten FHA groups with the borough
# blank, so guide_rx misses them and they fell outside the portfolio in 2006-2019. A line guide_rx misses is
# read when its two TDS numbers are followed by the HUD project number ("NY005..."); its borough is left NA.
# A check below confirms that only FHA groups are read this way.
guide_rx_noboro <- "\\s{2,}(\\d{1,3})\\s+(\\d{1,3})\\s+NY\\d{6}"
parse_guide <- function(tx) {
  pages <- which(grepl("ALPHABETICAL GUIDE TO DEVELOPMENTS", tx))
  rbindlist(lapply(pages, function(i) {
    L <- strsplit(tx[i], "\n")[[1]]
    h <- grep("DEVELOPMENT NAME\\s+FULL DEVELOPMENT NAME", L)[1]
    if (is.na(h)) return(NULL)
    full_start <- regexpr("FULL DEVELOPMENT NAME", L[h])[1]
    body <- L[(h + 1):length(L)]
    hit <- regmatches(body, regexec(guide_rx, body))
    for (r in which(lengths(hit) == 0 & grepl(guide_rx_noboro, body))) {
      m <- regmatches(body[r], regexec(guide_rx_noboro, body[r]))[[1]]
      hit[[r]] <- c(m[1], NA_character_, m[2], m[3])   # the layout of a guide_rx match: borough NA
    }
    rec <- which(lengths(hit) > 0)
    if (!length(rec)) return(NULL)
    blank <- !nzchar(trimws(body))
    blk <- cumsum(blank)
    owner <- sapply(seq_along(body), function(k) {
      cand <- rec[blk[rec] == blk[k]]
      if (blank[k] || !length(cand)) NA_integer_ else cand[which.min(abs(cand - k))]
    })
    rbindlist(lapply(rec, function(r) {
      nm <- unlist(lapply(body[which(owner == r)], function(x) { t <- toks(x); t[s < full_start - 2, t] }))
      nm <- trimws(paste(nm, collapse = " "))
      half <- (nchar(nm) - 1) / 2 # a name printed twice ("X X"), when a wrapped line repeats it, is kept once
      if (half == round(half) && substr(nm, 1, half) == substr(nm, half + 2, nchar(nm))) nm <- substr(nm, 1, half)
      data.table(page = i, name = nm, boro = hit[[r]][2], tds = pad3(hit[[r]][3]), ctds = pad3(hit[[r]][4]))
    }))
  }))
}

# Stated counts: "N developments" in the introduction (2020 on); per-borough summary pages (2016 on).
stated <- function(tx) {
  hit <- regexpr("[0-9]{3} developments", tx[1:min(8, length(tx))], ignore.case = TRUE)
  intro <- regmatches(tx[1:min(8, length(tx))], hit)
  bp <- which(grepl("# of Developments:", tx))
  by_boro <- rbindlist(lapply(bp, function(i) {
    b <- regmatches(tx[i], regexpr(paste(boro_names, collapse = "|"), tx[i]))
    # A number may be printed with a space after its comma ("Population: 87, 903", 2023, the Bronx).
    stat <- function(lbl) num(gsub(" ", "", sub(".*?: *", "", regmatches(tx[i], regexpr(paste0(lbl, " *[0-9][0-9,]*(, [0-9]{3})?"), tx[i])))))
    data.table(page = i, boro = if (length(b)) b else NA_character_, n_dev = stat("# of Developments:"),
               cur_units = stat("# of Current (Units|Apartments):"), pop = stat("Population:"))
  }))
  list(intro = if (length(intro)) as.integer(sub(" .*", "", intro[1])) else NA_integer_,
       intro_page = if (length(intro)) which(hit > 0)[1] else NA_integer_, by_boro = by_boro)
}

# Section of a data page, from its title. Every title must be classified; an unknown one fails a check.
kind_of <- function(title) {
  t <- toupper(title)
  fcase(grepl("CONVERTED TO (PACT|RAD)", t), "converted",
        grepl("TRIBOROUGH", t), "triborough",
        grepl("VACANT", t), "vacant",
        grepl("DISPOSED|SOLD", t), "disposed",
        grepl("FORMERLY SPONSORED", t), "formerly",
        grepl("NON[- ]DEVELOPMENT PROPERTY", t), "nondev",
        grepl("NON-NYCHA", t), "nonnycha",
        grepl(paste("IN FULL OPERATION", "SPLIT MANAGED", "FEDERAL HOUSING ADMINISTRATION", "MULTI ?FAMILY HOME ?OWNERSHIP",
                    "^MIXED FINANCE DEVELOPMENTS", "PSS GRANDPARENT", sep = "|"), t), "operating",
        default = "unclassified")
}

# ---- Parse every edition ---------------------------------------------------------------------------------
section("Parse the Data Books")
pages <- list(); guides <- list(); st <- list(); acct <- list()
if (hand_present) {
  for (k in seq_len(nrow(eds))) {
    y <- eds$ed[k]
    tx <- suppressMessages(pdf_text(file.path(pdf_dir, eds$file_name[k])))
    dp <- parse_pages(tx)[, ed := y]
    acct[[k]] <- data.table(ed = y, pages = length(tx), no_text = sum(nchar(trimws(tx)) < 20), label_no_cols = length(no_cols), combined_pages = length(agg_pages), pages_values_above = uniqueN(dp$page[dp$values_above]),
                            tds_distinct = uniqueN(dp$tds))
    dp[, kind := kind_of(title)]
    dp[, full_op := grepl("IN FULL OPERATION", toupper(title)) & !grepl("NEW YORK (STATE|CITY) PUBLIC|SECTION 8 PROJECT|LLC|MIXED FINANCE", toupper(title))]
    gd <- parse_guide(tx)[, ed := y]
    pages[[k]] <- dp; guides[[k]] <- gd
    st[[as.character(y)]] <- stated(tx)
    cat(sprintf("%d  %-24s pages %3d | guide %3d | data columns %3d (distinct TDS %3d)\n",
                y, eds$file_name[k], length(tx), nrow(gd), nrow(dp), uniqueN(dp$tds)))
  }
  # What the parse read, written with its editions and pages; read back, it must reproduce the parse.
  made <- list(dp = rbindlist(pages, fill = TRUE), gd = rbindlist(guides), st = st, acct = rbindlist(acct))
  write_facts("3edited", made$dp, made$gd, made$st, made$acct)
  back <- read_facts("3edited")
  check("Data Book facts: written and read back, they reproduce the parse", "4 tables",
        same_dt(back$dp, made$dp) && same_dt(back$gd, made$gd) && same_dt(back$acct, made$acct) &&
          identical(names(back$st), names(made$st)) &&
          all(vapply(names(made$st), function(y) identical(back$st[[y]]$intro, made$st[[y]]$intro) &&
                       identical(back$st[[y]]$intro_page, made$st[[y]]$intro_page) &&
                       (nrow(made$st[[y]]$by_boro) == 0 && nrow(back$st[[y]]$by_boro) == 0 || same_dt(back$st[[y]]$by_boro, made$st[[y]]$by_boro)), TRUE)))
  cat("read back, differing columns: pages [", diff_cols(back$dp, made$dp), "] guide [", diff_cols(back$gd, made$gd),
      "] parse [", diff_cols(back$acct, made$acct), "]\n")
  have <- file.exists(file.path("1data/hand", facts_file))
  same <- vapply(facts_file, same_file, TRUE)
  check("Data Book facts: the committed copies in 1data/hand/ equal this build's", if (any(have)) sprintf("%d of %d", sum(same), length(same)) else "not committed yet",
        if (any(have)) all(same) else NULL,
        if (all(same)) "" else if (any(have)) paste("differ or absent:", paste(facts_file[!same], collapse = ", "), "--", copy_note)
        else "copy the 3edited/nycha_databook_* files into 1data/hand/ and commit them")
} else {
  missing_facts <- facts_file[!file.exists(file.path("1data/hand", facts_file))]
  if (length(missing_facts)) {
    stop("the Data Book PDFs are absent, and so are these committed Data Book facts in 1data/hand/: ", paste(missing_facts, collapse = ", "))
  }
  facts <- read_facts("1data/hand")
  check("Data Book facts (committed): editions equal those of 1data/hand/nycha_hand_saved.csv", length(facts$st),
        setequal(facts$dp$ed, eds$ed) && setequal(facts$gd$ed, eds$ed) && setequal(facts$acct$ed, eds$ed) && setequal(as.integer(names(facts$st)), eds$ed))
  check("Data Book facts (committed): distinct TDS per edition equal the parse counts", nrow(facts$acct),
        facts$dp[, .(n = uniqueN(tds)), by = ed][facts$acct, on = "ed"][, all(n == tds_distinct)])
  committed_md5 <- readLines(file.path("1data/hand", facts_file[["parser"]]), warn = FALSE)
  check("Data Book facts (committed): made by this script's parser", committed_md5, identical(committed_md5, parser_md5()),
        if (identical(committed_md5, parser_md5())) "" else "the parser changed after the facts were made: rerun with the hand-saved files and commit the new 1data/hand/ copies")
  pages <- list(facts$dp); guides <- list(facts$gd); st <- facts$st; acct <- list(facts$acct)
  cat(sprintf("read the committed Data Book facts: %s data-page columns, %s guide rows, %d editions\n", fmt(nrow(facts$dp)), fmt(nrow(facts$gd)), length(st)))
}
dp <- rbindlist(pages, fill = TRUE)
gd <- rbindlist(guides)
# Pinned: the Data Books are pinned by md5, so the fallback reads the ten FHA groups in the 13 editions of 2006-2019.
check("guide rows printed without a borough: the ten FHA groups, 2006-2019", sprintf("%d rows, %d TDS", gd[is.na(boro), .N], gd[is.na(boro), uniqueN(tds)]),
      gd[is.na(boro), .N == 130L && uniqueN(tds) == 10L && max(ed) <= 2019L && all(grepl("FHA", name))] &&
        gd[is.na(boro), .N, by = ed][, .N == 13L && all(N == 10L)])
# Borough of a data-page column: the page title names it from 2019 on ("BRONX DEVELOPMENTS IN FULL
# OPERATION"); otherwise the BOROUGH row; otherwise the guide.
dp[, tboro := sub(paste0("^(", paste(boro_names, collapse = "|"), ") .*"), "\\1", toupper(title))]
dp[!tboro %in% boro_names, tboro := NA_character_]
dp <- merge(dp, unique(gd, by = c("ed", "tds"))[, .(ed, tds, gboro = boro)], by = c("ed", "tds"), all.x = TRUE)
dp[, b := fcoalesce(tboro, fifelse(toupper(trimws(boro)) %in% boro_names, toupper(trimws(boro)), NA_character_), gboro)]

section("Parse checks by edition")
acct <- rbindlist(acct)
pops <- unlist(lapply(st, function(e) if (nrow(e$by_boro)) e$by_boro$pop))
check("stated borough populations: each read as at least 1,000", sprintf("%d of %d", sum(pops >= 1000, na.rm = TRUE), length(pops)),
      length(pops) > 0 && all(!is.na(pops) & pops >= 1000), "a misread figure (\"87, 903\" read as 87) falls below")
acct[, change := tds_distinct - shift(tds_distinct)]
print(acct, class = FALSE)
check("pages with a T.D.S. label but no column read (all editions)", sum(acct$label_no_cols), all(acct$label_no_cols == 0),
      paste(acct[label_no_cols > 0, paste(ed, label_no_cols)], collapse = " | "))
titles <- unique(dp[, .(kind, full_op, title = toupper(gsub("\\s+", " ", title)))])[order(kind, title)]
cat("\nSection titles and their class (every edition):\n")
print(titles, nrows = 200, class = FALSE)
check("every data-page title is classified", titles[kind == "unclassified", .N], titles[kind == "unclassified", .N] == 0,
      paste(titles[kind == "unclassified", title], collapse = " | "))
# Borough-page totals that differ from the sum of the book's own listings (2016, 2018: split-managed
# developments counted differently; 2020 Brooklyn: 231 units). These get a tolerance of 2 developments and
# 1% of units, and every gap is printed; every other borough total must match exactly.
loose <- function(y, bb) y %in% c(2016L, 2018L) || (y == 2020L && bb == "BROOKLYN")
for (y in eds$ed) {
  g <- gd[ed == y]
  # A TDS number may appear twice only as two names of one development (Red Hook II = Red Hook West):
  # same borough and same consolidated TDS number.
  dup <- g[tds %in% g[duplicated(tds), tds]]
  alias_ok <- nrow(dup) == 0 || dup[, uniqueN(paste(boro, ctds)) == 1, by = tds][, all(V1)]
  check(sprintf("%d guide: a repeated TDS is only a second name", y), uniqueN(dup$tds), alias_ok,
        if (nrow(dup)) paste(unique(dup$name), collapse = " / ") else "")
  check(sprintf("%d guide: every record has a name", y), sum(g$name == ""), all(g$name != ""))
  nondev <- dp[ed == y & kind == "nondev", uniqueN(tds)]
  s <- st[[as.character(y)]]
  if (!is.na(s$intro)) {
    check(sprintf("%d guide minus non-development property = stated count", y), uniqueN(g$tds) - nondev, uniqueN(g$tds) - nondev == s$intro,
          sprintf("stated %d", s$intro))
  }
  # Parse completeness, both ways: every guide development has a data-page column, and every
  # full-operation column is in the guide.
  miss <- setdiff(g$tds, dp[ed == y, tds])
  check(sprintf("%d: every guide development is on the data pages", y), length(miss), length(miss) == 0, paste(miss, collapse = " "))
  fo <- unique(dp[ed == y & full_op == TRUE], by = "tds")
  fo_ng <- setdiff(fo$tds, g$tds)
  check(sprintf("%d: every full-operation development is in the guide", y), length(fo_ng), length(fo_ng) == 0, paste(fo_ng, collapse = " "))
  check(sprintf("%d: full-operation developments read, each with current units", y), sum(!is.na(num(fo$cur))),
        nrow(fo) > 0 && all(!is.na(num(fo$cur))), sprintf("of %d", nrow(fo)))
  if (y >= 2016L) {
    check(sprintf("%d: five borough summary pages", y), nrow(s$by_boro), nrow(s$by_boro) == 5L)
    for (bb in boro_names) {
      sb <- s$by_boro[boro == bb]
      fb <- fo[b == bb]
      u <- sum(num(fb$cur), na.rm = TRUE)
      same <- nrow(sb) == 1 && nrow(fb) == sb$n_dev && (is.na(sb$cur_units) || u == sb$cur_units)
      near <- nrow(sb) == 1 && abs(nrow(fb) - sb$n_dev) <= 2 && (is.na(sb$cur_units) || abs(u - sb$cur_units) <= 0.01 * sb$cur_units)
      check(sprintf("%d %s: developments, units vs the borough page", y, bb), sprintf("%d, %s", nrow(fb), fmt(u)),
            if (loose(y, bb)) near else same,
            sprintf("stated %s, %s%s", sb$n_dev, fmt(sb$cur_units), if (!same) "  (differs; NYCHA's summary, documented)" else ""))
    }
  } else {
    check(sprintf("%d: no borough summary pages (2006-2015 give a table by program, not parsed)", y), nrow(fo))
  }
}

# ---- Panel: one row per development per edition ------------------------------------------------------
section("Panel: development x edition")
# One data-page column per development and edition: full-operation pages first, then other operating
# sections, then the rest (a development can be listed in two sections of one edition).
dp[, rank := fcase(full_op, 1L, kind == "operating", 2L, kind == "nondev", 3L, kind == "nonnycha", 4L, kind == "converted", 5L,
                   kind == "triborough", 6L, kind == "vacant", 7L, kind == "formerly", 8L, default = 9L)]
best <- dp[order(ed, tds, rank, page, col)][, .SD[1], by = .(ed, tds)]
gname <- gd[, .(name = name[1], aliases = paste(unique(name), collapse = " / "), ctds_g = ctds[1]), by = .(ed, tds)]
dev_year <- merge(best[, .(ed, tds, section = title, page, kind, full_op, boro = b, ctds_d = pad3(ctds),
                           apts_current = num(cur), apts_total = num(tot), residents = num(pop))],
                  gname, by = c("ed", "tds"), all = TRUE)
dev_year[, in_guide := !is.na(name)]
check("panel: every guide row has a data-page row", sum(dev_year$in_guide & is.na(dev_year$kind)), !any(dev_year$in_guide & is.na(dev_year$kind)))
check("panel: rows (development x edition)", nrow(dev_year))
check("panel: one row per development and edition", sum(duplicated(dev_year[, .(ed, tds)])), !anyDuplicated(dev_year[, .(ed, tds)]))
# Column alignment in every edition: the consolidated TDS number read from the data page must equal the
# guide's. A value assigned to the wrong column would break this.
# In 2009-2015 the guide gives eight developments the TDS number of the development that manages them
# (Todt Hill 042 under Berry 052), while their data pages give their own consolidation: a difference in
# NYCHA's books, the same in every edition. A column shift would hit other developments, so any mismatch
# outside these eight fails.
guide_mgr <- c("042", "096", "103", "125", "160", "224", "329", "344")
al <- dev_year[in_guide == TRUE & !is.na(ctds_d) & !is.na(ctds_g)]
mis <- al[ctds_d != ctds_g]
check("panel: consolidated TDS on the data page = the guide's (eight known exceptions)", nrow(mis), all(mis$tds %in% guide_mgr),
      sprintf("%d compared; exceptions in %d rows; other: %s", nrow(al), mis[tds %in% guide_mgr, .N],
              paste(mis[!tds %in% guide_mgr, paste0(ed, ":", tds)], collapse = " ")))
stab <- dev_year[!is.na(apts_total) & kind %in% c("operating", "nondev"), .(lo = min(apts_total), hi = max(apts_total)), by = tds]
check("panel: total apartments moving more than 5% across editions (report)", stab[hi > 1.05 * lo, .N], NULL,
      paste(head(stab[hi > 1.05 * lo, paste0(tds, " ", lo, "-", hi)], 15), collapse = " | "))
# In NYCHA's portfolio in an edition: in the guide and listed in an operating section. A guide entry can
# point to a departed section (Fabria, Metro North and Randolph in 2016: "formerly sponsored"). One exception,
# below: FHA Group I (209) in 2020.
dev_year[, in_portfolio := in_guide & kind %in% c("operating", "nondev")]
dev_year[, portfolio_note := NA_character_]
# Midblock (the author, 2026-12-25): the 2020 book's first FHA page (PDF p72) leaves out FHA Group I (TDS 209);
# its third column carries Group III's ID rows over Group IV's figures. So Group I is read only from the disposed
# portion of the FHA houses (PDF p199), whose figures are the houses disposed of. Group I is in the 2020 guide and
# listed as operating in 2019 and 2021, so it counts in the 2020 portfolio, with its 2020 counts blank: the book
# prints none for the houses still held.
fha_2020 <- dev_year[ed == 2020L & tds == "209"]
check("2020 misprint: FHA Group I (209) read only from the disposed-portion page", sprintf("%s, p%s", fha_2020$kind, fha_2020$page),
      nrow(fha_2020) == 1 && identical(fha_2020$kind, "disposed") && isTRUE(fha_2020$in_guide) &&
        dev_year[tds == "209" & ed %in% c(2019L, 2021L), .N == 2L && all(in_portfolio)])
dev_year[ed == 2020L & tds == "209", `:=`(in_portfolio = TRUE, apts_current = NA_real_, apts_total = NA_real_, residents = NA_real_,
  portfolio_note = "counted although read only from the disposed-portion page (p199): the 2020 book leaves it off its FHA page by a misprint (p72); counts blank")]

# ---- The 2025 table on Open Data against the 2025 parse --------------------------------------------------
section("2025 Data Book table (Open Data) against the 2025 PDF")
book <- fread(file.path(raw_dir, "evjd-dqpz_data_book.csv"), colClasses = "character")
book[, tds := pad3(tds_)]
check("2025 table: rows without a TDS number (cannot be keyed; left out)", sum(is.na(book$tds)), NULL,
      paste(book[is.na(tds), development], collapse = " | "))
book <- book[!is.na(tds)]
p25 <- dev_year[ed == 2025L]
check("2025 table: every TDS is on the 2025 data pages", sum(!book$tds %in% p25$tds), all(book$tds %in% p25$tds))
cmp <- merge(book[, .(tds, t_tab = num(total_number_of_apartments), p_tab = num(total_population))],
             p25[, .(tds, t_pdf = apts_total, p_pdf = residents)], by = "tds")
check("2025 table: TDS unique", sum(duplicated(book$tds)), !anyDuplicated(book$tds))
g25 <- dev_year[ed == 2025L & in_guide == TRUE, tds]
check("2025 guide: every development in the table", length(setdiff(g25, book$tds)), all(g25 %in% book$tds), paste(setdiff(g25, book$tds), collapse = " "))
check("2025 PDF: total apartments read for every shared TDS", sum(is.na(cmp$t_pdf)), !anyNA(cmp$t_pdf))
check("2025 table vs PDF: total apartments equal", sum(cmp$t_tab != cmp$t_pdf, na.rm = TRUE), all(cmp$t_tab == cmp$t_pdf, na.rm = TRUE),
      sprintf("of %d shared TDS", nrow(cmp)))
# The table's populations for converted (PACT/RAD) developments were updated after January 2025; the rest
# must equal the PDF.
conv25 <- book[rad_transferred_date != "", tds]
check("2025 PDF: residents read where the table has them (not converted)", cmp[!tds %in% conv25 & !is.na(p_tab), sum(is.na(p_pdf))],
      cmp[!tds %in% conv25 & !is.na(p_tab), !anyNA(p_pdf)])
check("2025 table vs PDF: residents equal (not converted)", cmp[!tds %in% conv25, sum(p_tab != p_pdf, na.rm = TRUE)],
      cmp[!tds %in% conv25, all(p_tab == p_pdf, na.rm = TRUE)])
check("2025 table vs PDF: residents differ (converted; the table was updated later)", cmp[tds %in% conv25, sum(p_tab != p_pdf, na.rm = TRUE)])

# ---- Scope ---------------------------------------------------------------------------------------------
section("Scope: developments in a guide or an operating section, 2006-2025")
scope <- dev_year[in_guide == TRUE | kind %in% c("operating", "nondev", "nonnycha"), unique(tds)]
dev_year[, in_scope := tds %in% scope]
check("developments in scope", length(scope))
check("of them, in the 2025 guide (NYCHA's portfolio, January 2025)", sum(scope %in% dev_year[ed == 2025L & in_guide == TRUE, tds]))

# ---- Exits ---------------------------------------------------------------------------------------------
section("Exits (P3, P6)")
# Last edition listing the development as NYCHA's: in an operating section (in or out of the guide: MHOP
# homes stayed in their data-page section after leaving the guide) or as vacant and scheduled for
# redevelopment (NYCHA still held Prospect Plaza and Fabria while vacant). A guide entry alone does not
# count: the 2016 guide lists Fabria again, pointing to "formerly sponsored".
last_guide <- dev_year[in_scope == TRUE & in_guide == TRUE, .(last_guide = max(ed)), by = tds]
last_op <- dev_year[in_scope == TRUE & kind %in% c("operating", "nondev", "nonnycha", "vacant"), .(last_op = max(ed)), by = tds]
ex <- merge(data.table(tds = scope), last_guide, by = "tds", all.x = TRUE)
ex <- merge(ex, last_op, by = "tds", all.x = TRUE)
ex[, last_in := fcoalesce(last_op, last_guide)]
ex <- ex[last_in < last_ed]
ex[, nxt := next_ed[as.character(last_in)]]
# The section that lists the development in the first later edition where it is out of the operating
# sections; a development that still sits in an operating section without being in the guide is "operating".
after <- dev_year[ex[, .(tds, nxt)], on = .(tds), nomatch = NULL][ed >= nxt][order(tds, ed)]
first_after <- after[, .SD[1], by = tds][, .(tds, ex_ed = ed, ex_kind = kind, ex_section = section, ex_page = page)]
ex <- merge(ex, first_after, by = "tds", all.x = TRUE)
rad <- book[rad_transferred_date != "", .(tds, rad_date = as.Date(substr(rad_transferred_date, 1, 10), format = "%Y-%m-%d"))]
ex <- merge(ex, rad, by = "tds", all.x = TRUE)
ex[!is.na(rad_date), ex_kind := "converted"]
ex[, exit_type := fcase(ex_kind == "converted", "converted to PACT/RAD",
                        ex_kind == "triborough", "transferred to Triborough Preservation LLC (Section 8)",
                        ex_kind == "disposed", "disposed or sold",
                        ex_kind == "vacant", "vacated for redevelopment",
                        ex_kind == "formerly", "no longer NYCHA-sponsored",
                        default = "unknown")]
# Gaps between editions (no 2017 edition): a departure between two editions more than a year apart is
# dated by the span.
ex[, exit_period := fifelse(nxt - last_in > 1L, paste0(last_in, "-", nxt - 1L), as.character(last_in))]
ex[, exit_source := fifelse(is.na(ex_ed), NA_character_, sprintf("Data Book %d, section \"%s\", PDF page %d", ex_ed, ex_section, ex_page))]
ex[!is.na(rad_date), exit_source := paste0(fcoalesce(exit_source, ""), fifelse(is.na(exit_source), "", "; "),
                                           "PACT/RAD transfer date in the 2025 Data Book table (evjd-dqpz): ", rad_date)]
name_of <- function(id) {
  n <- dev_year[tds == id & in_guide == TRUE][order(-ed), name][1]
  if (is.na(n)) book[tds == id, development][1] else n
}
ex[, name := vapply(tds, name_of, "")]

# What happened to each development that left other than by a PACT/RAD conversion: NYCHA's notes in the
# Data Books, and news reports where a Data Book is silent on a demolition (P6). Read by hand, 2026-12-10.
# demolished: yes / partly / no (the note says the buildings were rehabilitated) / not stated.
gone <- rbindlist(list(
  list("013", "2006-12-28", "Title to most of the development transferred to the Markham Gardens Tenants Housing Development Fund Company, Inc., for redevelopment (290 units planned); the two-story buildings knocked down in 2007", "yes",
       "Data Book 2008, PDF p. 141 (transfer); New York Times, 2010-02-05 (two-story buildings knocked down in 2007; https://cpi.stanford.edu/_media/pdf/journalism/2.05.10%20New%20York.html); NYCHA Markham Gardens press release (rebuilt 2008-2012; https://www.nyc.gov/assets/nycha/downloads/pdf/nycha-markham-gardens-press-release.pdf)"),
  list("244", "2014", "Vacated in 2003; one of four towers demolished in 2005, the other three in 2014; land ground-leased for new construction as Prospect Plaza Phase I (2014-06-26) and Phase II (2014-12-22)", "yes",
       "Data Book 2006, PDF p. 59 (vacant, scheduled for redevelopment); Data Book 2015, PDF p. 65 (ground leases); NYCHA press release, 2011 (vacated 2003, one tower demolished 2005; https://www.nyc.gov/site/nycha/about/press/pr-2011/NYCHA-HPD-Combine-Affordable-Rental-Units.page); New York Times, 2010-02-05 (first full demolition of a NYCHA high-rise complex); City Limits, 2014-03-06 (demolition under way; https://citylimits.org/2014/03/06/details-delayed-for-long-stalled-nycha-project/)"),
  list("278", "2013-12-23", "22 tenement buildings on the south side of West 114th Street conveyed to Trinity West Harlem Phase One HDFC for a historic rehabilitation", "no", "Data Book 2015, PDF p. 65"),
  list("317", "2009-07-17", "Long-term ground lease to Phipps Houses and Urban Builders Collaborative; the East 102nd Street buildings demolished and replaced by two nine-story buildings (259 units); the East 100th Street buildings rehabilitated (81 units)", "partly", "Data Book 2015, PDF p. 65"),
  list("320", "2007-06-28", "99-year ground lease to the Fabria Houses Housing Development Fund Corporation; the three original buildings rehabilitated and two new buildings built", "no", "Data Book 2015, PDF p. 65"),
  list("372", "2011-06-01", "Disposed", "not stated", "Data Book 2015, PDF p. 66 ('Franklin Ave MHOP I & III which were disposed on June 1, 2011')"),
  list("397", "2011-06-01", "Disposed", "not stated", "Data Book 2015, PDF p. 66 ('Franklin Ave MHOP I & III which were disposed on June 1, 2011')"),
  list("373", "2008-12-01", "Sold to the Plaza off the Park Housing Development Fund Corporation", "not stated", "Data Book 2009, PDF p. 62"),
  list("387", "2008-12-01", "Sold to the Jennings Terrace Gardens Housing Development Fund Corporation", "not stated", "Data Book 2009, PDF p. 62"),
  list("374", "not stated", "Listed as disposed", "not stated", "Data Book 2011, 'Disposed Developments', PDF p. 135"),
  list("376", "not stated", "Listed as disposed", "not stated", "Data Book 2011, 'Disposed Developments', PDF p. 135"),
  list("299", "not stated", "Listed as disposed (University Avenue Consolidated)", "not stated", "Data Book 2011, 'Disposed Developments', PDF p. 136"),
  list("300", "not stated", "Listed as disposed (University Avenue Consolidated)", "not stated", "Data Book 2011, 'Disposed Developments', PDF p. 136"),
  list("301", "not stated", "Listed as disposed (University Avenue Consolidated)", "not stated", "Data Book 2011, 'Disposed Developments', PDF p. 136"),
  list("349", "not stated", "Listed as disposed (University Avenue Consolidated)", "not stated", "Data Book 2011, 'Disposed Developments', PDF p. 134"),
  list("350", "not stated", "Listed as disposed (University Avenue Consolidated)", "not stated", "Data Book 2011, 'Disposed Developments', PDF p. 135"),
  list("200", "not stated", "Listed as disposed", "not stated", "Data Book 2018, 'Disposed Developments', PDF p. 219")
))
setnames(gone, c("tds", "event_date", "what_happened", "demolished", "event_source"))
gone <- rbind(gone, data.table(
  tds = c("255", "257", "259", "318", "319", "322"), event_date = "2014-12-22",
  what_happened = "Contributed with five other Project-Based Section 8 developments to Triborough Preservation LLC, a joint venture of NYCHA, L&M Development, Preservation Partners and PDP, to fund full rehabilitation",
  demolished = "no", event_source = "Data Book 2015, PDF p. 138"))
ex <- merge(ex, gone, by = "tds", all.x = TRUE)
ex[exit_type == "converted to PACT/RAD", `:=`(
  event_date = as.character(rad_date), demolished = "no", event_source = exit_source,
  what_happened = "Converted to PACT/RAD: private management and Project-Based Section 8; the buildings stay")]
check("exits: developments that left for good", nrow(ex))
check("exits: every exit has a type", sum(ex$exit_type == "unknown"), all(ex$exit_type != "unknown"),
      paste(ex[exit_type == "unknown", paste(tds, name)], collapse = " | "))
check("exits: every exit other than PACT/RAD is in the hand table", sum(is.na(ex$what_happened)), !anyNA(ex$what_happened),
      paste(ex[is.na(what_happened), paste(tds, name)], collapse = " | "))
check("exits: every hand-table row is an exit", sum(!gone$tds %in% ex$tds), all(gone$tds %in% ex$tds))
check("exits: every exit has a source", sum(is.na(ex$event_source)), !anyNA(ex$event_source))
print(ex[, .N, by = exit_type][order(-N)], class = FALSE)
print(ex[, .N, by = demolished][order(-N)], class = FALSE)
cat("\nExits other than PACT/RAD conversions:\n")
print(ex[exit_type != "converted to PACT/RAD", .(tds, name, exit_period, event_date, demolished, exit_type)][order(exit_period)],
      nrows = 100, class = FALSE)

# ---- One row per development --------------------------------------------------------------------------
section("Developments: attributes")
# For fields the 2025 table lacks: each field's latest non-missing value on the data pages (operating
# sections first within an edition). Pages of departed developments often omit rows that earlier
# editions printed (Metro North Rehab's streets).
dp_s <- dp[tds %in% scope][order(tds, -ed, rank, page, col)]
latest <- function(field) {
  v <- dp_s[!is.na(get(field)) & nzchar(trimws(get(field))), .(val = get(field)[1]), by = tds]
  setnames(v, "val", field)
}
last_col <- Reduce(function(a, b) merge(a, b, by = "tds", all = TRUE),
                   list(dp_s[, .(ed = ed[1]), by = tds], latest("b"), latest("ctds"), latest("compl"), latest("resb"),
                        latest("stor"), latest("acres"), latest("dens"), latest("prog"), latest("cd"), latest("location")))
# Completion dates come as 11/09/51, 7/31/1973, 03-31-1988 or "SEPTEMBER, 2000". A two-digit year is
# 19yy, or 20yy if 05 or below: every development opened between 1936 and 2005 (2025 table).
parse_day <- function(x) {
  x <- trimws(gsub("-", "/", x))
  d <- as.Date(rep(NA_character_, length(x)))
  four <- grepl("^\\d{1,2}/\\d{1,2}/\\d{4}$", x)
  d[four] <- as.Date(x[four], "%m/%d/%Y")
  two <- grepl("^\\d{1,2}/\\d{1,2}/\\d{2}$", x)
  yy <- as.integer(sub(".*/", "", x[two]))
  d[two] <- as.Date(paste0(sub("/\\d{2}$", "/", x[two]), ifelse(yy <= 5, 2000L + yy, 1900L + yy)), "%m/%d/%Y")
  months <- c("JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE", "JULY", "AUGUST", "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER")
  mon <- grepl("^[A-Z]+, \\d{4}$", toupper(x)) & sub(",.*", "", toupper(x)) %in% months # no locale needed
  d[mon] <- as.Date(sprintf("%s-%02d-01", sub(".*, ", "", x[mon]), match(sub(",.*", "", toupper(x[mon])), months)))
  d
}
dev <- data.table(tds = scope)
dev <- merge(dev, book[, .(tds, b_name = development, b_boro = borough, b_ctds = pad3(consolidated_tds_), b_compl = as.Date(substr(completion_date, 1, 10), format = "%Y-%m-%d"),
                           b_resb = num(number_of_residential_bldgs), b_stor = number_of_stories, b_acres = num(acres), b_area = num(total_area_sq_ft),
                           b_cd = num(community_distirct), b_prog = program, senior = senior_development, private_mgmt = private_management,
                           b_dens = num(density), b_rad = as.Date(substr(rad_transferred_date, 1, 10), format = "%Y-%m-%d"),
                           b_loc = paste(location_street_a, location_street_b, location_street_c, location_street_d, sep = " | "))],
             by = "tds", all.x = TRUE)
dev <- merge(dev, last_col[, .(tds, l_ed = ed, l_boro = b, l_ctds = pad3(ctds), l_compl = parse_day(compl), l_resb = num(resb), l_stor = stor,
                               l_acres = num(acres), l_dens = num(dens), l_prog = prog, l_cd = num(sub(".*?(\\d+)\\D*$", "\\1", cd)),
                               l_loc = location)], by = "tds", all.x = TRUE)
guide_last <- merge(dev_year[in_guide == TRUE][order(tds, -ed)][, .SD[1], by = tds][, .(tds, g_ed = ed, g_name = name, aliases, g_ctds = ctds_g)],
                    unique(gd[, .(tds, g_ed = ed, g_boro = boro)], by = c("tds", "g_ed")), by = c("tds", "g_ed"), all.x = TRUE)
dev <- merge(dev, guide_last, by = "tds", all.x = TRUE)
size <- dev_year[in_scope == TRUE & !is.na(apts_total)][order(tds, -ed)][, .SD[1], by = tds][, .(tds, apartments = apts_total, apartments_edition = ed)]
resid <- dev_year[in_scope == TRUE & !is.na(residents)][order(tds, -ed)][, .SD[1], by = tds][, .(tds, residents, residents_edition = ed)]
dev <- merge(merge(dev, size, by = "tds", all.x = TRUE), resid, by = "tds", all.x = TRUE)
span <- dev_year[in_scope == TRUE & (in_guide == TRUE | kind %in% c("operating", "nondev", "nonnycha")), .(first_edition = min(ed), last_edition = max(ed)), by = tds]
dev <- merge(dev, span, by = "tds", all.x = TRUE)
dev[, `:=`(
  name = fcoalesce(b_name, g_name), borough = fcoalesce(b_boro, l_boro, g_boro), ctds = fcoalesce(b_ctds, g_ctds, l_ctds),
  opened = fcoalesce(b_compl, l_compl), res_buildings = fcoalesce(b_resb, l_resb), stories = fcoalesce(b_stor, l_stor),
  acres = fcoalesce(b_acres, l_acres), density = fcoalesce(b_dens, l_dens), program = fcoalesce(b_prog, l_prog),
  community_district = fcoalesce(b_cd, l_cd),
  streets = fifelse(!is.na(b_loc), gsub("( \\| )+$", "", b_loc), l_loc))]
dev[, area_sqft := fcoalesce(b_area, acres * 43560)]
dev <- merge(dev, ex[, .(tds, exit_period, exit_type, event_date, what_happened, demolished, event_source, x_rad = rad_date)], by = "tds", all.x = TRUE)
# The PACT/RAD date for every development the 2025 table dates, including the nine converted during 2025,
# after the January 2025 book (still in its guide).
dev[, rad_date := fcoalesce(x_rad, b_rad)]
check("PACT/RAD: every dated table row lands on a development", sum(!rad$tds %in% dev$tds), all(rad$tds %in% dev$tds))
check("PACT/RAD: converted during 2025 (in the January 2025 guide)", dev[!is.na(rad_date) & is.na(exit_type), .N], NULL,
      paste(dev[!is.na(rad_date) & is.na(exit_type), paste(tds, rad_date)], collapse = " "))
# Status in January 2025, from the 2025 edition: the guide's operating developments are NYCHA public
# housing; non-development property and NYCHA's "Mixed Finance/Non-NYCHA Developments" (new buildings by
# private partners, e.g. on the Prospect Plaza site) are kept apart.
k25 <- dev_year[ed == last_ed, .(tds, k25 = kind, g25 = in_guide)]
dev <- merge(dev, k25, by = "tds", all.x = TRUE)
dev[, status := fcase(!is.na(exit_type), exit_type,
                      g25 == TRUE & k25 == "operating", "NYCHA public housing (2025)",
                      g25 == TRUE & k25 == "nondev", "NYCHA non-development property (2025)",
                      k25 == "nonnycha", "non-NYCHA mixed-finance development (2025)",
                      default = "unclassified")]
check("developments: every status classified", dev[status == "unclassified", .N], dev[status == "unclassified", .N] == 0,
      paste(dev[status == "unclassified", tds], collapse = " "))
# Age: from opening to the end of 2025, or, for a development that left other than by PACT/RAD (whose
# buildings stay), to its event date (or the end of its last year listed).
dev[, age_end := fifelse(!is.na(exit_type) & exit_type != "converted to PACT/RAD",
                         fcoalesce(as.Date(event_date, format = "%Y-%m-%d"),
                                   as.Date(sprintf("%s-12-31", substr(exit_period, nchar(exit_period) - 3, nchar(exit_period))), format = "%Y-%m-%d")),
                         as.Date("2025-12-31"))]
dev[, years_open_2025 := round(as.numeric(as.Date("2025-12-31") - opened) / 365.25, 1)]
dev[, years_open_at_end := round(as.numeric(age_end - opened) / 365.25, 1)]
check("developments: rows", nrow(dev), nrow(dev) == length(scope))
check("developments: with a name", sum(!is.na(dev$name) & dev$name != ""), all(!is.na(dev$name) & dev$name != ""))
check("developments: with a borough", sum(!is.na(dev$borough)), all(!is.na(dev$borough)))
check("developments: with an opening (completion) date", sum(!is.na(dev$opened)), NULL, sprintf("of %d", nrow(dev)))
check("developments: opening dates within 1934-2025", sum(!is.na(dev$opened) & !between(year(dev$opened), 1934, 2025)),
      all(is.na(dev$opened) | between(year(dev$opened), 1934, 2025)))
check("developments: with apartments", sum(!is.na(dev$apartments)), NULL, sprintf("of %d", nrow(dev)))
print(dev[, .(developments = .N, apartments = sum(apartments, na.rm = TRUE)), by = status][order(-developments)], class = FALSE)

# ---- Footprints (P7) ---------------------------------------------------------------------------------------
section("Footprints and points (P7)")
cur_poly <- st_transform(st_read(file.path(raw_dir, "phvi-damg_developments.geojson"), quiet = TRUE), 2263)
cur_poly$tds <- pad3(cur_poly$tds_num)
check("current outlines: TDS unique", sum(duplicated(cur_poly$tds)), !anyDuplicated(cur_poly$tds))
if (hand_present) {
  tmp <- tempfile("cul_")
  unzip(file.path(raw_dir, "columbia_2011/cul_nycha_developments_2011.zip"), exdir = tmp)
  cul <- st_read(list.files(tmp, "\\.gpkg$", recursive = TRUE, full.names = TRUE)[1], quiet = TRUE)
  cul$tds <- pad3(cul$TDS_NUM)
  unlink(tmp, recursive = TRUE)
  check("Columbia 2011 outlines: TDS unique", sum(duplicated(cul$tds)), !anyDuplicated(cul$tds))
  # One point inside each outline, rounded to 0.1 ft; written for the copy in 1data/hand/.
  g_cul <- st_geometry(st_cast(st_make_valid(cul), "MULTIPOLYGON"))
  xy_cul <- st_coordinates(st_point_on_surface(g_cul))
  stopifnot("a Columbia outline gave no point" = length(g_cul) == nrow(cul) && nrow(xy_cul) == nrow(cul))
  cul_pts <- data.table(tds = cul$tds, x = round(xy_cul[, 1], 1), y = round(xy_cul[, 2], 1))[order(tds)]
  fwrite(cul_pts, file.path("3edited", cul_points_file), eol = "\n")
  cul_have <- file.exists(file.path("1data/hand", cul_points_file))
  check("Columbia points: the committed copy in 1data/hand/ equals this build's",
        if (cul_have) same_file(cul_points_file) else "not committed yet", if (cul_have) same_file(cul_points_file) else NULL,
        sprintf("one point for each of the %d outlines%s", nrow(cul_pts),
                if (!cul_have) "; copy it into 1data/hand/ and commit it" else if (!same_file(cul_points_file)) paste(";", copy_note) else ""))
} else {
  if (!file.exists(file.path("1data/hand", cul_points_file))) {
    stop("the Columbia zip is absent, and so are the committed Columbia points (1data/hand/", cul_points_file, ")")
  }
  cul_pts <- fread(file.path("1data/hand", cul_points_file), colClasses = c(tds = "character", x = "numeric", y = "numeric"))
  check("Columbia points (committed): one per outline, TDS unique", nrow(cul_pts), nrow(cul_pts) == 346L && !anyDuplicated(cul_pts$tds),
        "346 outlines in the catalog record")
}

geom <- vector("list", nrow(dev))
dev[, fp_source := NA_character_]
take <- function(keys, src, label) {
  idx <- which(is.na(dev$fp_source) & !is.na(keys) & keys %in% src$tds)
  g <- st_geometry(st_cast(st_make_valid(src), "MULTIPOLYGON"))
  stopifnot("an outline was split or dropped by st_cast" = length(g) == nrow(src))
  for (i in idx) geom[[i]] <<- g[[match(keys[i], src$tds)]]
  set(dev, idx, "fp_source", label)
  length(idx)
}
n_cur <- take(dev$tds, cur_poly, "current outline (phvi-damg)")
if (hand_present) {
  n_cul <- take(dev$tds, cul, "Columbia 2011 outline")
} else {   # the committed point stands in for the outline; its position is set below
  idx_cul <- which(is.na(dev$fp_source) & dev$tds %in% cul_pts$tds)
  set(dev, idx_cul, "fp_source", "Columbia 2011 outline")
  n_cul <- length(idx_cul)
}
cat(sprintf("outlines by TDS number: current %d, Columbia 2011 %d\n", n_cur, n_cul))
check("current outlines: every one matches a development in scope", sum(!cur_poly$tds %in% dev$tds), all(cur_poly$tds %in% dev$tds))
if (hand_present) check("Columbia 2011 outlines matching no development in scope (report)", sum(!cul$tds %in% dev$tds), NULL,
                       paste(cul$tds[!cul$tds %in% dev$tds], cul$DEVELOPMEN[!cul$tds %in% dev$tds], collapse = " | "))

# The tax-lot step of the amended P7 (NYCHA-owned PLUTO lots matched by bordering streets) is not run: in
# testing it placed no development once Columbia's 2011 outlines were in, and the matching rule it needed
# differed from the approved one (2026-12-10 review). The lot files stay registered in 1data/nycha/.
cat("without an outline after the outline files:", sum(is.na(dev$fp_source)), "\n")
gdb <- list.files("1data/street_centerline/nyclion_26d", pattern = "\\.gdb$", recursive = TRUE, include.dirs = TRUE, full.names = TRUE)
stopifnot("LION geodatabase not found (run 01_download.R once)" = length(gdb) == 1)

# A point where two listed streets cross, for those still without an outline (amended P7).
dev[, pt_x := NA_real_][, pt_y := NA_real_]
rest2 <- which(is.na(dev$fp_source) & !is.na(dev$streets) & dev$borough %in% boro_names)
if (length(rest2)) {
  nodes <- st_transform(st_read(gdb, layer = "node", quiet = TRUE), 2263)
  # LION's node names are abbreviated like the Data Book's ("W 114 ST", "RICHMOND TER", "BCH 58 ST"), so
  # the Data Book's street names are brought to that form, not to the segment names' full form.
  abbr_street <- function(x) {
    x <- toupper(trimws(x)); x <- gsub("'", "", x); x <- gsub("\\bSAINT\\b", "ST", x)
    x <- gsub("^EAST ", "E ", x); x <- gsub("^WEST ", "W ", x); x <- gsub("^B (\\d)", "BCH \\1", x)
    x <- gsub("(\\d+)(ST|ND|RD|TH)\\b", "\\1", x); x <- gsub("\\bSTREET$", "ST", x); x <- gsub("\\bAVENUE$", "AVE", x)
    x <- gsub("\\bPLACE$", "PL", x); x <- gsub("\\bTERR$", "TER", x)
    gsub("\\s+", " ", x)
  }
  core_abbr <- function(x) gsub("^(E|W|N|S) ", "", x)
  nst <- as.data.table(st_read(gdb, layer = "node_stname", quiet = TRUE))[, .(NODEID = as.character(as.integer(NODEID)), nm = toupper(trimws(STNAME)))]
  nst[, cnm := core_abbr(nm)]
  seg <- st_read(gdb, query = "SELECT NodeIDFrom, NodeIDTo, L_CD, R_CD FROM lion", type = 5, quiet = TRUE)
  segcd <- as.data.table(st_drop_geometry(seg))[, .(n1 = as.character(as.integer(NodeIDFrom)), n2 = as.character(as.integer(NodeIDTo)), L_CD, R_CD)]
  nodes$NODEID <- as.character(as.integer(nodes$NODEID))
  bb <- st_transform(st_read("1data/precinct_boundaries/nybb_26d/nybb_26d/nybb.shp", quiet = TRUE), 2263)
  for (r in rest2) {
    s <- unique(abbr_street(trimws(unlist(strsplit(dev$streets[r], "\\||&")))))
    s <- s[nzchar(s)]
    hit <- nst[nm %in% s | cnm %in% core_abbr(s)]
    hit[, which_st := fifelse(nm %in% s, nm, s[match(cnm, core_abbr(s))])]
    cross <- hit[, .(k = uniqueN(which_st)), by = NODEID][k >= 2, NODEID]
    if (!length(cross)) next
    pts <- nodes[nodes$NODEID %in% cross, ]
    inb <- lengths(st_intersects(pts, bb[toupper(bb$BoroName) == dev$borough[r], ])) > 0
    pts <- pts[inb, ]
    if (!nrow(pts)) next
    dm <- st_distance(pts); med <- which.min(rowSums(matrix(as.numeric(dm), nrow(pts))))
    cdw <- boro_code[[dev$borough[r]]] * 100L + as.integer(dev$community_district[r])
    cds <- segcd[n1 == pts$NODEID[med] | n2 == pts$NODEID[med], suppressWarnings(as.integer(c(L_CD, R_CD)))]
    if (!is.na(cdw) && cdw %in% cds) {
      xy <- st_coordinates(pts[med, ])
      set(dev, r, c("pt_x", "pt_y", "fp_source"), list(xy[1], xy[2], "street crossing (LION), no outline"))
    }
  }
}
print(dev[, .N, by = fp_source][order(-N)], class = FALSE)
check("developments without a location (listed in the log)", sum(is.na(dev$fp_source)), NULL,
      paste(dev[is.na(fp_source), paste0(tds, " ", name, " (", status, ")")], collapse = " | "))

# Representative point: a point inside the outline, or the street crossing.
has_poly <- !vapply(geom, is.null, TRUE)
fp <- st_sf(dev[has_poly, .(tds, name, fp_source)], geometry = st_sfc(geom[has_poly], crs = 2263))
pos <- st_coordinates(st_point_on_surface(st_geometry(fp)))
set(dev, which(has_poly), c("pt_x", "pt_y"), list(pos[, 1], pos[, 2]))
# Developments placed from Columbia's outlines take the point of the point table (one per outline, 0.1 ft), so
# a build without the zip places them the same.
cul_rows <- which(dev$fp_source == "Columbia 2011 outline")
k_cul <- match(dev$tds[cul_rows], cul_pts$tds)
stopifnot("a development placed from Columbia has no point" = !anyNA(k_cul))
if (hand_present) {
  check("Columbia points: equal the points placed inside the outlines (0.1 ft)", length(cul_rows),
        all(round(dev$pt_x[cul_rows], 1) == cul_pts$x[k_cul] & round(dev$pt_y[cul_rows], 1) == cul_pts$y[k_cul]))
}
set(dev, cul_rows, c("pt_x", "pt_y"), list(cul_pts$x[k_cul], cul_pts$y[k_cul]))
check("Columbia points used (report)", sprintf("%d of %d", length(cul_rows), nrow(cul_pts)), NULL,
      "the others belong to developments with an outline on NYCHA's current map")
fp$area_sqft <- as.numeric(st_area(fp))
ar <- merge(as.data.table(st_drop_geometry(fp))[, .(tds, fp_sqft = area_sqft)], dev[, .(tds, area_sqft, fp_source)], by = "tds")
ar[, within := abs(fp_sqft / area_sqft - 1) <= area_tol]
cat("\nOutline area against the Data Book's total area (report): share within 25%, by source\n")
print(ar[!is.na(within), .(n = .N, within_25pct = round(mean(within), 2)), by = fp_source], class = FALSE)
check("outlines more than 25% off the Data Book's area (report)", ar[within == FALSE, .N], NULL,
      paste(ar[within == FALSE, sprintf("%s (%s: %.0f%%)", tds, fp_source, 100 * fp_sqft / area_sqft)], collapse = " | "))

section("Location checks")
bb <- st_transform(st_read("1data/precinct_boundaries/nybb_26d/nybb_26d/nybb.shp", quiet = TRUE), 2263)
pp <- st_transform(st_read("1data/precinct_boundaries/nypp_26d/nypp_26d/nypp.shp", quiet = TRUE), 2263)
pts <- st_as_sf(dev[!is.na(pt_x)], coords = c("pt_x", "pt_y"), crs = 2263, remove = FALSE)
pts$pt_boro <- toupper(bb$BoroName)[vapply(st_intersects(pts, bb), function(v) if (length(v)) v[1] else NA_integer_, 1L)]
pts$precinct <- pp$Precinct[vapply(st_intersects(pts, pp), function(v) if (length(v)) v[1] else NA_integer_, 1L)]
dev <- merge(dev, as.data.table(st_drop_geometry(pts))[, .(tds, pt_boro, precinct)], by = "tds", all.x = TRUE)
# Marble Hill (TDS 049) lies in Manhattan by law but on the Bronx mainland; NYCHA lists it in the Bronx and
# the DCP borough outline puts it in Manhattan (the project's Marble Hill note). It is the one allowed gap.
single <- dev[!is.na(pt_x) & borough %in% boro_names]
mism <- single[pt_boro != borough]
check("points: inside a borough", sum(!is.na(dev$pt_boro)), all(!is.na(dev[!is.na(pt_x), pt_boro])))
check("points: borough equals the Data Book's (Marble Hill excepted)", nrow(mism), all(mism$tds == "049"),
      paste(mism[, paste(tds, name, borough, "->", pt_boro)], collapse = " | "))
check("points: with a 2026 precinct", sum(!is.na(dev$precinct)), all(!is.na(dev[!is.na(pt_x), precinct])))
check("footprints: valid geometries", sum(!st_is_valid(fp)), all(st_is_valid(fp)))

# NYCHA's stated totals: borough summary pages (2016 on) and the introduction's development count (2020 on).
# An edition with neither (2006-2015) adds an empty row; it is dropped (the author, 2026-12-29).
stated_tab <- rbindlist(lapply(names(st), function(y) {
  b <- copy(st[[y]]$by_boro)
  if ("page" %in% names(b)) b[, page := NULL]   # the page stays in the facts table only
  b[, `:=`(edition = as.integer(y), intro_developments = st[[y]]$intro)]
}), fill = TRUE)
n_stated_rows <- nrow(stated_tab)
stated_tab <- stated_tab[!(is.na(boro) & is.na(n_dev) & is.na(cur_units) & is.na(pop) & is.na(intro_developments))]
check("stated totals: empty rows of editions without stated totals dropped", n_stated_rows - nrow(stated_tab), NULL,
      paste("editions", paste(setdiff(as.integer(names(st)), stated_tab$edition), collapse = " ")))
check("stated totals: every row has a borough, one row per edition and borough", nrow(stated_tab),
      !anyNA(stated_tab$boro) && !anyDuplicated(stated_tab[, .(edition, boro)]))

# ---- Write -------------------------------------------------------------------------------------------------
section("Result")
res <- rbindlist(checks)
fails <- res[pass == FALSE]
cat(sprintf("%d checks with a rule: %d pass, %d fail\n", sum(!is.na(res$pass)), sum(res$pass, na.rm = TRUE), nrow(fails)))
if (nrow(fails) > 0) {
  print(fails[, .(check, value, note)], class = FALSE)
  stop("checks failed; nothing written")
}
keep <- c("tds", "name", "aliases", "borough", "ctds", "program", "senior", "private_mgmt", "opened", "years_open_2025",
          "years_open_at_end", "first_edition", "last_edition", "status", "exit_period", "exit_type", "event_date", "what_happened",
          "demolished", "event_source", "rad_date", "apartments", "apartments_edition", "residents", "residents_edition",
          "res_buildings", "stories", "acres", "area_sqft", "density", "community_district", "streets", "fp_source",
          "pt_x", "pt_y", "pt_boro", "precinct")
# The panel carries each development's name from the development table (a row not in that edition's guide
# has no guide name), the edition's month ("as of"), the section class and whether it is in the portfolio.
ed_month <- eds[, .(ed, edition_as_of = sprintf("%d-%02d", ed, as.integer(edition_month)))]
panel <- merge(dev_year[in_scope == TRUE], ed_month, by = "ed")
panel <- merge(panel, dev[, .(tds, dev_name = name, dev_borough = borough)], by = "tds")
saveRDS(panel[order(ed, tds), .(edition = ed, edition_as_of, tds, name = dev_name, guide_name = name, aliases, in_guide, in_portfolio,
                                section, kind, full_op, page, borough = boro, dev_borough, apts_current, apts_total, residents,
                                portfolio_note)],
        "3edited/nycha_dev_year.rds")
saveRDS(stated_tab, "3edited/nycha_stated_totals.rds")
saveRDS(dev[, ..keep], "3edited/nycha_developments.rds")
saveRDS(fp, "3edited/nycha_footprints.rds")
cat("written: 3edited/nycha_dev_year.rds, nycha_developments.rds, nycha_footprints.rds, nycha_stated_totals.rds\nall checks pass\n")
