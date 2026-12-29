# Prompt: rebuild and check the work

Open a clone of this repository in a coding agent and paste everything below the line. To check a release too, first
download its four files and give the agent their folder in the last line of the prompt.

---

Rebuild this repository's data and tables, check them, and report what you find. Read `AGENTS.md` and `README.md`
first, and follow the rules in `AGENTS.md`.

Your job is to report, not to repair. Do not edit any script, raw file, manifest or check. If something fails, quote
it and say what you think caused it. Commit nothing.

**Part 1. Build**

1. Run `git status` and `git log -1`, and note the commit. If the clone already has files in `1data/` outside
   `1data/hand/`, say so: the build will read them instead of downloading.
2. Check that R and the packages are installed (see the README). Ask me before you install or replace anything.
3. If I gave you a release, go to Part 2 now. It tells you when to come back to steps 4 and 5. Do not also make a
   fresh build unless I ask, and never mix the two in one clone.
4. Run `Rscript 2scripts/00_run_all.R` from the repository root. It can take longer than a normal command limit, so
   run it in the background and follow `3logs/00_run_all.log`.
5. If it stops, quote the failure from the log and look up its cause in the script and in `AGENTS.md`. Do not get past
   it by changing the code or by deleting files. Then do only steps 1 and 3 of Part 3, for the scripts that finished,
   and write the report.

**Part 2. Compare with a release (only if I gave you one)**

1. Check the two archives against `checksums.csv`. Their own rows have an empty `archive` column.
2. Use a clone with nothing yet in `1data/` except `hand/`, and check out the release's tag. If there is no tag, use
   the last commit made on or before the release's date, which is in the file names and in `bundle_info.txt`. Say
   which commit you used and how you chose it. A difference later on can mean that the release was built from other
   code.
3. Unpack the raw archive at the root of the clone. Check every file in it against `checksums.csv`.
4. Run the build: steps 4 and 5 of Part 1. Afterwards, check the raw files again. The build fetches the files that
   `bundle_info.txt` names as left out of the raw archive, except the hand-saved NYCHA files, and may update their
   rows in that folder's `manifest.csv`. Compare such a manifest row by row: the other rows must be the same. No other
   file may have changed or been added. If that holds, the build used the release's files.
5. Unpack the built archive in a folder outside the clone. Check every file in it against `checksums.csv`. Compare
   each file in its `4analysis/open/` and `4analysis/Tables/` with yours, by checksum. Name files that only one side
   has.
6. For each file that differs, find out how. For a CSV, compare the columns, the number of rows and the values, and
   say how large the differences are. For a GeoPackage, read both copies with `sf` and compare the attributes and the
   shapes, because the bytes can differ when the content does not.
7. Trace each value that differs back to the raw file, to say which side is right. If the raw file is not in the
   release, say so. Check whether the script that makes the file changed between commits.

**Part 3. Check the checks**

1. For each script's log in `3logs/`, count the lines marked `PASS` and `FAIL` yourself. The mark can sit in the
   middle of a line. Quote every `FAIL` line, and every `PASS` line whose note says that something differs. Search for
   the marks in capitals only. Leave out the lines that hold a log's own count, such as `checks: 35 PASS, 0 FAIL` or
   `60 checks with a rule: 60 pass, 0 fail`, and compare your counts with them. The logs of `03` and `07` have no such
   line and end with `all checks pass`.
2. Pick three numbers from three of these files in `4analysis/Tables/`: `map_incidents_by_year_boro.csv`,
   `map_murders_by_year_boro.csv`, `map_calls_by_year_boro.csv`, `map_shotspotter_by_year_boro.csv` and
   `map_major_streets_summary.csv`. Recompute each from the files in `4analysis/open/` with your own code, not the
   build's. The data guide says how each table is counted. Put your code outside the repository.
3. Search the logs for "benchmark" and "audit". Many hits are headings, or compare with the portal's or the project's
   own counts. Say which figures come from outside the portal and the project, and where the logs say that no
   benchmark is available.

**Report**

- What you ran: the commit, the operating system, the versions line of `3logs/00_run_all.log`, and whether the build
  downloaded its sources or used a release.
- The last line of `3logs/00_run_all.log`, word for word, and what the build left out.
- A table with one row per script: finished, skipped or failed, with its `PASS` and `FAIL` counts.
- The date each NYPD table was downloaded and the date NYC Open Data last updated it, from the manifests.
- Your three recomputed numbers beside the build's.
- Every difference you found, with its size. Say which come from NYPD, or another source, revising its data (the raw
  files differ), which come from a change in the code, which come from software versions or the operating system, and
  which you cannot explain. Identical raw files rule out a revision, but do not prove any other cause. A difference
  caused by a revision is not an error. An unexplained one is worth reporting as an issue.
- What you did not check.

Release files, if any: none
