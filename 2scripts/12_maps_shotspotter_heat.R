# 12_maps_shotspotter_heat.R
#
# Heat-map version of the ShotSpotter maps of 11_maps_shotspotter.R: each precinct coloured by its share of the
# year's citywide shooting incidents, with the 14 launch precincts and the 2022 coverage zones outlined (the
# author's answers of 2026-12-23). Describes only: nothing is estimated or tested.
#
# Reads:   3edited/incidents.rds                          one row per incident (02_build.R)
#          3edited/shotspotter_zones_2022.gpkg            the traced 2022 coverage zones (11_maps_shotspotter.R)
#          1data/precinct_boundaries/nybb_26d/            borough polygons (DCP, 2026 vintage)
#          1data/precinct_boundaries/nypp_26d/            police precinct polygons (DCP, 2026 vintage)
#          1data/hand/launch_precincts_2015.csv          the audit's 14 launch precincts (md5 checked against its manifest row)
#          4analysis/Tables/map_incidents_by_year_boro.csv   citywide counts by year (03_maps.R; a check)
#          1data/shotspotter/manifest.csv                 the md5 of the launch-precinct file
#          3edited/shotspotter_map3_fit.rds               the number of traced zones (11_maps_shotspotter.R; a check)
# Writes:  4analysis/Figures/map_shotspotter_heat_main.png     2006, 2013, 2015, 2016, 2025
#          4analysis/Figures/map_shotspotter_heat_by_year.png  2006-2025, 20 panels
#          4analysis/Tables/map_shotspotter_heat_shares.csv    one row per precinct and year, 2006 to the latest year (labelled if partial)
#
# Choices (the author's answers, 2026-12-23):
#   - the colour is the precinct's incidents as a percent of that year's citywide incidents;
#   - each incident is placed by its point in the 2026 precinct polygons, so every year has the same 78 shapes
#     (the table's precinct is this point precinct, not the one NYPD recorded);
#   - one fixed, continuous colour scale for every panel, from 0 to the largest share in 2006-2025;
#   - both outlines kept: the 14 launch precincts (blue) and the 2022 zones (green, dashed).
# The palette is ColorBrewer's sequential YlOrBr (light to dark), not viridis, so the blue and green outlines stay
# visible over the fill (the author, 2026-12-25): YlOrBr, not YlOrRd, whose dark red reads as a news heat map.
#
# Run from the repo root:  Rscript 2scripts/12_maps_shotspotter_heat.R > 3logs/12_maps_shotspotter_heat.log 2>&1

library(data.table)
library(sf)
library(ggplot2)

# Midblock: run from the repo root; the build makes its own folders, which git ignores.
stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
for (d in c("1data", "3edited", "3logs", "4analysis")) dir.create(d, showWarnings = FALSE, recursive = TRUE)
fig_dir <- "4analysis/Figures"
tab_dir <- "4analysis/Tables"
ss_dir  <- "1data/shotspotter"
for (d in c(fig_dir, tab_dir)) dir.create(d, showWarnings = FALSE, recursive = TRUE)
run_start <- Sys.time()
pk <- c("data.table", "sf", "ggplot2")
cat(R.version.string, "|", paste(sprintf("%s %s", pk, sapply(pk, function(p) as.character(packageVersion(p)))), collapse = ", "),
    "| run", format(run_start, "%Y-%m-%d %H:%M:%S %Z"), "\n")

# Checks: pass = NULL is reported with no rule; otherwise one TRUE or FALSE, and a rule that cannot be
# evaluated fails. The script stops at the end if any failed.
checks <- list()
check <- function(name, value, pass = NULL, note = "") {
  pass <- if (is.null(pass)) NA else length(pass) == 1 && isTRUE(pass)
  value <- if (length(value) == 1) as.character(value) else "(not one value)"
  checks[[length(checks) + 1]] <<- data.table(check = name, value = value, pass = pass, note = paste(note, collapse = " "))
  cat(sprintf("%-74s %-16s %s %s\n", name, value, ifelse(is.na(pass), "", ifelse(pass, "PASS", "FAIL")), paste(note, collapse = " ")))
}
section <- function(x) cat("\n==== ", x, " ", strrep("=", max(0, 90 - nchar(x))), "\n", sep = "")
fmt <- function(x) format(x, big.mark = ",", scientific = FALSE, trim = TRUE)
md5 <- function(path) unname(tools::md5sum(path))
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
main_years <- c(2006L, 2013L, 2015L, 2016L, 2025L)   # the author's main comparison, as in 11_maps_shotspotter.R
launch_day <- "16 March 2015"
n_precincts <- 78L
n_launch <- 14L
col_boro   <- "#000000"
col_pct    <- "grey55"   # precinct borders over the fill
col_launch <- "#0072B2"  # Okabe-Ito blue, as in 11_maps_shotspotter.R
col_zone   <- "#009E73"  # Okabe-Ito bluish green

src_incidents <- "NYPD Shootings (2006-Present), NYC Open Data 5ucz-vwe8, built in 3edited/incidents.rds."
src_bounds    <- "Outlines: DCP borough boundaries (nybb_26d, heavy) and police precincts (nypp_26d, the 2026 precincts in every year)."

# ---- data ----------------------------------------------------------------------------------------
section("data")
inc <- readRDS("3edited/incidents.rds")
boros <- st_read("1data/precinct_boundaries/nybb_26d/nybb_26d/nybb.shp", quiet = TRUE)
pcts  <- st_read("1data/precinct_boundaries/nypp_26d/nypp_26d/nypp.shp", quiet = TRUE)
pcts$Precinct <- as.integer(pcts$Precinct)
zones <- st_read("3edited/shotspotter_zones_2022.gpkg", layer = "zones", quiet = TRUE)
check("layers are EPSG:2263", paste(st_crs(boros)$epsg, st_crs(pcts)$epsg, st_crs(zones)$epsg),
      st_crs(boros)$epsg == 2263 && st_crs(pcts)$epsg == 2263 && st_crs(zones)$epsg == 2263)
check("precinct file: 78 polygons, one per precinct", nrow(pcts), nrow(pcts) == n_precincts && uniqueN(pcts$Precinct) == n_precincts)
n_zones_fit <- sum(readRDS("3edited/shotspotter_map3_fit.rds")$networks$kept)
check("zones file: as many zones as 11_maps_shotspotter.R kept networks", nrow(zones), nrow(zones) == n_zones_fit)
check("incident_key unique in incidents", uniqueN(inc$incident_key), uniqueN(inc$incident_key) == nrow(inc))
check("every incident has state-plane coordinates", sum(is.na(inc$x_coord_cd) | is.na(inc$y_coord_cd)), !anyNA(inc$x_coord_cd) && !anyNA(inc$y_coord_cd))
check("year equals the year of occur_date, every row", inc[year != as.integer(format(occur_date, "%Y")), .N],
      inc[year != as.integer(format(occur_date, "%Y")), .N] == 0)
check("incidents with no recorded precinct", sum(is.na(inc$precinct)), NULL)
n_ref <- inc[occur_date >= as.Date(sprintf("%d-01-01", first_year)) & occur_date <= as.Date(sprintf("%d-12-31", last_year)), .N]
check("incidents 2006-2025 (year) equal those dated 2006-2025", inc[year >= first_year & year <= last_year, .N],
      inc[year >= first_year & year <= last_year, .N] == n_ref, "23,988 in 3logs/03_maps.log")

man <- fread(file.path(ss_dir, "manifest.csv"), colClasses = "character")
lp_path <- file.path("1data/hand", "launch_precincts_2015.csv")
check("launch_precincts_2015.csv: md5 matches its manifest row", md5(lp_path), identical(man[file == "launch_precincts_2015.csv", md5], md5(lp_path)))
lp <- fread(lp_path, encoding = "UTF-8")
check("launch precincts: 14, all in nypp_26d", nrow(lp), nrow(lp) == n_launch && all(lp$precinct %in% pcts$Precinct))
launch_sf <- pcts[pcts$Precinct %in% lp$precinct, ]

bb <- st_bbox(boros)
frame_x <- c(bb[["xmin"]] - 1000, bb[["xmax"]] + 1000)
frame_y <- c(bb[["ymin"]] - 1000, bb[["ymax"]] + 1000)
in_frame <- function(x, y) x >= frame_x[1] & x <= frame_x[2] & y >= frame_y[1] & y <= frame_y[2]
bbox_in_frame <- function(g) { b <- st_bbox(g); in_frame(b[["xmin"]], b[["ymin"]]) && in_frame(b[["xmax"]], b[["ymax"]]) }
check("precincts, zones and launch outline inside the frame", "", bbox_in_frame(pcts) && bbox_in_frame(zones) && bbox_in_frame(launch_sf))

# ---- precinct of each incident, by its point -----------------------------------------------------
section("precinct of each incident, by its point (2026 polygons)")
pts <- st_as_sf(inc[, .(incident_key, x_coord_cd, y_coord_cd)], coords = c("x_coord_cd", "y_coord_cd"), crs = 2263)
hit <- st_intersects(pts, pcts)
check("every incident falls in exactly one 2026 precinct polygon", sprintf("%d none, %d several", sum(lengths(hit) == 0), sum(lengths(hit) > 1)),
      all(lengths(hit) == 1))
inc[, pct26 := pcts$Precinct[vapply(hit, function(i) i[1], 0L)]]
moved <- inc[pct26 != precinct, .N, by = .(recorded = precinct, by_point = pct26)][order(-N)]
check("incidents placed in a different precinct than NYPD recorded", fmt(sum(moved$N)), NULL,
      sprintf("largest: recorded %d, point in %d (%d)", moved$recorded[1], moved$by_point[1], moved$N[1]))
print(head(moved, 10), class = FALSE)
n_moved_fig <- inc[year >= first_year & year <= last_year & pct26 != precinct, .N]
check("incidents 2006-2025 placed in a different precinct than NYPD recorded (caption)", fmt(n_moved_fig), NULL)

# ---- table: shares by precinct and year ----------------------------------------------------------
section("table: map_shotspotter_heat_shares.csv")
# Every year from first_year to the latest; the latest is partial unless its incidents reach 31 December
# (as in 03_maps.R; NA: no partial year).
latest_year <- max(inc$year)
year_partial <- if (max(inc$occur_date) < as.Date(sprintf("%d-12-31", latest_year))) latest_year else NA_integer_
check("no incident dated after today", format(max(inc$occur_date)), max(inc$occur_date) <= Sys.Date())
check(sprintf("the figures' last year, %d, is complete (incidents dated later)", last_year), latest_year, latest_year > last_year)
check("latest year: partial unless its incidents reach 31 December", sprintf("%d, %s", latest_year,
      if (is.na(year_partial)) "complete" else "partial"), NULL, sprintf("last incident %s", max(inc$occur_date)))
grid <- CJ(precinct = sort(pcts$Precinct), year = first_year:latest_year)
cnt <- inc[year >= first_year & year <= latest_year, .(incidents = .N), by = .(precinct = pct26, year)]
sh <- merge(grid, cnt, by = c("precinct", "year"), all.x = TRUE)
sh[is.na(incidents), incidents := 0L]
sh[, citywide := sum(incidents), by = year]
sh[, share_pct := 100 * incidents / citywide]
sh[, partial_year := year %in% year_partial]
sh[, launch_precinct := precinct %in% lp$precinct]
part_note <- if (is.na(year_partial)) "" else
  sprintf("partial year: %s to %s", min(inc[year == year_partial, occur_date]), max(inc[year == year_partial, occur_date]))
sh[, note := fifelse(partial_year, part_note, "")]
setcolorder(sh, c("precinct", "year", "partial_year", "launch_precinct", "incidents", "citywide", "share_pct"))
check(sprintf("table: one row per precinct and year, %d-%d", first_year, latest_year), nrow(sh), nrow(sh) == n_precincts * (latest_year - first_year + 1))
check("table: incidents sum to the incidents in incidents.rds", sum(sh$incidents), sum(sh$incidents) == inc[year >= first_year & year <= latest_year, .N])
sums <- sh[, .(s = sum(share_pct)), by = year]
check("table: shares sum to 100% every year (true by construction; the incident total above is the real check)", sprintf("%.10f max error", max(abs(sums$s - 100))), max(abs(sums$s - 100)) < 1e-9)
ref <- fread(file.path(tab_dir, "map_incidents_by_year_boro.csv"))
cmp_ref <- merge(unique(sh[, .(year, citywide)]), ref[, .(year, ref = citywide)], by = "year")
check("citywide counts equal map_incidents_by_year_boro.csv (03_maps.R), every year", cmp_ref[citywide != ref, .N],
      nrow(cmp_ref) == uniqueN(sh$year) && cmp_ref[citywide != ref, .N] == 0)
ls_year <- sh[, .(launch_share = sum(share_pct[launch_precinct])), by = year]
cat("share of incidents in the 14 launch precincts, by point (%):", paste(ls_year$year, sprintf("%.1f", ls_year$launch_share), collapse = "; "), "\n")
for (y in main_years) {
  top <- sh[year == y][order(-share_pct)][1:5]
  cat(sprintf("%d, five largest shares: %s\n", y, paste(sprintf("%d (%.1f%%)", top$precinct, top$share_pct), collapse = ", ")))
}
if (any(rbindlist(checks)$pass == FALSE, na.rm = TRUE)) stop("a check failed before the table was written (see above)")
out <- copy(sh)[, share_pct := round(share_pct, 4)]
fwrite(out, file.path(tab_dir, "map_shotspotter_heat_shares.csv"))
describe_saved(out[, !"note"], "4analysis/Tables/map_shotspotter_heat_shares.csv", c("precinct", "year"), nrow(cnt),
               sprintf("rows before: the non-empty cells; %d of %d cells zero-filled; the citywide counts equal map_incidents_by_year_boro.csv (checked above); no benchmark for the precinct shares",
                       nrow(grid) - nrow(cnt), nrow(grid)))

# ---- figures -------------------------------------------------------------------------------------
section("figures")
heat <- merge(pcts[, "Precinct"], sh[year <= last_year, .(Precinct = precinct, year, share_pct)], by = "Precinct")
lim <- c(0, max(sh[year <= last_year, share_pct]))
check("colour scale: 0 to the largest share in 2006-2025 (%)", sprintf("%.2f", lim[2]), NULL,
      sprintf("precinct %d in %d", sh[year <= last_year][which.max(share_pct), precinct], sh[year <= last_year][which.max(share_pct), year]))
outl <- rbind(st_sf(layer = "zones", geometry = st_geometry(zones)),       # zones first, so the launch outline is drawn over them
              st_sf(layer = "launch", geometry = st_geometry(launch_sf)))
outl$layer <- factor(outl$layer, c("launch", "zones"))
lab_outl <- c(launch = "The 14 precincts where ShotSpotter launched in 2015 (audit list)",
              zones = "ShotSpotter coverage zones as of 2022, traced from the audit's Map III (approximate)")
year_counts <- unique(sh[year <= last_year, .(year, citywide)])
panel_lab <- function(ys, launch_note) setNames(sprintf("%d: %s incidents%s", ys, fmt(year_counts[match(ys, year), citywide]),
                                                        ifelse(ys == 2015L, launch_note, "")), ys)
heat_layers <- function(lw_pct, lw_boro, lw_launch, lw_zone) list(
  geom_sf(aes(fill = share_pct), colour = col_pct, linewidth = lw_pct),
  geom_sf(data = boros, fill = NA, colour = col_boro, linewidth = lw_boro, inherit.aes = FALSE),
  geom_sf(data = zones, fill = NA, colour = "white", linewidth = lw_zone * 1.6, inherit.aes = FALSE),   # white under the dashes
  geom_sf(data = outl, aes(colour = layer, linetype = layer, linewidth = layer), fill = NA, inherit.aes = FALSE),
  scale_fill_distiller("Share of the year's citywide shooting incidents (%)", palette = "YlOrBr", direction = 1, limits = lim),
  scale_colour_manual(NULL, values = c(launch = col_launch, zones = col_zone), labels = lab_outl),
  scale_linetype_manual(NULL, values = c(launch = "solid", zones = "22"), labels = lab_outl),
  scale_linewidth_manual(NULL, values = c(launch = lw_launch, zones = lw_zone), labels = lab_outl),
  guides(fill = guide_colourbar(direction = "horizontal", title.position = "top", barwidth = unit(16, "lines"), barheight = unit(0.8, "lines"), order = 1),
         colour = guide_legend(direction = "vertical", order = 2), linetype = guide_legend(direction = "vertical", order = 2),
         linewidth = guide_legend(direction = "vertical", order = 2))
)
map_coord <- coord_sf(crs = 2263, datum = NA, xlim = frame_x, ylim = frame_y, expand = FALSE)
map_theme <- theme_void(base_size = 11) +
  theme(plot.background = element_rect(fill = "white", colour = NA),
        plot.title = element_text(face = "bold", size = rel(1.3)),
        plot.caption = element_text(hjust = 0, size = rel(0.75), colour = "grey30"),
        plot.margin = margin(10, 10, 10, 10),
        strip.text = element_text(face = "bold", size = rel(1.1), margin = margin(4, 0, 4, 0)),
        panel.spacing = unit(6, "pt"),
        legend.position = "bottom", legend.box = "horizontal", legend.key.width = unit(2.2, "lines"),
        legend.text = element_text(size = rel(0.9)))
caption_all <- paste(
  paste("Source:", src_incidents), src_bounds,
  sprintf("Colour: each precinct's incidents as a percent of the year's citywide incidents; the shares sum to 100%% in every panel. One scale for all panels, 0 to %.1f%%.", lim[2]),
  sprintf("Each incident is placed by its point in the 2026 precincts, so later boundary changes apply to every year (the 78th expanded in September 2012, the 121st created in July 2013, the 116th in December 2024);"),
  sprintf("%s incidents in %d-%d sit in a different precinct than NYPD recorded. Shares are of counts, not per area or per resident.", fmt(n_moved_fig), first_year, last_year),
  "Blue: the 14 launch precincts listed by the NYC Comptroller's audit FP23-074A (June 2024, report p. 16); small blue shapes in Jamaica Bay and the East River are islands within them.",
  "Green dashed: the 2022 coverage zones traced from the audit's Map III (approximate; see map_shotspotter_trace_check.png).",
  sprintf("ShotSpotter went live in the Bronx on %s, and Brooklyn was to follow the next week (mayor's press release; AP). Unit: police precinct (2026 boundaries), one share per precinct and year.", launch_day),
  sep = "\n")
panel_rows <- function(p) as.integer(table(layer_data(p, 1)$PANEL))   # precinct polygons drawn per panel
drawn_ok <- function(p, ys) {   # on the built plot: panels in year order, every fill on the scale, every outline in every panel
  b <- ggplot_build(p); f <- b$data[[1]]$fill
  identical(as.integer(as.character(b$layout$layout$year)), as.integer(sort(ys))) && !anyNA(f) && !any(f == "grey50") &&
    all(as.integer(table(b$data[[2]]$PANEL)) == nrow(boros)) && all(as.integer(table(b$data[[3]]$PANEL)) == nrow(zones)) &&
    all(as.integer(table(b$data[[4]]$PANEL)) == nrow(outl))
}

p_main <- ggplot(heat[heat$year %in% main_years, ]) +
  heat_layers(0.08, 0.35, 0.55, 0.35) +
  facet_wrap(~year, ncol = 3, labeller = as_labeller(panel_lab(main_years, sprintf(" (launch %s)", launch_day)))) +
  map_coord + map_theme +
  labs(title = "Each precinct's share of the year's shooting incidents in New York City, five years, with the precincts where ShotSpotter launched in 2015",
       subtitle = "Darker: a larger share of that year's citywide incidents. Panel title: year and number of incidents citywide.",
       caption = caption_all)
f_main <- file.path(fig_dir, "map_shotspotter_heat_main.png")
ggsave(f_main, p_main, width = 15, height = 13.5, dpi = 200, type = "cairo")
r_main <- panel_rows(p_main)
check("main figure: 5 panels of 78 precincts", paste(unique(r_main), collapse = " "), length(r_main) == 5 && all(r_main == n_precincts))
check("main figure: panels in year order, every fill on the scale, all outlines in every panel", "", drawn_ok(p_main, main_years))

years <- first_year:last_year
p_all <- ggplot(heat) +
  heat_layers(0.06, 0.3, 0.4, 0.25) +
  facet_wrap(~year, ncol = 5, labeller = as_labeller(panel_lab(years, " (launch)"))) +
  map_coord + map_theme +
  labs(title = sprintf("Each precinct's share of the year's shooting incidents in New York City, %d-%d, with the precincts where ShotSpotter launched in 2015", first_year, last_year),
       subtitle = "Darker: a larger share of that year's citywide incidents. Panel title: year and number of incidents citywide.",
       caption = caption_all)
f_all <- file.path(fig_dir, "map_shotspotter_heat_by_year.png")
ggsave(f_all, p_all, width = 15, height = 16, dpi = 200, type = "cairo")
r_all <- panel_rows(p_all)
check("by-year figure: 20 panels of 78 precincts", paste(unique(r_all), collapse = " "), length(r_all) == 20 && all(r_all == n_precincts))
check("by-year figure: panels in year order, every fill on the scale, all outlines in every panel", "", drawn_ok(p_all, years))

# ---- outputs -------------------------------------------------------------------------------------
section("outputs")
outs <- c(f_main, f_all, file.path(tab_dir, "map_shotspotter_heat_shares.csv"))
for (f in outs) check(sprintf("written by this run, not empty: %s", basename(f)), sprintf("%.0f KB", file.size(f) / 1024),
                      file.exists(f) && file.size(f) > 0 && file.mtime(f) >= run_start - 1)

section("result")
res <- rbindlist(checks)
fails <- res[pass == FALSE]
cat(sprintf("%d checks with a rule: %d pass, %d fail\n", sum(!is.na(res$pass)), sum(res$pass, na.rm = TRUE), nrow(fails)))
if (nrow(fails) > 0) {
  print(fails[, .(check, value, note)], class = FALSE)
  stop("checks failed")
}
cat("all checks pass\n")
