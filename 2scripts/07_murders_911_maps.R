# 07_murders_911_maps.R
#
# Dot maps of murders, of caller-initiated 911 shots calls and of ShotSpotter dispatch jobs, each the three maps
# that 03_maps.R draws for shootings: an animation by year, the small multiples and every year on one map.
# The author's choices 6-10b of 2026-12-10. Describes only: nothing is estimated or tested, and no source is drawn over another.
#
# Reads:   3edited/murders.rds                   one row per complaint (06_murders_911_build.R)
#          3edited/calls_shots.rds               one row per call (06_murders_911_build.R)
#          1data/nypd_murders/NYPD_Complaint_Incident_Level_Data_Footnotes.pdf   NYPD's footnotes
#                                                (05_murders_911_download.R)
#          1data/precinct_boundaries/nybb_26d/   borough polygons (DCP, 2026 vintage)
#          1data/precinct_boundaries/nypp_26d/   police precinct polygons (DCP, 2026 vintage)
# Writes:  4analysis/Figures/map_<src>_animation.gif, .mp4   one frame per year
#          4analysis/Figures/map_<src>_by_year.png           the same frames as small multiples
#          4analysis/Figures/map_<src>_all_years.png         every mapped row of the period
#          4analysis/Tables/map_<src>_by_year_boro.csv       counts by year and borough behind the maps:
#            rows by recorded borough, all_rows, no_point, mapped (rows drawn), distinct_points (the
#            distinct points among the year's rows with a point, the author's choice 7a), notes
#          where <src> is murders (2006-2025, 20 frames), calls (the nineteen caller codes, 2018-2025,
#          8 frames) and shotspotter (10S4, 2018-2025, 8 frames).
#
# Choices (the author's): year of occurrence for murders (6), year of incident_date for calls (10a); murders as
# served, NYPD's station-house footnote quoted in the caption (7), and the years whose murders share few
# points stated in the caption (7a); caller codes and ShotSpotter apart (8); one dot per row, no merging
# (9); the style and layers of 03_maps.R, no overlay, no station markers (10); the 911 captions say what a
# row is, and the 911 titles count rows, not calls or alerts (10b).
# The partial year is in the tables, labelled, in no figure (made when 2026 was partial).
# Midblock (the author, 2026-12-25): each source's partial year is read from its data (its latest year, unless
# its rows reach 31 December), so a later release does not stop the build; the maps keep the author's years,
# and any later year is in the tables only. The ShotSpotter titles say "dispatch jobs", not "alerts": the rows
# are NYPD dispatch records.
# Murders that occurred before 2006 are in the murder table and on no map. Borough in the tables is the
# recorded borough (`boro`), as in 03_maps.R.
# Every map is drawn in EPSG:2263 from x_coord_cd and y_coord_cd; the precinct outlines are the 2026 ones.
#
# Run from the repo root:  Rscript 2scripts/07_murders_911_maps.R > 3logs/07_murders_911_maps.log 2>&1

library(data.table)
library(sf)
library(ggplot2)
library(gifski)
library(av)
library(pdftools)

fig_dir <- "4analysis/Figures"
tab_dir <- "4analysis/Tables"
# Midblock: run from the repo root; the build makes its own folders, which git ignores.
stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
for (d in c("1data", "3edited", "4analysis")) dir.create(d, showWarnings = FALSE, recursive = TRUE)
dir.create(fig_dir, showWarnings = FALSE, recursive = TRUE)
dir.create(tab_dir, showWarnings = FALSE, recursive = TRUE)
run_start <- Sys.time()
pkgs <- c("data.table", "sf", "ggplot2", "gifski", "av", "pdftools")
cat(R.version.string, "|", paste(sprintf("%s %s", pkgs, sapply(pkgs, function(p) as.character(packageVersion(p)))), collapse = ", "), "\n")

# Checks: each prints PASS or FAIL; the script stops at the end if any failed.
fails <- character(0)
check <- function(name, value, pass) {
  pass <- length(pass) == 1 && isTRUE(pass)
  cat(sprintf("%-72s %-16s %s\n", name, as.character(value), if (pass) "PASS" else "FAIL"))
  if (!pass) fails <<- c(fails, name)
}
section <- function(x) cat("\n====", x, strrep("=", max(0, 92 - nchar(x))), "\n")
fmt <- function(n) format(n, big.mark = ",", trim = TRUE)

# ---- settings (copied from 03_maps.R) --------------------------------------------------------------------
# Each source's partial year is read from its rows in draw_source().
boro_order <- c("BRONX", "BROOKLYN", "MANHATTAN", "QUEENS", "STATEN ISLAND")
boro_label <- c("Bronx", "Brooklyn", "Manhattan", "Queens", "Staten Island")
dot_alpha <- 0.30       # 03_maps.R, the author's choice 6
# Okabe-Ito colors: vermillion for the dots, grey for earlier years; precinct outlines lighter still.
col_dot     <- "#D55E00"
col_earlier <- "#999999"
col_boro    <- "#000000"
col_pct     <- "grey80"
# Display settings (not the author's choices): dot sizes and the earlier years' dots, which are background only.
anim  <- list(w_in = 8, h_in = 8.64, dpi = 125, size_cur = 1.6, size_earlier = 0.8, alpha_earlier = 0.08)
small <- list(size_cur = 0.7, size_earlier = 0.45, alpha_earlier = 0.15)
size_all <- 0.6
all_w <- 10             # width of the all-years map, inches
anim$w_px <- round(anim$w_in * anim$dpi)
anim$h_px <- round(anim$h_in * anim$dpi)
stopifnot(anim$w_px %% 2 == 0, anim$h_px %% 2 == 0)   # H.264 needs even numbers

src_bounds <- "Outlines: DCP borough boundaries (nybb_26d, heavy) and police precincts (nypp_26d, faint; the 2026 precincts in every year)."
where_dot  <- "Points are midblock points (the middle of the block) or intersections; rows on the same block share a point."
overlap_block <- "darker spots are where dots overlap, from repeated rows on a block or from neighbouring blocks."
# Frames per source, the author's (choices 6 and 8); the checks compare the years drawn with these.
expected_frames <- c(murders = 20L, calls = 8L, shotspotter = 8L)
# The murder caption's account of shared points (the author's choice 7a). The checks below confirm the grouping on
# the share distinct points / murders mapped: every year of `shared_few` below every year of `shared_mid`,
# and those below every year of `shared_own`. `shared_examples` are quoted with their counts.
shared_few <- c(2006L, 2008:2019)
shared_mid <- c(2007L, 2020L)
shared_own <- 2021:2025
shared_examples <- c(few = 2010L, own = 2021L)
# The caption's sentence assumes this shape: the first mid year sits between two years of shared_few, and
# the second mid year is the one year between shared_few and shared_own.
stopifnot(all(shared_mid[1] + c(-1L, 1L) %in% shared_few), shared_mid[2] == max(shared_few) + 1L, shared_mid[2] == min(shared_own) - 1L,
          shared_examples[["few"]] %in% shared_few, shared_examples[["own"]] %in% shared_own)

# NYPD's footnote 11 to the complaint data, quoted in the murder captions (the author's choice 7). The check
# below confirms that the PDF holds these words.
foot_quote <- paste("Many other offenses that were not able to be geo-coded (for example, due to an invalid address) have been",
                    "located as occurring at the police station house within the precinct of occurrence.")
# The unit of the 911 maps (the author's choice 10b): what the rows of one event share in 06_murders_911_build.R's log.
unit_call <- paste("Unit: one dot per row of NYPD's 911 dispatch system. One event can have several rows (most share the entry time",
                   "and differ in dispatch time), so one event can be several dots.")

# ---- data ------------------------------------------------------------------------------------------------
section("data")
mur <- readRDS("3edited/murders.rds")
cal <- readRDS("3edited/calls_shots.rds")
boros <- st_read("1data/precinct_boundaries/nybb_26d/nybb_26d/nybb.shp", quiet = TRUE)
pcts  <- st_read("1data/precinct_boundaries/nypp_26d/nypp_26d/nypp.shp", quiet = TRUE)
check("boundary files are EPSG:2263", paste(st_crs(boros)$epsg, st_crs(pcts)$epsg), st_crs(boros)$epsg == 2263 && st_crs(pcts)$epsg == 2263)
check("borough file has the five boroughs", nrow(boros), nrow(boros) == 5)
check("murders: (cmplnt_num, source_table) unique", fmt(nrow(mur)), uniqueN(mur, by = c("cmplnt_num", "source_table")) == nrow(mur))
check("murders: year is the year of the occurrence date", sum(mur$year != as.integer(format(mur$occur_date, "%Y")), na.rm = TRUE),
      identical(mur$year, as.integer(format(mur$occur_date, "%Y"))))
check("calls: year is the year of incident_date (choice 10a)", sum(cal$year != as.integer(format(cal$incident_date, "%Y")), na.rm = TRUE),
      identical(cal$year, as.integer(format(cal$incident_date, "%Y"))))
check("calls: two groups, caller and shotspotter", paste(sort(unique(cal$shots_group)), collapse = " "), setequal(cal$shots_group, c("caller", "shotspotter")))
check("calls: ShotSpotter group is exactly radio code 10S4", fmt(sum(cal$shots_group == "shotspotter")),
      all((cal$shots_group == "shotspotter") == (cal$radio_code == "10S4")))
check("a point has both state-plane coordinates", sum(xor(is.na(mur$coord_source), is.na(mur$x_coord_cd))) + sum(xor(is.na(cal$coord_source), is.na(cal$x_coord_cd))),
      !any(xor(is.na(mur$coord_source), is.na(mur$x_coord_cd)) | xor(is.na(mur$coord_source), is.na(mur$y_coord_cd))) &&
        !any(xor(is.na(cal$coord_source), is.na(cal$x_coord_cd)) | xor(is.na(cal$coord_source), is.na(cal$y_coord_cd))))

foot_text <- gsub("\\s+", " ", paste(pdf_text("1data/nypd_murders/NYPD_Complaint_Incident_Level_Data_Footnotes.pdf"), collapse = " "))
check("the quote in the murder captions is footnote 11 of NYPD's footnotes PDF", nchar(foot_quote), grepl(paste("11.", foot_quote), foot_text, fixed = TRUE))
foot8 <- paste("Arrests occurring near an intersection are represented by the X coordinate and Y coordinates of the intersection.",
               "Arrests occurring anywhere other than at an intersection are geo-located to the middle of the nearest street segment where appropriate.")
check("footnote 8 of the PDF places a point at an intersection or midblock", nchar(foot8), grepl(paste("8.", foot8), foot_text, fixed = TRUE))
last_report <- max(mur$rpt_date, na.rm = TRUE)
check("murders: reported from 2006-01-01 (the table note on earlier years says so)", format(min(mur$rpt_date, na.rm = TRUE)),
      min(mur$rpt_date, na.rm = TRUE) >= as.Date("2006-01-01"))
check("calls: nineteen caller codes have rows", uniqueN(cal[shots_group == "caller", radio_code]), uniqueN(cal[shots_group == "caller", radio_code]) == 19)
cat(sprintf("murders: complaint numbers that occur twice (both tables; drawn as served): %d\n", nrow(mur) - uniqueN(mur$cmplnt_num)))

# ---- the sources -----------------------------------------------------------------------------------------
code_list <- paste(sort(unique(cal[shots_group == "caller", radio_code])), collapse = ", ")
sources <- list(
  murders = list(
    rows = mur[, .(year, date = occur_date, boro, x = x_coord_cd, y = y_coord_cd, has_point = !is.na(coord_source))],
    first = 2006L, last = 2025L, noun = "murders", noun_title = "Murders", title_all = "Murders", shared_note = TRUE,
    subtitle_unit = "Each dot is one complaint of murder or non-negligent manslaughter",
    overlap = sprintf("darker spots are where dots overlap; before %d many murders share one point, drawn as one dark dot (see the caption).", min(shared_own)),
    note_before = "occurred before 2006 and reported 2006 or later (the tables hold complaints reported from 2006-01-01), so not that year's count; in no figure",
    note_last = sprintf("complaints reported by %s; a later death adds a row", format(last_report)),
    caption = c(
      "Source: NYPD Complaint Data Historic (qgea-i56i) and Current Year To Date (5uac-w243), NYC Open Data: complaints with offense code 101 (murder and non-negligent manslaughter), built in 3edited/murders.rds. Year of occurrence.",
      src_bounds,
      "Unit: one dot per complaint, at the point NYPD records: the middle of the street segment or an intersection (NYPD's footnote 8).",
      sprintf("NYPD's footnote 11 to the complaint data: \"%s\"", foot_quote)
    )
  ),
  calls = list(
    rows = cal[shots_group == "caller", .(year, date = incident_date, boro, x = x_coord_cd, y = y_coord_cd, has_point = !is.na(coord_source))],
    first = 2018L, last = 2025L, noun = "shots-call rows", noun_title = "911 calls about shots, rows of the dispatch system",
    title_all = "911 calls about shots, every dispatch row",
    subtitle_unit = "Each dot is one row of NYPD's 911 dispatch system with a caller-initiated radio code for shots",
    overlap = overlap_block, note_before = "", note_last = "",
    caption = c(
      sprintf("Source: NYPD Calls for Service, Historic (d6zx-ckhd) and Year to Date (n2zq-pubd), NYC Open Data: the nineteen caller-initiated radio codes for shots (%s), built in 3edited/calls_shots.rds. Year of the incident date.", code_list),
      src_bounds,
      paste(unit_call, where_dot)
    )
  ),
  shotspotter = list(
    rows = cal[shots_group == "shotspotter", .(year, date = incident_date, boro, x = x_coord_cd, y = y_coord_cd, has_point = !is.na(coord_source))],
    first = 2018L, last = 2025L, noun = "ShotSpotter rows", noun_title = "ShotSpotter dispatch jobs, rows of the dispatch system",
    title_all = "ShotSpotter dispatch jobs, every dispatch row",
    subtitle_unit = "Each dot is one row of NYPD's 911 dispatch system with the ShotSpotter radio code (10S4)",
    overlap = overlap_block, note_before = "", note_last = "",
    caption = c(
      "Source: NYPD Calls for Service, Historic (d6zx-ckhd) and Year to Date (n2zq-pubd), NYC Open Data: radio code 10S4, SHOT SPOTTER, a job started by an alert from ShotSpotter's gunfire microphones, built in 3edited/calls_shots.rds. Year of the incident date. These jobs come only from areas with sensors.",
      src_bounds,
      paste(unit_call, where_dot)
    )
  )
)
check("calls: caller and ShotSpotter rows add up to calls_shots.rds", fmt(nrow(sources$calls$rows) + nrow(sources$shotspotter$rows)),
      nrow(sources$calls$rows) + nrow(sources$shotspotter$rows) == nrow(cal))

# ---- map frame and shared layers (03_maps.R) -------------------------------------------------------------
bb <- st_bbox(boros)
pad <- 1000
frame_x <- c(bb[["xmin"]] - pad, bb[["xmax"]] + pad)
frame_y <- c(bb[["ymin"]] - pad, bb[["ymax"]] + pad)
in_frame <- function(x, y) x >= frame_x[1] & x <= frame_x[2] & y >= frame_y[1] & y <= frame_y[2]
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
# Wraps each line of a caption or subtitle to fit the figure: `width` in characters, about 15 caption
# characters per inch of figure width (12 for the larger subtitle).
wrap_lines <- function(lines, width) paste(vapply(lines, function(l) paste(strwrap(l, width), collapse = "\n"), ""), collapse = "\n")
cap_width <- function(w_in) floor(15 * (w_in - 0.4))
sub_width <- function(w_in) floor(12 * (w_in - 0.4))
# Small multiples: the panels are about as tall as wide (the frame is nearly square), plus a strip.
sm_width <- 15
frame_aspect <- diff(frame_y) / diff(frame_x)
sm_height <- function(ncol, nrow) round(nrow * ((sm_width - 0.6) / ncol * frame_aspect + 0.35) + 2.3, 1)

# Counts the distinct images of an animation file by decoding it (03_maps.R). The MP4 encoder repeats the
# last image once to close the last second, so consecutive copies count once.
distinct_frames <- function(f) {
  d <- file.path(tempdir(), paste0("decode_", tools::file_path_sans_ext(basename(f)), "_", tools::file_ext(f)))
  unlink(d, recursive = TRUE)
  av_log_level(16)
  # ffmpeg reports the folder it decodes into, whose full path names the computer's user: keep its report out
  # of the log.
  ffmpeg_report <- textConnection(NULL, "w")
  sink(ffmpeg_report, type = "message")
  imgs <- tryCatch(av_video_images(f, destdir = d, format = "png"), finally = { sink(type = "message"); close(ffmpeg_report) })
  h <- unname(tools::md5sum(imgs))
  n <- sum(c(TRUE, h[-1] != h[-length(h)]))
  unlink(d, recursive = TRUE)
  n
}

outs <- character(0)

# ---- one source: table, animation, small multiples, all-years map ----------------------------------------
draw_source <- function(key) {
  s <- sources[[key]]
  d <- copy(s$rows)
  # This source's latest year is partial unless its rows reach 31 December (NA: no partial year).
  latest_year <- max(d$year, na.rm = TRUE)
  year_partial <- if (max(d$date, na.rm = TRUE) < as.Date(sprintf("%d-12-31", latest_year))) latest_year else NA_integer_
  prefix <- paste0("map_", key)
  years <- s$first:s$last
  section(sprintf("%s: rows", key))

  # Every row is in exactly one of three groups: outside the period, in it without a point, mapped.
  d[, in_period := !is.na(year) & year >= s$first & year <= s$last]
  d[, mapped := in_period & has_point]
  n_built <- nrow(d)
  n_outside <- d[in_period == FALSE, .N]
  n_nopoint <- d[in_period == TRUE & has_point == FALSE, .N]
  n_mapped <- d[mapped == TRUE, .N]
  cat(sprintf("%s: %s rows built; %s outside %d-%d (%s before %d, %s after %d, %s without a year); %s in the period without a point; %s mapped\n",
              key, fmt(n_built), fmt(n_outside), s$first, s$last, fmt(d[year < s$first, .N]), s$first, fmt(d[year > s$last, .N]),
              s$last, fmt(d[is.na(year), .N]), fmt(n_nopoint), fmt(n_mapped)))
  check(sprintf("%s: mapped + no point + outside the period = rows built", key), sprintf("%s = %s", fmt(n_mapped + n_nopoint + n_outside), fmt(n_built)),
        n_mapped + n_nopoint + n_outside == n_built)
  # Reference counts taken from the dates and coordinates, not from `year`, `has_point` or `mapped`, so a
  # fault in those columns shows up as a FAIL.
  ref_in <- d[!is.na(date) & date >= as.Date(sprintf("%d-01-01", s$first)) & date <= as.Date(sprintf("%d-12-31", s$last))]
  n_ref_mapped <- ref_in[!is.na(x) & !is.na(y), .N]
  n_ref_nopoint <- ref_in[is.na(x) | is.na(y), .N]
  check(sprintf("%s: rows mapped equal the rows dated %d-%d with coordinates", key, s$first, s$last), fmt(n_ref_mapped),
        n_mapped == n_ref_mapped && n_nopoint == n_ref_nopoint && n_outside == n_built - nrow(ref_in))
  check(sprintf("%s: years drawn equal the author's frames (%d)", key, expected_frames[[key]]), length(years), length(years) == expected_frames[[key]])
  check(sprintf("%s: no row dated after today", key), format(max(d$date, na.rm = TRUE)), max(d$date, na.rm = TRUE) <= Sys.Date())
  check(sprintf("%s: the maps' last year, %d, is complete (rows dated later)", key, s$last), latest_year, latest_year > s$last)
  cat(sprintf("%s: latest year %d, %s (last row %s; partial unless the rows reach 31 December)\n", key, latest_year,
              if (is.na(year_partial)) "complete" else "partial", format(max(d$date, na.rm = TRUE))))
  check(sprintf("%s: mapped points inside the map frame", key), d[mapped == TRUE & !in_frame(x, y), .N], d[mapped == TRUE & !in_frame(x, y), .N] == 0)
  check(sprintf("%s: rows with a borough in the five or none", key), fmt(d[boro %in% boro_order, .N]), all(d$boro %in% boro_order | is.na(d$boro)))

  # ---- table ----
  section(sprintf("%s: table by year and borough", key))
  d[, boro_f := factor(fifelse(is.na(boro), "MISSING", boro), c(boro_order, "MISSING"))]
  tab <- dcast(d[!is.na(year), .N, by = .(year, boro_f)], year ~ boro_f, value.var = "N", fill = 0L, drop = FALSE)
  setnames(tab, c(boro_order, "MISSING"), c(boro_label, "borough_missing"))
  tab[, all_rows := as.integer(rowSums(.SD)), .SDcols = c(boro_label, "borough_missing")]
  # distinct_points: the distinct points among the year's rows with a point (the author's choice 7a).
  tab <- merge(tab, d[!is.na(year), .(no_point = sum(!has_point), mapped = sum(mapped),
                                      distinct_points = uniqueN(paste(x, y)[has_point])), by = year], by = "year")
  tab[, in_maps := year >= s$first & year <= s$last]
  tab[, partial_year := year %in% year_partial]
  part_note <- if (!is.na(year_partial)) {
    rng <- d[year == year_partial, range(date)]
    sprintf("partial year: %s to %s; in no figure", rng[1], rng[2])
  } else ""
  tab[, note := fifelse(partial_year, part_note,
                fifelse(year < s$first, s$note_before,
                fifelse(year == s$last, s$note_last, "")))]
  if (d[is.na(year), .N] > 0) {
    tab <- rbind(tab, d[is.na(year), c(setNames(as.list(table(boro_f)), c(boro_label, "borough_missing")),
                                       list(year = NA_integer_, all_rows = .N, no_point = sum(!has_point), mapped = 0L,
                                            distinct_points = uniqueN(paste(x, y)[has_point]), in_maps = FALSE,
                                            partial_year = FALSE, note = "no year (no date); in no figure"))], use.names = TRUE)
  }
  setcolorder(tab, c("year", "in_maps", "partial_year", boro_label, "borough_missing", "all_rows", "no_point", "mapped", "distinct_points", "note"))
  print(tab[, !"note"], nrows = 200)
  for (n in tab[note != "", unique(note)]) cat("note:", n, "\n")
  check(sprintf("%s: table rows sum to the rows built", key), fmt(sum(tab$all_rows)), sum(tab$all_rows) == n_built)
  check(sprintf("%s: table years %d-%d: mapped sums to the rows mapped", key, s$first, s$last), fmt(tab[in_maps == TRUE, sum(mapped)]),
        tab[in_maps == TRUE, sum(mapped)] == n_mapped)
  check(sprintf("%s: table covers every year %d-%d", key, s$first, s$last), tab[in_maps == TRUE, .N], setequal(tab[in_maps == TRUE, year], years))
  check(sprintf("%s: distinct points at most the rows with a point, every year", key), "by year",
        all(tab$distinct_points <= tab$all_rows - tab$no_point))
  tab_file <- file.path(tab_dir, paste0(prefix, "_by_year_boro.csv"))
  fwrite(tab, tab_file)
  outs <<- c(outs, tab_file)

  dm <- d[mapped == TRUE, .(year, x, y)]
  n_year <- tab[match(years, year), all_rows]
  n_dots <- tab[match(years, year), mapped]
  title_count <- function(i) {
    base <- sprintf("%d: %s %s", years[i], fmt(n_year[i]), s$noun)
    if (n_year[i] > n_dots[i]) sprintf("%s (%s without a point, not drawn)", base, fmt(n_year[i] - n_dots[i])) else base
  }
  cap_lines <- c(s$caption, if (n_nopoint > 0) sprintf("Not drawn: %s %s of %d-%d without a point; the table %s counts them.",
                                                         fmt(n_nopoint), s$noun, s$first, s$last, basename(tab_file)))
  if (isTRUE(s$shared_note)) {
    # The share of a year's mapped murders that have a point of their own (distinct points / mapped),
    # and the grouping the caption states, checked without a threshold: few < mid < own, every year.
    sh <- tab[in_maps == TRUE, .(year, mapped, distinct_points, share = distinct_points / mapped)]
    cat("\nMurders: distinct points per mapped murder, by year:\n")
    print(sh[, .(year, mapped, distinct_points, share = round(share, 3))], nrows = 50)
    stopifnot(setequal(c(shared_few, shared_mid, shared_own), years))
    r_few <- sh[year %in% shared_few, share]
    r_mid <- sh[year %in% shared_mid, share]
    r_own <- sh[year %in% shared_own, share]
    check("murders: every year of shared_few below every year of shared_mid", sprintf("%.2f < %.2f", max(r_few), min(r_mid)), max(r_few) < min(r_mid))
    check("murders: every year of shared_mid below every year of shared_own", sprintf("%.2f < %.2f", max(r_mid), min(r_own)), max(r_mid) < min(r_own))
    ex <- function(y) sh[year == y]
    span <- function(v) paste(vapply(split(v, cumsum(c(1, diff(v) != 1))), function(r) if (length(r) == 1) as.character(r) else
      sprintf("%d-%d", min(r), max(r)), ""), collapse = " and ")
    mids <- paste(vapply(shared_mid, function(y) sprintf("%d (%s on %s)", y, fmt(ex(y)$mapped), fmt(ex(y)$distinct_points)), ""), collapse = " and ")
    cap_lines <- c(cap_lines, sprintf(paste(
      "Shared points: in %s the murders of a year share few points, so many dots lie on top of each other (%d: %s murders on %s points).",
      "%s lie between. From %d nearly every murder has its own point (%d: %s on %s). The maps change in %s, and from %d to %d, in where",
      "points are placed, not only in where murders occurred. The table counts the distinct points of every year."),
      span(shared_few), shared_examples[["few"]], fmt(ex(shared_examples[["few"]])$mapped), fmt(ex(shared_examples[["few"]])$distinct_points),
      mids, min(shared_own), shared_examples[["own"]], fmt(ex(shared_examples[["own"]])$mapped), fmt(ex(shared_examples[["own"]])$distinct_points),
      shared_mid[1], max(shared_few), min(shared_own)))
  }
  cap_for <- function(w_in) wrap_lines(cap_lines, cap_width(w_in))

  # ---- (a) animation ----
  section(sprintf("%s: animation", key))
  frame_dir <- file.path(tempdir(), paste0(prefix, "_frames"))
  unlink(frame_dir, recursive = TRUE)
  dir.create(frame_dir)
  frame_files <- character(0)
  frame_drawn <- integer(0)
  frame_grey <- integer(0)
  for (i in seq_along(years)) {
    # `yr`, not `y`: the coordinate column of dm is called y, and dm[year == y] would read the column.
    yr <- years[i]
    p <- ggplot() +
      geom_point(data = dm[year < yr], aes(x, y), colour = col_earlier, alpha = anim$alpha_earlier, size = anim$size_earlier, stroke = 0) +
      base_layers() +
      geom_point(data = dm[year == yr], aes(x, y), colour = col_dot, alpha = dot_alpha, size = anim$size_cur, stroke = 0) +
      map_coord + map_theme +
      labs(title = title_count(i),
           subtitle = if (yr == s$first) sprintf("Red-orange: this year's %s.", s$noun) else
             if (yr == s$first + 1) sprintf("Red-orange: this year's %s. Grey: %d.", s$noun, s$first) else
               sprintf("Red-orange: this year's %s. Grey: %d-%d.", s$noun, s$first, yr - 1),
           caption = cap_for(anim$w_in))
    f <- file.path(frame_dir, sprintf("frame_%d.png", yr))
    ggsave(f, p, width = anim$w_in, height = anim$h_in, dpi = anim$dpi, type = "cairo")
    frame_files <- c(frame_files, f)
    frame_drawn <- c(frame_drawn, nrow(na.omit(layer_data(p, 4)[, c("x", "y")])))   # layer 4: this year's dots
    frame_grey <- c(frame_grey, nrow(layer_data(p, 1)))                              # layer 1: earlier years
  }
  gif_file <- file.path(fig_dir, paste0(prefix, "_animation.gif"))
  mp4_file <- file.path(fig_dir, paste0(prefix, "_animation.mp4"))
  invisible(gifski(frame_files, gif_file = gif_file, width = anim$w_px, height = anim$h_px, delay = 1, loop = TRUE, progress = FALSE))
  invisible(av_encode_video(frame_files, output = mp4_file, framerate = 1, verbose = FALSE))
  check(sprintf("%s: dots drawn in the frames sum to the rows dated %d-%d with coordinates", key, s$first, s$last), fmt(sum(frame_drawn)),
        sum(frame_drawn) == n_ref_mapped)
  check(sprintf("%s: each frame's dots equal the table's mapped count", key), "by year", identical(frame_drawn, n_dots))
  check(sprintf("%s: each frame's grey dots equal the mapped rows of the earlier years", key), "by year",
        identical(frame_grey, as.integer(c(0, head(cumsum(n_dots), -1)))))
  mp4_info <- av_media_info(mp4_file)
  mp4_frames <- distinct_frames(mp4_file)
  gif_frames <- distinct_frames(gif_file)
  nf <- expected_frames[[key]]
  check(sprintf("%s: MP4 has %d distinct frames", key, nf), mp4_frames, mp4_frames == nf)
  check(sprintf("%s: MP4 lasts %d seconds", key, nf), round(mp4_info$duration, 2), isTRUE(abs(mp4_info$duration - nf) < 0.5))
  check(sprintf("%s: GIF has %d distinct frames", key, nf), gif_frames, gif_frames == nf)
  cat(sprintf("GIF %.1f MB, MP4 %.1f MB\n", file.size(gif_file) / 2^20, file.size(mp4_file) / 2^20))
  unlink(frame_dir, recursive = TRUE)

  # ---- (b) small multiples ----
  section(sprintf("%s: small multiples", key))
  ncol <- if (length(years) > 12) 5 else 4
  nrow_p <- ceiling(length(years) / ncol)
  sm_earlier <- rbindlist(lapply(years, function(yr) dm[year < yr, .(panel = yr, x, y)]))
  sm_current <- dm[, .(panel = year, x, y)]
  panel_lab <- setNames(fifelse(n_year > n_dots, sprintf("%d: %s (%s drawn)", years, fmt(n_year), fmt(n_dots)),
                                sprintf("%d: %s", years, fmt(n_year))), years)
  p_sm <- ggplot() +
    geom_point(data = sm_earlier, aes(x, y), colour = col_earlier, alpha = small$alpha_earlier, size = small$size_earlier, stroke = 0) +
    base_layers(boro_lw = 0.3, pct_lw = 0.08) +
    geom_point(data = sm_current, aes(x, y), colour = col_dot, alpha = dot_alpha, size = small$size_cur, stroke = 0) +
    facet_wrap(~panel, ncol = ncol, labeller = as_labeller(panel_lab)) +
    map_coord + map_theme +
    theme(strip.text = element_text(face = "bold", size = rel(1.1), margin = margin(4, 0, 4, 0)),
          panel.spacing = unit(6, "pt")) +
    labs(title = sprintf("%s in New York City by year, %d-%d", s$noun_title, s$first, s$last),
         subtitle = wrap_lines(sprintf("%s. Each panel: that year's %s in red-orange, all earlier years since %d in grey. Panel title: year and number of %s.",
                                       s$subtitle_unit, s$noun, s$first, s$noun), sub_width(sm_width)),
         caption = cap_for(sm_width))
  sm_file <- file.path(fig_dir, paste0(prefix, "_by_year.png"))
  ggsave(sm_file, p_sm, width = sm_width, height = sm_height(ncol, nrow_p), dpi = 200, type = "cairo")
  built <- ggplot_build(p_sm)
  n_panels <- length(unique(built$layout$layout$PANEL))
  check(sprintf("%s: small multiples have %d panels", key, length(years)), n_panels, n_panels == length(years))
  sm_drawn <- as.data.table(na.omit(built$data[[4]][, c("x", "y", "PANEL")]))[, .N, keyby = PANEL]$N
  check(sprintf("%s: each panel's dots equal the table's mapped count", key), "by year", identical(sm_drawn, n_dots))

  # ---- (c) every year on one map ----
  section(sprintf("%s: all years", key))
  p_all <- ggplot() +
    base_layers() +
    geom_point(data = dm, aes(x, y), colour = col_dot, alpha = dot_alpha, size = size_all, stroke = 0) +
    map_coord + map_theme +
    labs(title = if (n_nopoint > 0) sprintf("%s in New York City, %d-%d: %s drawn of %s (%s without a point)", s$title_all, s$first, s$last,
                                            fmt(n_mapped), fmt(n_mapped + n_nopoint), fmt(n_nopoint)) else
                   sprintf("%s in New York City, %d-%d (%s %s)", s$title_all, s$first, s$last, fmt(n_mapped), s$noun),
         subtitle = wrap_lines(sprintf("%s, at %d%% opacity, no jitter: %s", s$subtitle_unit, round(100 * dot_alpha), s$overlap), sub_width(all_w)),
         caption = cap_for(all_w))
  all_file <- file.path(fig_dir, paste0(prefix, "_all_years.png"))
  ggsave(all_file, p_all, width = all_w, height = 10.9, dpi = 250, type = "cairo")
  n_drawn_all <- nrow(na.omit(layer_data(p_all, 3)[, c("x", "y")]))   # layer 3: the dots
  check(sprintf("%s: all-years map draws the rows mapped", key), fmt(n_drawn_all), n_drawn_all == n_mapped)

  outs <<- c(outs, gif_file, mp4_file, sm_file, all_file)
  invisible(NULL)
}

for (key in names(sources)) draw_source(key)

# ---- outputs ---------------------------------------------------------------------------------------------
section("outputs")
check("outputs: four figures and one table per source", length(outs), length(outs) == 5 * length(sources))
for (f in outs) check(sprintf("written by this run, not empty: %s", basename(f)), sprintf("%.0f KB", file.size(f) / 1024),
                      file.exists(f) && file.size(f) > 0 && file.mtime(f) >= run_start - 1)

section("result")
if (length(fails) > 0) stop(sprintf("%d check(s) failed: %s", length(fails), paste(fails, collapse = "; ")))
cat("all checks pass\n")
