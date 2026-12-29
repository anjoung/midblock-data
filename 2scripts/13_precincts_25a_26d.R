# 13_precincts_25a_26d.R
#
# Citywide check of the 2025 police precinct release of the NYC Department of City Planning (vintage 25A)
# against the release the maps use for every year (26D): for each precinct, whether its area or its shape
# differs between the two, and by how much. Describes only: it says where the two outlines differ, not why.
#
# Reads:   1data/precinct_boundaries/nypp_25a/, nypp_26d/   DCP police precincts, vintages 25A and 26D (01_download.R)
# Writes:  4analysis/Tables/precincts_25a_26d.csv           one row per precinct in either release
#
# Columns of the table:
#   precinct          precinct number
#   in_25a, in_26d    whether the release has the precinct
#   valid_25a, _26d   whether the outline as served is a valid polygon (an invalid one is repaired before areas
#                     are measured, as the maps do)
#   same_vertices     the two outlines as served have exactly the same vertices, in the same order
#   sqmi_25a, _26d    area in square miles (EPSG:2263, US survey feet)
#   area_change_sqmi  the 26D area less the 25A area
#   differ_sqmi       the area inside one outline and not the other (the symmetric difference)
#   differ_share      differ_sqmi as a share of the 26D area
#   max_shift_ft      the largest distance, in feet, from a vertex of either outline to the other outline's edge
#                     (GEOS's discrete Hausdorff distance between the two boundaries; a lower bound: it can fall
#                     short of the true largest shift where an edge is long)
# No threshold is applied: same_vertices says whether anything differs, and the other columns say how much.
#
# Run from the repo root:  Rscript 2scripts/13_precincts_25a_26d.R > 3logs/13_precincts_25a_26d.log 2>&1

library(data.table)
library(sf)

stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
tab_dir <- "4analysis/Tables"
dir.create(tab_dir, showWarnings = FALSE, recursive = TRUE)
sf_use_s2(FALSE) # both files are EPSG:2263 (feet), so geometry is planar
run_start <- Sys.time()
cat(R.version.string, "| data.table", as.character(packageVersion("data.table")), "| sf", as.character(packageVersion("sf")),
    "| GEOS", sf_extSoftVersion()[["GEOS"]], "| run", format(run_start, "%Y-%m-%d %H:%M:%S %Z"), "\n")

checks <- list()
check <- function(name, value, pass = NULL, note = "") {
  pass <- if (is.null(pass)) NA else length(pass) == 1 && isTRUE(pass)
  value <- if (length(value) == 1) as.character(value) else "(not one value)"
  checks[[length(checks) + 1]] <<- data.table(check = name, value = value, pass = pass, note = paste(note, collapse = " "))
  cat(sprintf("%-70s %-16s %s %s\n", name, value, ifelse(is.na(pass), "", ifelse(pass, "PASS", "FAIL")), paste(note, collapse = " ")))
}
section <- function(x) cat("\n==== ", x, " ", strrep("=", max(0, 90 - nchar(x))), "\n", sep = "")
sqft_per_sqmi <- 5280^2

# ---- the two releases ----------------------------------------------------------------------------
section("the two releases")
read_release <- function(v) {
  shp <- list.files(file.path("1data/precinct_boundaries", v), pattern = "\\.shp$", recursive = TRUE, full.names = TRUE)
  if (length(shp) != 1) stop("expected one shapefile for ", v, "; run 01_download.R")
  x <- st_read(shp, quiet = TRUE)
  check(sprintf("%s: EPSG:2263", v), st_crs(x)$epsg, isTRUE(st_crs(x)$epsg == 2263))
  x$Precinct <- as.integer(x$Precinct)
  check(sprintf("%s: rows, one per precinct", v), nrow(x), nrow(x) > 0 && !anyDuplicated(x$Precinct) && !anyNA(x$Precinct))
  x[order(x$Precinct), "Precinct"]
}
p25 <- read_release("nypp_25a")
p26 <- read_release("nypp_26d")
check("precincts in 25A only", paste(setdiff(p25$Precinct, p26$Precinct), collapse = " "), NULL)
check("precincts in 26D only", paste(setdiff(p26$Precinct, p25$Precinct), collapse = " "), NULL)

# ---- precinct by precinct ------------------------------------------------------------------------
section("precinct by precinct")
all_p <- sort(union(p25$Precinct, p26$Precinct))
coords_of <- function(g) st_coordinates(g)[, 1:2, drop = FALSE]
# A repaired outline as one polygon geometry (st_make_valid can return a collection with lines in it).
as_polygon <- function(g) {
  g <- st_make_valid(g)
  if (any(st_geometry_type(g) == "GEOMETRYCOLLECTION")) g <- st_collection_extract(g, "POLYGON")
  st_union(g)
}
rows <- rbindlist(lapply(all_p, function(p) {
  a <- st_geometry(p25[p25$Precinct == p, ])
  b <- st_geometry(p26[p26$Precinct == p, ])
  r <- data.table(precinct = p, in_25a = length(a) == 1, in_26d = length(b) == 1, valid_25a = NA, valid_26d = NA,
                  same_vertices = NA, sqmi_25a = NA_real_, sqmi_26d = NA_real_, differ_sqmi = NA_real_, max_shift_ft = NA_real_)
  if (r$in_25a) r$valid_25a <- st_is_valid(a)
  if (r$in_26d) r$valid_26d <- st_is_valid(b)
  if (r$in_25a) r$sqmi_25a <- as.numeric(st_area(st_make_valid(a))) / sqft_per_sqmi
  if (r$in_26d) r$sqmi_26d <- as.numeric(st_area(st_make_valid(b))) / sqft_per_sqmi
  if (r$in_25a && r$in_26d) {
    ca <- coords_of(a); cb <- coords_of(b)
    r$same_vertices <- identical(dim(ca), dim(cb)) && all(ca == cb)
    av <- as_polygon(a); bv <- as_polygon(b)
    r$differ_sqmi <- sum(as.numeric(st_area(st_sym_difference(av, bv)))) / sqft_per_sqmi
    r$max_shift_ft <- as.numeric(st_distance(st_boundary(av), st_boundary(bv), which = "Hausdorff"))
  }
  r
}))
rows[, area_change_sqmi := sqmi_26d - sqmi_25a]
rows[, differ_share := differ_sqmi / sqmi_26d]
setcolorder(rows, c("precinct", "in_25a", "in_26d", "valid_25a", "valid_26d", "same_vertices", "sqmi_25a", "sqmi_26d",
                    "area_change_sqmi", "differ_sqmi", "differ_share", "max_shift_ft"))
both <- rows[in_25a & in_26d]
check("precincts in both releases", nrow(both), nrow(both) > 0)
check("of them, the same vertices in both", sum(both$same_vertices), NULL, sprintf("%d differ", sum(!both$same_vertices)))
check("of them, an area that differs (any amount)", sum(both$differ_sqmi > 0), NULL)
check("outlines invalid as served (25A / 26D)", sprintf("%d / %d", sum(!rows$valid_25a, na.rm = TRUE), sum(!rows$valid_26d, na.rm = TRUE)), NULL,
      "repaired with st_make_valid before areas are measured")
check("area in one release and not the other, all precincts (sq mi)", sprintf("%.4f", sum(both$differ_sqmi)), NULL,
      sprintf("of %.1f sq mi in 26D", sum(rows$sqmi_26d, na.rm = TRUE)))
check("citywide area, 25A and 26D (sq mi)", sprintf("%.3f / %.3f", sum(rows$sqmi_25a, na.rm = TRUE), sum(rows$sqmi_26d, na.rm = TRUE)), NULL)
diff_rows <- both[same_vertices == FALSE][order(-differ_sqmi)]
cat("\nPrecincts whose outline differs, largest difference first:\n")
print(diff_rows[, .(precinct, sqmi_25a = round(sqmi_25a, 4), sqmi_26d = round(sqmi_26d, 4), area_change_sqmi = signif(area_change_sqmi, 3),
                    differ_sqmi = signif(differ_sqmi, 3), differ_share = signif(differ_share, 3), max_shift_ft = round(max_shift_ft, 1))],
      nrows = 100, class = FALSE)

# ---- save ----------------------------------------------------------------------------------------
section("save")
res <- rbindlist(checks)
if (any(!res$pass, na.rm = TRUE)) {
  print(res[pass == FALSE], class = FALSE)
  stop("at least one check failed; the table is not written")
}
out_file <- file.path(tab_dir, "precincts_25a_26d.csv")
fwrite(rows, out_file)
cat(sprintf("\n-- saved: %s\n", out_file))
cat(sprintf("rows before: %d precincts in 25A, %d in 26D; rows after: %d\n", nrow(p25), nrow(p26), nrow(rows)))
cat(sprintf("key (precinct) unique: %s\n", !anyDuplicated(rows$precinct)))
miss <- sapply(rows, function(v) mean(is.na(v)))
cat("missing share by column:", paste(sprintf("%s %.3f", names(miss), miss), collapse = "; "), "\n")
for (v in names(rows)[sapply(rows, is.numeric)]) cat(sprintf("range of %s: %s to %s\n", v, format(min(rows[[v]], na.rm = TRUE)), format(max(rows[[v]], na.rm = TRUE))))
cat("benchmark: no benchmark available (DCP publishes no list of the changes between releases)\n")
check("written by this run, not empty: precincts_25a_26d.csv", sprintf("%.0f KB", file.size(out_file) / 1024),
      file.exists(out_file) && file.size(out_file) > 0 && file.mtime(out_file) >= run_start - 1)

section("result")
res <- rbindlist(checks)
cat(sprintf("%d checks with a rule: %d pass, %d fail\n", sum(!is.na(res$pass)), sum(res$pass, na.rm = TRUE), sum(!res$pass, na.rm = TRUE)))
if (any(!res$pass, na.rm = TRUE)) stop("checks failed")
cat("all checks pass\n")
