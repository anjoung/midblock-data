# 10_nycha_maps.R
#
# Maps and tables of the NYCHA housing layer (the author's choices of 2026-12-10). Description only: where the developments are, when they opened, how
# big they are, and which left NYCHA in 2006-2025. Shootings appear only as the background of two figures;
# no shooting is classified as in or near NYCHA (the author, 2026-12-10).
#
# Reads:   3edited/nycha_developments.rds, nycha_footprints.rds, nycha_dev_year.rds,  (09_nycha_build.R)
#          nycha_stated_totals.rds
#          3edited/incidents.rds                                                     (02_build.R)
#          1data/precinct_boundaries/nybb_26d, nypp_26d                              borough and precinct outlines
# Writes:  4analysis/Figures/nycha_map_developments.png   developments standing in 2025, by decade opened
#          4analysis/Figures/nycha_map_exits.png          developments that left other than by PACT/RAD
#          4analysis/Figures/nycha_overlay_all_years.png  shootings 2006-2025 with NYCHA developments on top
#          4analysis/Figures/nycha_border_zooms.png       four borough borders: shootings and NYCHA outlines
#          4analysis/Tables/nycha_developments.csv        one row per development (the report table)
#          4analysis/Tables/nycha_by_boro.csv             developments, apartments, residents by borough and decade
#          4analysis/Tables/nycha_by_year_boro.csv        NYCHA's portfolio by borough in each Data Book edition
#          4analysis/Tables/nycha_exits.csv               every development that left, with year, type and source
#
# Choices (the author's): P4 dot area by total apartments; P5 five Okabe-Ito colors by decade opened, a black ring
# for PACT/RAD conversions; citywide maps draw dots, zoom-ins draw outlines. Figures end at 2025.
# The four tables are made in every build: they read only files that 09 builds alike with or without the
# hand-saved NYCHA files. The figures and one check need Columbia's 2011 outlines, which 09's nycha_footprints.rds
# holds only with the hand-saved files, so without them no figure is drawn (the author, 2026-12-29).
# Run from the repo root:  Rscript 2scripts/10_nycha_maps.R > 3logs/10_nycha_maps.log 2>&1

library(data.table)
library(sf)
library(ggplot2)
library(patchwork)

# Midblock: run from the repo root; the build makes its own folders, which git ignores.
stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
for (d in c("1data", "3edited", "3logs", "4analysis")) dir.create(d, showWarnings = FALSE, recursive = TRUE)
fig_dir <- "4analysis/Figures"
tab_dir <- "4analysis/Tables"
dir.create(fig_dir, showWarnings = FALSE, recursive = TRUE)
dir.create(tab_dir, showWarnings = FALSE, recursive = TRUE)
run_start <- Sys.time()
cat("R", R.version$major, ".", R.version$minor, " | data.table ", as.character(packageVersion("data.table")),
    " | sf ", as.character(packageVersion("sf")), " | ggplot2 ", as.character(packageVersion("ggplot2")),
    " | patchwork ", as.character(packageVersion("patchwork")), " | run ", format(run_start, "%Y-%m-%d %H:%M:%S %Z"), "\n", sep = "")

checks <- list()
check <- function(name, value, pass = NULL, note = "") {
  pass <- if (is.null(pass)) NA else length(pass) == 1 && isTRUE(pass)
  value <- if (length(value) == 1) as.character(value) else "(not one value)"
  checks[[length(checks) + 1]] <<- data.table(check = name, value = value, pass = pass, note = paste(note, collapse = " "))
  cat(sprintf("%-70s %-12s %s %s\n", name, value, ifelse(is.na(pass), "", ifelse(pass, "PASS", "FAIL")), paste(note, collapse = " ")))
}
section <- function(x) cat("\n==== ", x, " ", strrep("=", max(0, 90 - nchar(x))), "\n", sep = "")
fmt <- function(n) format(n, big.mark = ",", trim = TRUE)

# ---- Settings -----------------------------------------------------------------------------------------
first_year <- 2006L
last_year <- 2025L
boro_order <- c("BRONX", "BROOKLYN", "MANHATTAN", "QUEENS", "STATEN ISLAND")
boro_label <- c("Bronx", "Brooklyn", "Manhattan", "Queens", "Staten Island")
# Okabe-Ito. Decades (P5): orange, sky blue, bluish green, blue, reddish purple.
decade_lv  <- c("before 1950", "1950s", "1960s", "1970s", "1980 and later")
decade_col <- setNames(c("#E69F00", "#56B4E9", "#009E73", "#0072B2", "#CC79A7"), decade_lv)
col_shoot <- "#D55E00"   # shootings, as in 03_maps.R
col_nycha <- "#0072B2"   # NYCHA on the overlays
col_boro <- "#000000"
col_pct <- "grey80"
shoot_alpha <- 0.30      # the author's choice 6 for the shooting maps
fate_col <- c("demolished, all or part" = "#D55E00", "rehabilitated (NYCHA's note)" = "#009E73", "fate of buildings not stated" = "#999999")
shoot_size <- 0.6        # display: as the all-years map of 03_maps.R
# Names in title case, keeping Roman numerals and acronyms ("Franklin Avenue III MHOP").
nice_name <- function(x) {
  x <- tools::toTitleCase(tolower(x))
  x <- gsub("\\b(i|ii|iii|iv|v|vi|vii|viii|ix|x)\\b", "\\U\\1", x, perl = TRUE, ignore.case = TRUE)
  gsub("\\b(Mhop|Uac|Pss|Cda|Llc|Fha|Rad|Pact)\\b", "\\U\\1", x, perl = TRUE)
}
# A set of numbers as runs: 2, 3, 10, 11, 12 -> "2-3, 10-12".
runs <- function(v) {
  v <- sort(v); br <- c(0, which(diff(v) != 1), length(v))
  paste(vapply(seq_len(length(br) - 1), function(i) { a <- v[br[i] + 1]; b <- v[br[i + 1]]; if (a == b) as.character(a) else paste0(a, "-", b) }, ""), collapse = ", ")
}
max_dot <- 7             # display: the largest dot (Queensbridge-size developments)

src_nycha <- paste0("NYCHA Development Data Books 2006-2025 (no 2017 edition), parsed in 3edited/nycha_developments.rds;\n",
                    "outlines: NYC Open Data phvi-damg (2026) and Columbia University Libraries, NYCHA Developments 2011; street crossings: DCP LION.")
src_shoot <- "Shootings: NYPD Shootings (2006-Present), NYC Open Data 5ucz-vwe8, built in 3edited/incidents.rds."
src_bounds <- "Outlines: DCP borough boundaries (nybb_26d, heavy) and police precincts (nypp_26d, faint)."
unit_dev <- paste("Unit: one dot per NYCHA development (a complex of buildings managed as one), at a point inside its outline or, without one,",
                  "where two of its listed streets cross;\ndot area is proportional to apartments.")

# ---- Data -------------------------------------------------------------------------------------------------
section("Data")
dev <- readRDS("3edited/nycha_developments.rds")
fp <- readRDS("3edited/nycha_footprints.rds")
dy <- readRDS("3edited/nycha_dev_year.rds")
inc <- readRDS("3edited/incidents.rds")[occur_date >= as.Date("2006-01-01") & occur_date <= as.Date("2025-12-31")]
boros <- st_read("1data/precinct_boundaries/nybb_26d/nybb_26d/nybb.shp", quiet = TRUE)
pcts <- st_read("1data/precinct_boundaries/nypp_26d/nypp_26d/nypp.shp", quiet = TRUE)
check("developments", nrow(dev), nrow(dev) == uniqueN(dev$tds))
check("developments with a location", sum(!is.na(dev$pt_x)))
check("outlines", nrow(fp), all(fp$tds %in% dev$tds))
# The 20 hand-saved files the build reads (required = yes); 00, 08 and 09 stop on a partial set.
hand_req <- fread("1data/hand/nycha_hand_saved.csv", colClasses = "character")[required == "yes"]
hand_present <- all(file.exists(file.path("1data/nycha", hand_req$folder, hand_req$file_name)))
check("hand-saved NYCHA files present (the figures need Columbia's outlines)", hand_present, NULL,
      if (hand_present) "the tables and the figures are made" else "absent: the tables are made, the figures are not")
from_outline <- dev[fp_source %in% c("current outline (phvi-damg)", "Columbia 2011 outline"), tds]
if (hand_present) check("outlines: every development placed from an outline has it", sum(!from_outline %in% fp$tds),
                        all(from_outline %in% fp$tds))
check("incidents 2006-2025", nrow(inc))

dev[, decade := cut(year(opened), c(-Inf, 1949, 1959, 1969, 1979, Inf), labels = decade_lv)]
# Developments in 2025: NYCHA's portfolio in January 2025 (243, as NYCHA states) and those converted under
# PACT/RAD before then (the buildings stay). A ring marks every PACT/RAD conversion through 2025, including
# the nine converted after the January 2025 book.
dev[, standing := status %in% c("NYCHA public housing (2025)", "converted to PACT/RAD")]
dev[, converted := !is.na(rad_date)]
conv_years <- range(year(dev$rad_date), na.rm = TRUE)
dev[, fate := fcase(demolished %in% c("yes", "partly"), "demolished, all or part",
                    demolished == "no", "rehabilitated (NYCHA's note)",
                    default = "fate of buildings not stated")]

bb <- st_bbox(boros)
frame_x <- c(bb[["xmin"]] - 1000, bb[["xmax"]] + 1000)
frame_y <- c(bb[["ymin"]] - 1000, bb[["ymax"]] + 1000)
in_frame <- function(x, y) x >= frame_x[1] & x <= frame_x[2] & y >= frame_y[1] & y <= frame_y[2]
check("development points inside the map frame", sum(!in_frame(dev$pt_x, dev$pt_y), na.rm = TRUE), all(in_frame(dev$pt_x, dev$pt_y), na.rm = TRUE))
check("incidents inside the map frame", sum(!in_frame(inc$x_coord_cd, inc$y_coord_cd)), all(in_frame(inc$x_coord_cd, inc$y_coord_cd)))
# Points ggplot will draw: a complete x and y inside the frame (layer_data keeps rows that are dropped later).
drawn_n <- function(p, k, extra = character(0)) {
  ld <- layer_data(p, k)
  sum(complete.cases(ld[, c("x", "y", extra)]) & in_frame(ld$x, ld$y))
}

base_layers <- function(boro_lw = 0.6, pct_lw = 0.15) list(
  geom_sf(data = pcts, fill = NA, colour = col_pct, linewidth = pct_lw),
  geom_sf(data = boros, fill = NA, colour = col_boro, linewidth = boro_lw))
map_theme <- theme_void(base_size = 11) +
  theme(plot.background = element_rect(fill = "white", colour = NA),
        plot.title = element_text(face = "bold", size = rel(1.3)),
        plot.subtitle = element_text(size = rel(0.95)),
        plot.caption = element_text(hjust = 0, size = rel(0.75), colour = "grey30"),
        legend.position = "inside", legend.position.inside = c(0.02, 0.98), legend.justification = c(0, 1),
        legend.background = element_rect(fill = alpha("white", 0.85), colour = NA),
        plot.margin = margin(10, 10, 10, 10))
city_coord <- coord_sf(crs = 2263, datum = NA, xlim = frame_x, ylim = frame_y, expand = FALSE)
saved <- character(0)
save_fig <- function(p, file, w, h, dpi) {
  ggsave(file.path(fig_dir, file), p, width = w, height = h, dpi = dpi, type = "cairo")
  saved <<- c(saved, file.path(fig_dir, file))
}

# ---- Tables -----------------------------------------------------------------------------------------------
section("Tables")
out <- dev[order(match(borough, boro_order), name), .(
  tds, name, aliases, borough, status, opened, years_open_2025, years_open_at_end, decade, apartments, apartments_edition, residents,
  residents_edition, res_buildings, stories, acres, density, program, senior, private_mgmt, pact_rad_date = rad_date, exit_period, what_happened, demolished,
  event_date, source = event_source, first_edition, last_edition, precinct_2026 = precinct, location_source = fp_source,
  x_ft = round(pt_x), y_ft = round(pt_y), bordering_streets = streets)]
fwrite(out, file.path(tab_dir, "nycha_developments.csv"))
check("nycha_developments.csv: rows = developments", nrow(out), nrow(out) == nrow(dev))

st <- dev[standing == TRUE]
by_boro <- st[, .(developments = .N, apartments = sum(apartments, na.rm = TRUE), residents = sum(residents, na.rm = TRUE)),
              by = .(borough, decade_opened = decade)]
tot <- st[, .(decade_opened = "all", developments = .N, apartments = sum(apartments, na.rm = TRUE), residents = sum(residents, na.rm = TRUE)), by = borough]
by_boro <- rbind(by_boro[, decade_opened := as.character(decade_opened)], tot)
by_boro[, share_of_city_apartments := round(apartments / sum(tot$apartments), 4)]
by_boro <- by_boro[order(match(borough, boro_order), match(decade_opened, c(decade_lv, "all")))]
by_boro[, note := "Developments in 2025: NYCHA's portfolio in January 2025 and those converted under PACT/RAD before then. Apartments (total, as built) and residents from the last edition listing each."]
fwrite(by_boro, file.path(tab_dir, "nycha_by_boro.csv"))
check("nycha_by_boro.csv: borough totals = sum of standing developments' apartments", sum(tot$apartments), sum(tot$apartments) == sum(st$apartments, na.rm = TRUE))
print(tot[order(match(borough, boro_order))], class = FALSE)

# By edition and borough, two definitions side by side:
#   full operation: the book's "Developments in full operation" pages, by the page's borough (NYCHA's own
#     borough totals use this definition; stated totals 2016 on are added for comparison);
#   portfolio: every development in the edition's guide and in an operating section (adds FHA houses, MHOP,
#     LLC and other programs), by the development's borough. One exception, set in 09_nycha_build.R: FHA Group I
#     (209) counts in 2020 although the 2020 book leaves it off its FHA page by a misprint.
fo_tab <- dy[full_op == TRUE, .(fullop_developments = .N, fullop_current_units = sum(apts_current, na.rm = TRUE),
                                 fullop_residents = sum(residents, na.rm = TRUE)), by = .(edition, borough)]
pf_tab <- dy[in_portfolio == TRUE, .(portfolio_developments = .N, portfolio_current_units = sum(apts_current, na.rm = TRUE),
                                     portfolio_residents = sum(residents, na.rm = TRUE)), by = .(edition, borough = dev_borough)]
stt <- readRDS("3edited/nycha_stated_totals.rds")[, .(edition, borough = boro, stated_developments = n_dev, stated_current_units = cur_units)]
by_year <- Reduce(function(a, b) merge(a, b, by = c("edition", "borough"), all = TRUE), list(fo_tab, pf_tab, stt))
by_year <- merge(by_year, unique(dy[, .(edition, edition_as_of)]), by = "edition")
by_year[, `:=`(diff_developments = fullop_developments - stated_developments, diff_units = fullop_current_units - stated_current_units)]
by_year <- by_year[order(edition, match(borough, boro_order))]
fha1_boro <- dy[edition == 2020L & tds == "209", dev_borough]
check("FHA Group I (209) in 2020: one row, in the portfolio, counts blank", length(fha1_boro),
      length(fha1_boro) == 1 && dy[edition == 2020L & tds == "209", in_portfolio & is.na(apts_current)])
by_year[, note := paste("No 2017 edition was published. Stated totals: NYCHA's borough pages (2016 on); they differ from the book's own listings in 2016, 2018 and 2020 Brooklyn.",
                        "The 2020 portfolio counts FHA Group I (TDS 209), which the 2020 book leaves off its FHA page by a misprint; its 2020 apartments and residents are not printed, so the 2020 portfolio totals for", tools::toTitleCase(tolower(fha1_boro)), "leave them out.")]
fwrite(by_year, file.path(tab_dir, "nycha_by_year_boro.csv"))
check("nycha_by_year_boro.csv: editions", uniqueN(by_year$edition), uniqueN(by_year$edition) == 19)
exact <- by_year[!is.na(stated_developments) & !(edition %in% c(2016L, 2018L)) & !(edition == 2020L & borough == "BROOKLYN")]
check("by year: full operation = NYCHA's stated borough totals (2019-2025 but 2020 Brooklyn)", exact[diff_developments != 0 | diff_units != 0, .N],
      nrow(exact) > 0 && exact[, all(diff_developments == 0 & diff_units == 0)], sprintf("%d borough-editions compared", nrow(exact)))
check("by year: portfolio developments in 2025 = NYCHA's stated count (243) plus 2 non-development properties",
      by_year[edition == 2025L, sum(portfolio_developments, na.rm = TRUE)], by_year[edition == 2025L, sum(portfolio_developments, na.rm = TRUE)] == 245L)
print(dcast(by_year[borough %in% boro_order], edition ~ borough, value.var = "portfolio_current_units"), class = FALSE)

exits <- dev[!is.na(exit_type)][order(exit_period, name), .(tds, name, borough, last_listed = exit_period, exit_type, event_date, what_happened,
                                                            demolished, source = event_source, apartments)]
fwrite(exits, file.path(tab_dir, "nycha_exits.csv"))
check("nycha_exits.csv: rows", nrow(exits), nrow(exits) == dev[!is.na(exit_type), .N])

# The figures need Columbia's 2011 outlines: drawn only with the hand-saved files.
if (hand_present) {
# ---- Figure: developments standing in 2025 --------------------------------------------------------------
section("Figure: developments in 2025")
d1 <- st[!is.na(pt_x)][order(-apartments)]   # big dots first, so small ones stay visible on top
tots <- st[, .(n = .N, a = sum(apartments, na.rm = TRUE)), by = borough][order(match(borough, boro_order))]
multi <- tots[!borough %in% boro_order]
ring_lab <- sprintf("converted under PACT/RAD (%d-%d)", conv_years[1], conv_years[2])
sub1 <- paste0(fmt(nrow(st)), " developments: ", st[status == "NYCHA public housing (2025)", .N], " in NYCHA's portfolio (January 2025) and ",
               st[status == "converted to PACT/RAD", .N], " converted under PACT/RAD before then. ", fmt(sum(st$apartments, na.rm = TRUE)), " apartments:\n",
               paste(sprintf("%s %s", boro_label[match(tots$borough[tots$borough %in% boro_order], boro_order)],
                             fmt(tots$a[tots$borough %in% boro_order])), collapse = "; "),
               if (nrow(multi)) sprintf("; former FHA houses listed under two boroughs %s", fmt(sum(multi$a))) else "", ".")
d1[, ring := factor(fifelse(converted, ring_lab, "NYCHA public housing"), c("NYCHA public housing", ring_lab))]
p1 <- ggplot() + base_layers() +
  geom_point(data = d1, aes(pt_x, pt_y, size = apartments, fill = decade, colour = ring), shape = 21, stroke = 0.7) +
  scale_size_area(max_size = max_dot, breaks = c(100, 500, 1000, 3000), labels = fmt, name = "Apartments") +
  scale_fill_manual(values = decade_col, name = "Opened", drop = FALSE, na.value = "white") +
  scale_colour_manual(values = setNames(c("white", "black"), c("NYCHA public housing", ring_lab)), name = NULL) +
  guides(fill = guide_legend(override.aes = list(size = 4), order = 1), size = guide_legend(order = 2),
         colour = guide_legend(override.aes = list(size = 4, fill = "grey75"), order = 3)) +
  city_coord + map_theme +
  labs(title = "NYCHA developments in 2025, by decade opened", subtitle = sub1,
       caption = paste(paste("Source:", src_nycha), src_bounds, unit_dev,
                        sprintf("Black ring: converted under PACT/RAD (private management, Section 8), %d of them during 2025; the buildings stay.\n'Opened': the Data Book's completion date, when the development was first 95%% occupied.",
                                st[converted == TRUE & status == "NYCHA public housing (2025)", .N]),
                        sprintf("Not on the map (no checked location): %s.", if (st[is.na(pt_x), .N]) paste(st[is.na(pt_x), name], collapse = ", ") else "none"), sep = "\n"))
save_fig(p1, "nycha_map_developments.png", 10, 10.8, 250)
drawn1 <- drawn_n(p1, 3, "size")
check("2025 map: dots drawn + developments without a location = developments in 2025", drawn1, drawn1 + st[is.na(pt_x), .N] == nrow(st),
      sprintf("of %d", nrow(st)))
check("2025 map: rings = PACT/RAD conversions through 2025 among them", d1[converted == TRUE, .N], d1[converted == TRUE, .N] == st[!is.na(rad_date) & !is.na(pt_x), .N])

# ---- Figure: overlay on all shootings 2006-2025 ----------------------------------------------------------
section("Figure: overlay")
d2 <- dev[!is.na(pt_x)][order(-apartments)]
p2 <- ggplot() +
  geom_point(data = inc, aes(x_coord_cd, y_coord_cd), colour = col_shoot, alpha = shoot_alpha, size = shoot_size, stroke = 0) +
  base_layers() +
  geom_point(data = d2, aes(pt_x, pt_y, size = apartments), shape = 21, fill = NA, colour = col_nycha, stroke = 0.55) +
  scale_size_area(max_size = max_dot, breaks = c(100, 500, 1000, 3000), labels = fmt, name = "NYCHA apartments") +
  city_coord + map_theme +
  labs(title = sprintf("Shootings 2006-2025 (%s incidents) and NYCHA developments", fmt(nrow(inc))),
       subtitle = sprintf("Red-orange: one dot per shooting incident (%d%% opaque).\nBlue rings: %d of the %d developments listed at any time in 2006-2025, sized by apartments (%d have no checked location).",
                          round(100 * shoot_alpha), nrow(d2), nrow(dev), nrow(dev) - nrow(d2)),
       caption = paste(paste("Source:", src_shoot), paste("NYCHA:", src_nycha), src_bounds,
                       "Units: one dot per shooting incident; one ring per NYCHA development. Developments that left NYCHA before 2025 are included; the map shows location only.", sep = "\n"))
save_fig(p2, "nycha_overlay_all_years.png", 10, 10.8, 250)
check("overlay: shooting dots drawn = incidents 2006-2025", drawn_n(p2, 1), drawn_n(p2, 1) == nrow(inc))
miss2 <- dev[is.na(pt_x), paste(tds, name)]
check("overlay: rings drawn + developments without a location = developments in scope", drawn_n(p2, 4, "size"),
      drawn_n(p2, 4, "size") + length(miss2) == nrow(dev), paste("not drawn:", paste(miss2, collapse = " | ")))

# ---- Figure: developments that left other than by PACT/RAD ---------------------------------------------
section("Figure: exits other than PACT/RAD")
d3 <- dev[!is.na(exit_type) & exit_type != "converted to PACT/RAD"][order(exit_period, name)]
d3[, num := .I]
fp3 <- fp[fp$tds %in% d3$tds, ]
# Numbers of developments within 4,500 ft of each other (single linkage) are printed once, as a group
# ("2-3, 10-12"); display only.
loc <- d3[!is.na(pt_x)]
cl_id <- if (nrow(loc) > 1) cutree(hclust(dist(loc[, .(pt_x, pt_y)]), method = "single"), h = 4500) else 1L
loc[, cluster := cl_id]
lab <- loc[, .(pt_x = max(pt_x), pt_y = mean(pt_y), txt = runs(num)), by = cluster]
d3[, fate := factor(fate, names(fate_col))]
loc[, fate := factor(fate, names(fate_col))]
d3[, fate_short := fcase(grepl("Triborough", what_happened), "to Triborough Preservation LLC (Section 8)",
                         grepl("^Sold", what_happened), "sold to a Housing Development Fund Corp.",
                         grepl("^Title", what_happened), "title transferred for redevelopment",
                         grepl("^Vacated in 2003", what_happened), "vacated 2003; towers demolished 2005 and 2014; land ground-leased",
                         grepl("ground lease", what_happened, ignore.case = TRUE), "ground-leased for redevelopment",
                         grepl("conveyed", what_happened), "buildings conveyed for rehabilitation",
                         grepl("disposed", what_happened, ignore.case = TRUE), "disposed",
                         default = what_happened)]
p3a <- ggplot() + base_layers() +
  geom_sf(data = fp3, fill = alpha("grey40", 0.4), colour = "grey20", linewidth = 0.2) +
  geom_point(data = loc, aes(pt_x, pt_y, fill = fate), shape = 21, size = 3.2, colour = "black", stroke = 0.3) +
  geom_label(data = lab, aes(pt_x, pt_y, label = txt), nudge_x = 2200, hjust = 0, size = 2.9, fontface = "bold",
             label.size = 0, label.padding = unit(0.08, "lines"), fill = alpha("white", 0.8)) +
  scale_fill_manual(values = fate_col, name = NULL, drop = FALSE) +
  city_coord + map_theme
lines <- d3[, sprintf("%2d  %s (%s), %s: %s%s", num, nice_name(name), boro_label[match(borough, boro_order)],
                      fifelse(event_date == "not stated", paste("last listed", exit_period), substr(event_date, 1, 10)),
                      fate_short, fifelse(demolished %in% c("yes", "partly"), paste0("; demolished", fifelse(demolished == "partly", " in part", "")), ""))]
p3b <- ggplot() + annotate("text", x = 0, y = rev(seq_along(lines)), label = lines, hjust = 0, size = 2.9, family = "mono") +
  xlim(0, 1) + ylim(0, length(lines) + 1) + theme_void()
p3 <- (p3a | p3b) + plot_layout(widths = c(1.15, 1)) +
  plot_annotation(title = sprintf("NYCHA developments that left 2006-2025 other than by PACT/RAD conversion (%d)", nrow(d3)),
                  subtitle = sprintf("Of %d developments that left NYCHA's portfolio, %d converted under PACT/RAD (shown with a black ring on nycha_map_developments.png); these %d were sold, disposed, transferred or ground-leased.",
                                     dev[!is.na(exit_type), .N], dev[exit_type == "converted to PACT/RAD", .N], nrow(d3)),
                  caption = paste(paste("Source:", src_nycha), "What happened: NYCHA's notes in the Data Books; demolitions of Prospect Plaza and Markham Gardens also from news reports (see nycha_exits.csv).",
                                  src_bounds, "Unit: one dot per development, at a point inside its outline (grey) or where two of its streets cross. Year: the event date NYCHA gives, else the last edition listing it.",
                                  if (any(is.na(d3$pt_x))) sprintf("Listed but not on the map (no location that passes the checks): %s.", paste(d3[is.na(pt_x), num], collapse = ", ")) else "",
                                  sep = "\n"),
                  theme = theme(plot.title = element_text(face = "bold", size = 14), plot.caption = element_text(hjust = 0, size = 8, colour = "grey30"))) &
  theme(plot.background = element_rect(fill = "white", colour = NA))
save_fig(p3, "nycha_map_exits.png", 16, 10, 220)
check("exits map: dots drawn + exits without a location = exits other than PACT/RAD", drawn_n(p3a, 4), drawn_n(p3a, 4) + d3[is.na(pt_x), .N] == nrow(d3))
check("exits map: every exit listed", length(lines), length(lines) == nrow(d3))

# ---- Figure: four borough borders ---------------------------------------------------------------------------
section("Figure: border zoom-ins")
zooms <- list(
  list(name = "Brooklyn-Queens land border", x = c(995000, 1040000), y = c(170000, 215000)),
  list(name = "Harlem River (Manhattan-Bronx)", x = c(990000, 1030000), y = c(225000, 265000)),
  list(name = "East River (Manhattan-Brooklyn-Queens)", x = c(975000, 1015000), y = c(180000, 220000)),
  list(name = "The Narrows and Kill Van Kull (Staten Island)", x = c(940000, 1000000), y = c(150000, 190000)))
nofp <- dev[!is.na(pt_x) & !tds %in% fp$tds]
panels <- lapply(zooms, function(z) {
  ggplot() +
    geom_point(data = inc, aes(x_coord_cd, y_coord_cd), colour = col_shoot, alpha = shoot_alpha, size = 0.9, stroke = 0) +
    geom_sf(data = pcts, fill = NA, colour = col_pct, linewidth = 0.25) +
    geom_sf(data = fp, fill = alpha(col_nycha, 0.35), colour = col_nycha, linewidth = 0.3) +
    geom_point(data = nofp, aes(pt_x, pt_y), shape = 21, size = 2.5, fill = NA, colour = col_nycha, stroke = 0.8) +
    geom_sf(data = boros, fill = NA, colour = col_boro, linewidth = 0.9) +
    coord_sf(crs = 2263, datum = NA, xlim = z$x, ylim = z$y, expand = FALSE) +
    labs(title = z$name) + theme_void(base_size = 10) +
    theme(plot.title = element_text(face = "bold"), panel.border = element_rect(fill = NA, colour = "grey50"))
})
p4 <- wrap_plots(panels, ncol = 2) +
  plot_annotation(title = "NYCHA developments at the borough borders, with shootings 2006-2025",
                  subtitle = "Blue: NYCHA development outlines (every development listed at any time in 2006-2025). Red-orange: one dot per shooting incident. Black: borough lines.",
                  caption = paste(paste("Source:", src_shoot), paste("NYCHA:", src_nycha), src_bounds,
                                  "Units: one dot per shooting incident; one outline per development (a ring where only a street crossing is known). Frames are 40,000-60,000 ft across.", sep = "\n"),
                  theme = theme(plot.title = element_text(face = "bold", size = 14), plot.caption = element_text(hjust = 0, size = 8, colour = "grey30"))) &
  theme(plot.background = element_rect(fill = "white", colour = NA))
save_fig(p4, "nycha_border_zooms.png", 13, 13.6, 200)
for (z in zooms) {
  box <- st_as_sfc(st_bbox(c(xmin = z$x[1], ymin = z$y[1], xmax = z$x[2], ymax = z$y[2]), crs = st_crs(2263)))
  n_out <- sum(lengths(st_intersects(fp, box)) > 0)
  n_inc <- inc[x_coord_cd %between% z$x & y_coord_cd %between% z$y, .N]
  check(sprintf("zoom %s: NYCHA outlines and shootings in the frame", z$name), sprintf("%d, %d", n_out, n_inc), n_out > 0 && n_inc > 0)
}
} else {
  cat("\nFigures not drawn: the hand-saved NYCHA files are absent, so the footprints lack Columbia's outlines.\n")
}

# ---- Outputs ------------------------------------------------------------------------------------------------
section("Outputs")
files <- c(saved, file.path(tab_dir, c("nycha_developments.csv", "nycha_by_boro.csv", "nycha_by_year_boro.csv", "nycha_exits.csv")))
for (f in files) check(sprintf("%s written this run, not empty", basename(f)), fmt(file.size(f)),
                       file.exists(f) && file.size(f) > 0 && file.mtime(f) >= run_start - 1)
res <- rbindlist(checks)
fails <- res[pass == FALSE]
cat(sprintf("\n%d checks with a rule: %d pass, %d fail\n", sum(!is.na(res$pass)), sum(res$pass, na.rm = TRUE), nrow(fails)))
if (nrow(fails)) { print(fails[, .(check, value, note)], class = FALSE); stop("checks failed") }
cat("all checks pass\n")
