# 00_run_all.R
#
# Runs the whole Midblock build in order, from a fresh clone: it fetches every source, builds every record
# file and table, draws the static maps and writes open copies of the built files (14_open_files.R). Each script
# writes its log to 3logs/<script>.log, and this runner writes 3logs/00_run_all.log (it makes 3logs/). The build
# stops at the first script that fails; a script fails when any of its checks fails. A failed script can leave
# some of its outputs written, so rerun the build from that script once the failure is fixed.
#
# A script numbered 15, where present, runs last.
#
# The one command for the whole build (the README and the GitHub Action call it), from the repo root:
#   Rscript 2scripts/00_run_all.R
# To start again from one script, once the earlier ones have run:
#   Rscript 2scripts/00_run_all.R --from 05
#
# The hand-saved NYCHA files (Data Book PDFs, Columbia zip; listed in 1data/hand/nycha_hand_saved.csv) are
# not in git, so a fresh clone and the GitHub Action do not have them. The build reads 20 of them, marked
# `required` = yes in that list: the Data Books of 2006 to 2025 and the Columbia zip. It runs with all 20 or
# none (the author, 2026-12-29); with only some it stops before the first script. The older Data Books are
# listed for the record and not read. Without the files, 09 reads the Data Book facts and Columbia points
# committed in 1data/hand/ (the author's choices of 2026-12-25 to -27), and 10 makes its tables but not its
# maps, which need Columbia's outlines.
#
# R and the packages the scripts load must be installed (the runner checks first): data.table, sf, ggplot2, gifski,
# av, jsonlite, pdftools, openssl, isoband and patchwork. The versions a release was built with are pinned in
# .github/scripts/install_packages.R; the runner writes the versions it finds to its log (with the GDAL, GEOS,
# PROJ and poppler libraries and the operating system) and says which packages differ from the pins. A build with
# other versions runs, and its results can differ in the last digits.
#
# The federal street rule needs NYSDOT's layer (04_maps_stations_streets.R). When NYSDOT's server cannot be
# reached and no copy is saved, the build goes on without it, and the runner's last line says so.

stopifnot("run from the repo root" = file.exists("2scripts/00_run_all.R"))
dir.create("3logs", showWarnings = FALSE)
pk <- c("data.table", "sf", "ggplot2", "gifski", "av", "jsonlite", "pdftools", "openssl", "isoband", "patchwork")
pk_missing <- pk[!vapply(pk, requireNamespace, TRUE, quietly = TRUE)]
if (length(pk_missing) > 0) stop("install these R packages first: ", paste(pk_missing, collapse = ", "))
run_log <- "3logs/00_run_all.log"

# The versions found, and those that differ from the pins in .github/scripts/install_packages.R.
pins_file <- ".github/scripts/install_packages.R"
pins <- if (file.exists(pins_file)) {
  e <- new.env()
  for (x in parse(pins_file)) if (is.call(x) && identical(x[[1]], as.name("<-")) && identical(x[[2]], as.name("versions"))) eval(x, e)
  if (exists("versions", envir = e, inherits = FALSE)) get("versions", envir = e) else NULL
} else NULL
found <- vapply(pk, function(p) as.character(packageVersion(p)), "")
pinned <- vapply(pk, function(p) if (!is.null(pins) && p %in% names(pins)) as.character(package_version(pins[[p]])) else NA_character_, "")
off_pin <- pk[!is.na(pinned) & found != pinned]
ext <- sf::sf_extSoftVersion()
versions_line <- paste0(paste(sprintf("%s %s", pk, found), collapse = ", "),
                        sprintf("; GDAL %s, GEOS %s, PROJ %s, poppler %s; %s", ext[["GDAL"]], ext[["GEOS"]], ext[["PROJ"]],
                                pdftools::poppler_config()$version, utils::osVersion))

steps <- c(
  "01_download.R",
  "02_build.R",
  "03_maps.R",
  "04_maps_stations_streets.R",
  "05_murders_911_download.R",
  "06_murders_911_build.R",
  "07_murders_911_maps.R",
  "08_nycha_download.R",
  "09_nycha_build.R",
  "10_nycha_maps.R",
  "11_maps_shotspotter.R",
  "12_maps_shotspotter_heat.R",
  "13_precincts_25a_26d.R",
  "14_open_files.R",
  if (file.exists("2scripts/15_web_files.R")) "15_web_files.R"
)
stopifnot("a step listed here is missing from 2scripts/" = all(file.exists(file.path("2scripts", steps))))
stopifnot("a script in 2scripts/ is not listed here" = setequal(setdiff(list.files("2scripts", pattern = "^[0-9]{2}_.*\\.R$"), "00_run_all.R"), steps))

args <- commandArgs(trailingOnly = TRUE)
from <- if (length(args) == 2 && args[1] == "--from") args[2] else if (length(args) == 0) "01" else
  stop("usage: Rscript 2scripts/00_run_all.R [--from NN]")
start <- match(from, substr(steps, 1, 2))
if (is.na(start)) stop("no script numbered ", from)

say <- function(...) {
  line <- sprintf("%s  %s", format(Sys.time(), "%Y-%m-%d %H:%M:%S"), paste0(...))
  cat(line, "\n", sep = "")
  cat(line, "\n", sep = "", file = run_log, append = TRUE)
}

hand_saved <- read.csv("1data/hand/nycha_hand_saved.csv", colClasses = "character")
hand_saved <- hand_saved[hand_saved$required == "yes", ]
n_hand <- sum(file.exists(file.path("1data/nycha", hand_saved$folder, hand_saved$file_name)))
if (n_hand > 0 && n_hand < nrow(hand_saved)) {
  msg <- sprintf("only %d of the %d required hand-saved NYCHA files are in 1data/nycha/: copy all of them (required = yes in 1data/hand/nycha_hand_saved.csv) or none",
                 n_hand, nrow(hand_saved))
  cat("", file = run_log)   # so the log does not keep the previous run's result
  say("the build stops before the first script: ", msg)
  stop(msg)
}
nycha_present <- n_hand == nrow(hand_saved)

rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
cat("", file = run_log)
say("Midblock build, ", R.version.string, ", from script ", steps[start])
say("versions: ", versions_line)
deps <- setdiff(sort(loadedNamespaces()), c(pk, "base", "stats", "utils", "methods", "graphics", "grDevices", "datasets", "tools", "grid", "compiler", "parallel", "splines", "stats4", "tcltk"))
say("their dependencies, as loaded: ", paste(sprintf("%s %s", deps, vapply(deps, function(p) as.character(packageVersion(p)), "")), collapse = ", "))
if (is.null(pins)) {
  say("pinned versions: ", pins_file, " not found, so the versions are not compared")
} else if (length(off_pin)) {
  say("pinned versions: these packages differ from the versions the release was built with (", pins_file, "): ",
      paste(sprintf("%s %s (pinned %s)", off_pin, found[off_pin], pins[off_pin]), collapse = ", "),
      "; the build runs, and its results can differ in the last digits")
} else {
  say("pinned versions: every package as pinned in ", pins_file)
}
if (!nycha_present) {
  say("NYCHA: the hand-saved NYCHA files are not in 1data/nycha/ (see 1data/hand/nycha_hand_saved.csv); ",
      "09 builds the NYCHA record files from the facts committed in 1data/hand/, and 10 makes its tables but not its maps.")
}
t_all <- Sys.time()
for (s in steps[start:length(steps)]) {
  log <- file.path("3logs", sub("\\.R$", ".log", s))
  t0 <- Sys.time()
  status <- system2(rscript, file.path("2scripts", s), stdout = log, stderr = log)
  mins <- as.numeric(difftime(Sys.time(), t0, units = "mins"))
  if (!identical(as.integer(status), 0L)) {
    tail_lines <- tail(readLines(log, warn = FALSE), 15)
    say(sprintf("%-28s FAILED after %.1f min (exit status %s); the build stops here. Last lines of %s:", s, mins, status, log))
    for (l in tail_lines) say("    ", l)
    quit(status = 1)
  }
  say(sprintf("%-28s done in %.1f min, log %s", s, mins, log))
}
federal_missing <- !file.exists("3edited/streets_federal_rule.gpkg")
say(sprintf("build finished in %.1f min: every script ran and every check passed%s%s", as.numeric(difftime(Sys.time(), t_all, units = "mins")),
            if (nycha_present) "" else " (without the hand-saved NYCHA files: 10 made its tables, not its maps)",
            if (federal_missing) paste0("; but WITHOUT the federal street rule: NYSDOT's layer was neither saved nor reachable",
                                        " (see 3logs/04_maps_stations_streets.log)") else ""))
