# 03_maps.R
#
# Dot maps of every NYPD-recorded shooting incident, and how the pattern shifts by year. Describes only:
# nothing is estimated or tested.
#
# Reads:   3edited/incidents.rds                       one row per incident (02_build.R)
#          3edited/archive.rds                         one row per raw archive row (02_build.R)
#          1data/precinct_boundaries/nybb_26d/         borough polygons (DCP, 2026 vintage)
#          1data/precinct_boundaries/nypp_26d/         police precinct polygons (DCP, 2026 vintage)
# Writes:  4analysis/Figures/map_animation.gif, .mp4   one frame per year 2006-2025 (20 frames)
#          4analysis/Figures/map_by_year.png           the same frames as small multiples (20 panels)
#          4analysis/Figures/map_all_years.png         every incident 2006-2025
#          4analysis/Figures/map_replication_4ways.png archive rows vs unique incidents, opaque vs transparent
#          4analysis/Tables/map_incidents_by_year_boro.csv   the counts behind the frames, every year (the latest labelled if partial)
#
# Choices (the author's, 2026-12-10):
#   - one dot per incident, no jitter, 30% opacity (choice 6, approved 2026-12-10);
#   - borough is `boro`, year is the year of occur_date (choice 2, approved 2026-12-10);
#   - the partial year is in the table, labelled, and in no figure (choice 3, made when 2026 was partial).
#     Midblock (the author, 2026-12-25): the partial year is read from the data, so a later release does not
#     stop the build. The latest year is partial unless its incidents reach 31 December. The figures keep the
#     years 2006-2025; any later year is in the table only;
#   - no per-capita map (the author's decision).
# Every map is drawn in EPSG:2263 (NY Long Island state plane, feet) from x_coord_cd and y_coord_cd.
# The precinct outlines are the 2026 boundaries on every map, including the years before a change.
# The animation's frames are drawn with ggplot2 and joined with gifski (GIF) and av (MP4), so each year
# is exactly one frame.
#
# Run from the repo root:  Rscript 2scripts/03_maps.R > 3logs/03_maps.log 2>&1

library(data.table)
library(sf)
library(ggplot2)
library(gifski)
library(av)

fig_dir <- "4analysis/Figures"
tab_dir <- "4analysis/Tables"
# Midblock: run from the repo root; the build makes its own folders, which git ignores.
stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
for (d in c("1data", "3edited", "4analysis")) dir.create(d, showWarnings = FALSE, recursive = TRUE)
dir.create(fig_dir, showWarnings = FALSE, recursive = TRUE)
dir.create(tab_dir, showWarnings = FALSE, recursive = TRUE)
run_start <- Sys.time()
cat(R.version.string, "|", paste(sprintf("%s %s", c("data.table", "sf", "ggplot2", "gifski", "av"),
    sapply(c("data.table", "sf", "ggplot2", "gifski", "av"), function(p) as.character(packageVersion(p)))), collapse = ", "), "\n")

# Checks: each prints PASS or FAIL; the script stops at the end if any failed.
fails <- character(0)
check <- function(name, value, pass) {
  pass <- length(pass) == 1 && isTRUE(pass)
  cat(sprintf("%-66s %-16s %s\n", name, as.character(value), if (pass) "PASS" else "FAIL"))
  if (!pass) fails <<- c(fails, name)
}
section <- function(x) cat("\n====", x, strrep("=", max(0, 92 - nchar(x))), "\n")

# ---- settings ------------------------------------------------------------------------------------
first_year <- 2006L
last_year  <- 2025L     # figures end at 2025 (choice 3); the partial year is read from the data below
archive_last_year <- 2024L   # the archive is frozen at 2024-12-31
boro_order <- c("BRONX", "BROOKLYN", "MANHATTAN", "QUEENS", "STATEN ISLAND")
boro_label <- c("Bronx", "Brooklyn", "Manhattan", "Queens", "Staten Island")

dot_alpha <- 0.30       # choice 6: this year's dots, and every dot of the single-layer maps
# Okabe-Ito colors: vermillion for the dots, grey for earlier years. The precinct outlines are lighter
# than the earlier years' grey so the two do not merge.
col_dot     <- "#D55E00"
col_earlier <- "#999999"
col_boro    <- "#000000"
col_pct     <- "grey80"
# Display settings (not the author's choices): dot sizes, and the earlier years' dots, which are background only.
anim  <- list(w_in = 8, h_in = 8.64, dpi = 125, size_cur = 1.6, size_earlier = 0.8, alpha_earlier = 0.08)
small <- list(size_cur = 0.7, size_earlier = 0.45, alpha_earlier = 0.15)
size_all <- 0.6
size_rep <- 0.4
# Frame size in pixels; H.264 needs even numbers.
anim$w_px <- round(anim$w_in * anim$dpi)
anim$h_px <- round(anim$h_in * anim$dpi)
stopifnot(anim$w_px %% 2 == 0, anim$h_px %% 2 == 0)

src_incidents <- "NYPD Shootings (2006-Present), NYC Open Data 5ucz-vwe8, built in 3edited/incidents.rds."
src_bounds    <- "Outlines: DCP borough boundaries (nybb_26d, heavy) and police precincts (nypp_26d, faint; the 2026 precincts in every year)."
# The unit (the author, 2026-12-25): NYPD places a shooting near an intersection at the intersection, and other
# shootings mostly at the middle of the nearest street segment (NYPD's footnotes to the shooting data).
unit_dot      <- "Unit: one dot per shooting incident, at the point NYPD records (an intersection or a midblock point); incidents at one point overlap."

# ---- data ----------------------------------------------------------------------------------------
section("data")
inc <- readRDS("3edited/incidents.rds")
arc <- readRDS("3edited/archive.rds")
boros <- st_read("1data/precinct_boundaries/nybb_26d/nybb_26d/nybb.shp", quiet = TRUE)
pcts  <- st_read("1data/precinct_boundaries/nypp_26d/nypp_26d/nypp.shp", quiet = TRUE)

check("boundary files are EPSG:2263", paste(st_crs(boros)$epsg, st_crs(pcts)$epsg), st_crs(boros)$epsg == 2263 && st_crs(pcts)$epsg == 2263)
check("borough file has the five boroughs", nrow(boros), nrow(boros) == 5)
cat(sprintf("precinct polygons: %d\n", nrow(pcts)))
check("incident_key unique in incidents", uniqueN(inc$incident_key), uniqueN(inc$incident_key) == nrow(inc))
check("year is the year of occur_date (choice 2)", sum(inc$year != as.integer(format(inc$occur_date, "%Y"))), all(inc$year == as.integer(format(inc$occur_date, "%Y"))))
check("every incident has a borough in the five", sum(!inc$boro %in% boro_order), all(inc$boro %in% boro_order))
check("every incident has state-plane coordinates", sum(is.na(inc$x_coord_cd) | is.na(inc$y_coord_cd)), !anyNA(inc$x_coord_cd) && !anyNA(inc$y_coord_cd))
check("every archive row has state-plane coordinates", sum(is.na(arc$x_coord_cd) | is.na(arc$y_coord_cd)), !anyNA(arc$x_coord_cd) && !anyNA(arc$y_coord_cd))
cat(sprintf("incidents: %d rows, %s to %s\n", nrow(inc), min(inc$occur_date), max(inc$occur_date)))
cat(sprintf("archive:   %d rows, %d incidents, %s to %s\n", nrow(arc), uniqueN(arc$incident_key), min(arc$occur_date), max(arc$occur_date)))

# The latest year is partial unless its incidents reach 31 December (NA: no partial year).
latest_year <- max(inc$year)
year_partial <- if (max(inc$occur_date) < as.Date(sprintf("%d-12-31", latest_year))) latest_year else NA_integer_
inc_fig <- inc[year >= first_year & year <= last_year]
cat(sprintf("incidents in the figures (%d-%d): %d; after %d, in the table only: %d\n",
            first_year, last_year, nrow(inc_fig), last_year, inc[year > last_year, .N]))
check(sprintf("no incident before %d", first_year), inc[year < first_year, .N], inc[year < first_year, .N] == 0)
check("no incident dated after today", max(inc$occur_date), max(inc$occur_date) <= Sys.Date())
check(sprintf("the figures' last year, %d, is complete (incidents dated later)", last_year), latest_year, latest_year > last_year)
cat(sprintf("latest year: %d, %s (last incident %s; partial unless the incidents reach 31 December)\n", latest_year,
            if (is.na(year_partial)) "complete" else "partial", max(inc$occur_date)))
# Reference count for the figures, taken from occur_date rather than the year column.
n_ref <- inc[occur_date >= as.Date(sprintf("%d-01-01", first_year)) & occur_date <= as.Date(sprintf("%d-12-31", last_year)), .N]

# ---- map frame -----------------------------------------------------------------------------------
# The frame is the bounding box of the five borough polygons, padded by 1,000 ft on each side.
bb <- st_bbox(boros)
pad <- 1000
frame_x <- c(bb[["xmin"]] - pad, bb[["xmax"]] + pad)
frame_y <- c(bb[["ymin"]] - pad, bb[["ymax"]] + pad)
in_frame <- function(x, y) x >= frame_x[1] & x <= frame_x[2] & y >= frame_y[1] & y <= frame_y[2]

section("every point falls inside the map frame")
check("incidents 2006-2025 inside the frame", inc_fig[!in_frame(x_coord_cd, y_coord_cd), .N], all(inc_fig[, in_frame(x_coord_cd, y_coord_cd)]))
arc_fig <- arc[year >= first_year & year <= archive_last_year]
check("archive rows inside the frame", arc_fig[!in_frame(x_coord_cd, y_coord_cd), .N], all(arc_fig[, in_frame(x_coord_cd, y_coord_cd)]))
check("incidents 2006-2025 inside a borough polygon", inc_fig[is.na(boro_polygon), .N], inc_fig[is.na(boro_polygon), .N] == 0)
arc_pts_sf <- st_as_sf(unique(arc_fig, by = "incident_key"), coords = c("x_coord_cd", "y_coord_cd"), crs = 2263)
cat(sprintf("archive incidents 2006-2024 outside every borough polygon (reported, no rule): %d\n",
            sum(lengths(st_intersects(arc_pts_sf, boros)) == 0)))
cat(sprintf("incidents 2006-2025 whose recorded borough differs from the polygon's: %d\n",
            inc_fig[!is.na(boro_polygon) & boro != boro_polygon, .N]))

# ---- table: incidents by year and borough --------------------------------------------------------
section("table: incidents by year and borough")
tab <- dcast(inc[, .N, by = .(year, boro = factor(boro, boro_order))], year ~ boro, value.var = "N", fill = 0L, drop = FALSE)
setnames(tab, boro_order, boro_label)
tab[, citywide := as.integer(rowSums(.SD)), .SDcols = boro_label]
tab[, partial_year := year %in% year_partial]
part_note <- if (is.na(year_partial)) "" else
  sprintf("partial year: %s to %s", min(inc[year == year_partial, occur_date]), max(inc[year == year_partial, occur_date]))
tab[, note := fifelse(partial_year, part_note, "")]
setcolorder(tab, c("year", "partial_year", boro_label, "citywide", "note"))
print(tab[, !"note"])
if (!is.na(year_partial)) cat(sprintf("note on %d: %s\n", year_partial, part_note))
check("table total equals the incidents in incidents.rds", sum(tab$citywide), sum(tab$citywide) == nrow(inc))
check("table years 2006-2025 sum to the incidents dated 2006-2025", sum(tab[year <= last_year, citywide]), sum(tab[year <= last_year, citywide]) == n_ref)
fwrite(tab, file.path(tab_dir, "map_incidents_by_year_boro.csv"))

# ---- shared layers -------------------------------------------------------------------------------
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
# Draw order: earlier years, then the precinct and borough outlines, then this year's dots on top.
fmt <- function(n) format(n, big.mark = ",", trim = TRUE)
caption_std <- paste(paste("Source:", src_incidents), src_bounds, unit_dot, sep = "\n")

frame_data <- function(y) {
  list(earlier = inc_fig[year < y, .(x_coord_cd, y_coord_cd)],
       current = inc_fig[year == y, .(x_coord_cd, y_coord_cd)])
}

# ---- (a) animation -------------------------------------------------------------------------------
section("(a) animation")
years <- first_year:last_year
frame_dir <- file.path(tempdir(), "map_frames")
unlink(frame_dir, recursive = TRUE)
dir.create(frame_dir)
frame_files <- character(0)
frame_counts <- integer(0)   # the count printed in each frame's title
frame_drawn <- integer(0)    # the dots of this year that ggplot actually drew in the frame
for (y in years) {
  d <- frame_data(y)
  p <- ggplot() +
    geom_point(data = d$earlier, aes(x_coord_cd, y_coord_cd), colour = col_earlier,
               alpha = anim$alpha_earlier, size = anim$size_earlier, stroke = 0) +
    base_layers() +
    geom_point(data = d$current, aes(x_coord_cd, y_coord_cd), colour = col_dot,
               alpha = dot_alpha, size = anim$size_cur, stroke = 0) +
    map_coord + map_theme +
    labs(title = sprintf("%d: %s shooting incidents", y, fmt(nrow(d$current))),
         subtitle = if (y == first_year) "Red-orange: this year's incidents." else
           sprintf("Red-orange: this year's incidents. Grey: %d-%d.", first_year, y - 1),
         caption = caption_std)
  f <- file.path(frame_dir, sprintf("frame_%d.png", y))
  ggsave(f, p, width = anim$w_in, height = anim$h_in, dpi = anim$dpi, type = "cairo")
  frame_files <- c(frame_files, f)
  frame_counts <- c(frame_counts, nrow(d$current))
  frame_drawn <- c(frame_drawn, nrow(na.omit(layer_data(p, 4)[, c("x", "y")])))   # layer 4: this year's dots
}
gif_file <- file.path(fig_dir, "map_animation.gif")
mp4_file <- file.path(fig_dir, "map_animation.mp4")
# One second per year in both files.
invisible(gifski(frame_files, gif_file = gif_file, width = anim$w_px, height = anim$h_px, delay = 1, loop = TRUE, progress = FALSE))
invisible(av_encode_video(frame_files, output = mp4_file, framerate = 1, verbose = FALSE))

check("frames drawn, one per year", length(frame_files), length(frame_files) == length(years))
check("dots drawn in the frames sum to the incidents dated 2006-2025", sum(frame_drawn), sum(frame_drawn) == n_ref)
check("each frame's title count equals the dots it drew", "by year", identical(frame_drawn, frame_counts))
check("frame counts equal the table's citywide counts", "by year", identical(frame_drawn, tab[match(years, year), citywide]))
# Count the distinct images in each file by decoding it. The MP4 encoder repeats the last image once to
# close the last second (the container reports 21 frames for 20 seconds), so consecutive copies count once.
distinct_frames <- function(f) {
  d <- file.path(tempdir(), paste0("decode_", tools::file_path_sans_ext(basename(f)), "_", tools::file_ext(f)))
  unlink(d, recursive = TRUE)
  av_log_level(16)   # errors only: keeps ffmpeg's banner out of the log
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
mp4_info <- av_media_info(mp4_file)
cat(sprintf("MP4: %.0f s at %.0f frame/s, %s frames in the container\n", mp4_info$duration, mp4_info$video$framerate, mp4_info$video$frames))
mp4_frames <- distinct_frames(mp4_file)
check("MP4 has 20 distinct frames", mp4_frames, mp4_frames == 20)
check("MP4 lasts 20 seconds", round(mp4_info$duration, 2), isTRUE(abs(mp4_info$duration - 20) < 0.5))
gif_frames <- distinct_frames(gif_file)
check("GIF has 20 distinct frames", gif_frames, gif_frames == 20)
cat(sprintf("GIF %.1f MB, MP4 %.1f MB\n", file.size(gif_file) / 2^20, file.size(mp4_file) / 2^20))

# ---- (b) small multiples -------------------------------------------------------------------------
section("(b) small multiples")
sm_earlier <- rbindlist(lapply(years, function(y) inc_fig[year < y, .(panel = y, x_coord_cd, y_coord_cd)]))
sm_current <- inc_fig[, .(panel = year, x_coord_cd, y_coord_cd)]
panel_lab <- setNames(sprintf("%d: %s", years, fmt(tab[match(years, year), citywide])), years)
p_sm <- ggplot() +
  geom_point(data = sm_earlier, aes(x_coord_cd, y_coord_cd), colour = col_earlier,
             alpha = small$alpha_earlier, size = small$size_earlier, stroke = 0) +
  base_layers(boro_lw = 0.3, pct_lw = 0.08) +
  geom_point(data = sm_current, aes(x_coord_cd, y_coord_cd), colour = col_dot,
             alpha = dot_alpha, size = small$size_cur, stroke = 0) +
  facet_wrap(~panel, ncol = 5, labeller = as_labeller(panel_lab)) +
  map_coord + map_theme +
  theme(strip.text = element_text(face = "bold", size = rel(1.1), margin = margin(4, 0, 4, 0)),
        panel.spacing = unit(6, "pt")) +
  labs(title = sprintf("Shooting incidents in New York City by year, %d-%d", first_year, last_year),
       subtitle = "Each panel: that year's incidents in red-orange, all earlier years since 2006 in grey. Panel title: year and number of incidents.",
       caption = caption_std)
ggsave(file.path(fig_dir, "map_by_year.png"), p_sm, width = 15, height = 13.6, dpi = 200, type = "cairo")
n_panels <- length(unique(ggplot_build(p_sm)$layout$layout$PANEL))
check("small multiples have 20 panels", n_panels, n_panels == 20)

# ---- (c) every incident --------------------------------------------------------------------------
section("(c) every incident 2006-2025")
p_all <- ggplot() +
  base_layers() +
  geom_point(data = inc_fig, aes(x_coord_cd, y_coord_cd), colour = col_dot, alpha = dot_alpha, size = size_all, stroke = 0) +
  map_coord + map_theme +
  labs(title = sprintf("Every shooting incident in New York City, %d-%d (%s incidents)", first_year, last_year, fmt(nrow(inc_fig))),
       subtitle = sprintf("One dot per incident at %d%% opacity, no jitter: darker spots are where dots overlap,\nfrom repeated incidents on a block or from neighbouring blocks.",
                          round(100 * dot_alpha)),
       caption = caption_std)
ggsave(file.path(fig_dir, "map_all_years.png"), p_all, width = 10, height = 10.6, dpi = 250, type = "cairo")
n_drawn_all <- nrow(na.omit(layer_data(p_all, 3)[, c("x", "y")]))   # layer 3: the dots
check("map_all_years draws the incidents dated 2006-2025", n_drawn_all, n_drawn_all == n_ref)

# ---- (d) the archive map, four ways --------------------------------------------------------------
section("(d) replication four ways")
# Both sources are cut to 2006-2024, the archive's period, so the panels cover the same years.
inc_rep <- inc[year >= first_year & year <= archive_last_year]
n_arc_rows <- nrow(arc_fig)
n_arc_inc  <- uniqueN(arc_fig$incident_key)
rows_per_inc <- n_arc_rows / n_arc_inc
# Points of the shared incidents: the archive repeats one point within an incident, so compare per incident.
arc_pts <- unique(arc[, .(incident_key, ax = x_coord_cd, ay = y_coord_cd)])
check("the archive gives one point per incident", nrow(arc_pts), nrow(arc_pts) == uniqueN(arc$incident_key))
shared <- merge(arc_pts, inc[, .(incident_key, x_coord_cd, y_coord_cd)], by = "incident_key")
shared[, dist_ft := sqrt((ax - x_coord_cd)^2 + (ay - y_coord_cd)^2)]
n_shared <- nrow(shared)
n_differ <- shared[dist_ft > 1, .N]
share_differ <- n_differ / n_shared
cat(sprintf("archive rows %d-%d: %s; incidents: %s; rows per incident: %.3f\n", first_year, archive_last_year, fmt(n_arc_rows), fmt(n_arc_inc), rows_per_inc))
cat(sprintf("shared incidents: %s; points more than 1 ft apart: %s (%.1f%%); more than 300 ft: %s; more than 1 mile: %s\n",
            fmt(n_shared), fmt(n_differ), 100 * share_differ, fmt(shared[dist_ft > 300, .N]), fmt(shared[dist_ft > 5280, .N])))
# Midblock (the author, 2026-12-25): these two counts are reported against the build of 2026-12-10, not checked, so
# a revision of old records by NYPD does not stop the build.
cat(sprintf("shared incidents: %s (build of 2026-12-10: 23,297; difference %+d)\n", fmt(n_shared), n_shared - 23297L))
cat(sprintf("points apart by more than 1 ft: %s (build of 2026-12-10: 9,155; difference %+d)\n", fmt(n_differ), n_differ - 9155L))
cat(sprintf("incident table, %d-%d: %s incidents\n", first_year, archive_last_year, fmt(nrow(inc_rep))))

src_lab <- c(arc = sprintf("Archived table: one dot per row (%s rows)", fmt(n_arc_rows)),
             inc = sprintf("Incident table: one dot per incident (%s incidents)", fmt(nrow(inc_rep))))
alpha_lab <- c(opaque = "Opaque dots", transparent = sprintf("Dots at %d%% opacity", round(100 * dot_alpha)))
rep_dt <- rbindlist(list(
  arc_fig[, .(source = "arc", x_coord_cd, y_coord_cd)],
  inc_rep[, .(source = "inc", x_coord_cd, y_coord_cd)]))
rep_dt <- rbindlist(list(copy(rep_dt)[, look := "opaque"], copy(rep_dt)[, look := "transparent"]))
rep_dt[, `:=`(source = factor(source, names(src_lab)), look = factor(look, names(alpha_lab)))]
rep_dt[, a := fifelse(look == "opaque", 1, dot_alpha)]
p_rep <- ggplot() +
  base_layers(boro_lw = 0.4, pct_lw = 0.1) +
  geom_point(data = rep_dt, aes(x_coord_cd, y_coord_cd, alpha = a), colour = col_dot, size = size_rep, stroke = 0) +
  scale_alpha_identity() +
  facet_grid(source ~ look, labeller = labeller(source = src_lab, look = alpha_lab)) +
  map_coord + map_theme +
  theme(strip.text = element_text(face = "bold", size = rel(1.05), margin = margin(4, 4, 4, 4)),
        strip.text.y = element_text(angle = -90)) +
  labs(title = sprintf("The shooting map drawn four ways, %d-%d", first_year, archive_last_year),
       subtitle = "Top: the archived table as served. Bottom: one dot per incident from the incident table. Both cover 2006-2024, the archive's period.",
       caption = paste0(
         "Source, top row: ARCHIVED_NYPD Shooting Incident Data (Historic), NYC Open Data 833y-fsy8, frozen at 2024-12-31, built in 3edited/archive.rds. It repeats an incident once per victim-offender pair: ",
         sprintf("%s rows for %s incidents, %.2f rows per incident.", fmt(n_arc_rows), fmt(n_arc_inc), rows_per_inc), "\n",
         sprintf("Its points differ from the incident table's by more than 1 ft for %s of %s shared incidents (%.0f%%); %s by more than 300 ft.",
                 fmt(n_differ), fmt(n_shared), 100 * share_differ, fmt(shared[dist_ft > 300, .N])), "\n",
         "So the two rows differ in two ways at once, the unit of a dot and where some points lie; the figure does not separate the two.\n",
         "Source, bottom row: ", src_incidents, "\n", src_bounds, "\n",
         "Unit: top, one dot per archive row; bottom, one dot per shooting incident. Points are the points NYPD records (intersections or midblock points)."))
ggsave(file.path(fig_dir, "map_replication_4ways.png"), p_rep, width = 14, height = 15, dpi = 200, type = "cairo")
# Panels of facet_grid(source ~ look), row by row: archive opaque, archive 30%, incidents opaque, incidents 30%.
rep_drawn <- as.data.table(na.omit(layer_data(p_rep, 3)[, c("x", "y", "PANEL")]))[, .N, keyby = PANEL]$N   # layer 3: the dots
check("replication panels draw the rows they should", paste(rep_drawn, collapse = " "),
      identical(rep_drawn, c(n_arc_rows, n_arc_rows, nrow(inc_rep), nrow(inc_rep))))

# ---- outputs -------------------------------------------------------------------------------------
section("outputs")
outs <- c(gif_file, mp4_file, file.path(fig_dir, c("map_by_year.png", "map_all_years.png", "map_replication_4ways.png")),
          file.path(tab_dir, "map_incidents_by_year_boro.csv"))
for (f in outs) check(sprintf("written by this run, not empty: %s", basename(f)), sprintf("%.0f KB", file.size(f) / 1024),
                      file.exists(f) && file.size(f) > 0 && file.mtime(f) >= run_start - 1)
unlink(frame_dir, recursive = TRUE)

section("result")
if (length(fails) > 0) stop(sprintf("%d check(s) failed: %s", length(fails), paste(fails, collapse = "; ")))
cat("all checks pass\n")
