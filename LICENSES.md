# Licenses

This repository uses more than one license.

| What | License |
|---|---|
| Code: `2scripts/`, `.github/` | MIT, in [LICENSE](LICENSE) |
| Text: `5docs/`, the README and the other documents | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| Hand-built files: `1data/hand/`, except what others published, named below | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| Layers drawn for this project that the build writes, such as the traced ShotSpotter zones of 2022 | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |

CC BY 4.0 covers the author's own work in the hand-built files (the tracing, the matching and the arrangement).
It does not cover facts or the documents they were read from. So it does not cover these
files or parts of files there, which hold what others published:

- `nycha_databook_*.csv`: figures NYCHA published in its Development Data Books, 2006 to 2025, each with its edition
  and page.
- `nycha_columbia_points.csv`: one point inside each of the 346 developments on NYCHA's 2011 development map, as
  archived by [Columbia University Libraries](https://geodata.library.columbia.edu/catalog/cul_nycha_developments_2011).
  Columbia's record names NYCHA as the rights holder and offers the map for educational and research purposes only.
- `launch_precincts_2015.csv`: sentences quoted from the New York City Comptroller's audit FP23-074A (June 20, 2024),
  each with its page.
- `stations_nypd_pages_all.csv` and `stations_filled_by_hand.csv`: station names and addresses from NYPD's precinct
  pages, each with its page and date.

The 2022 ShotSpotter zones are traced from a map in the same audit. CC BY 4.0 covers the tracing, not the audit's map.

## Work of others

The build fetches these. The repository holds none of them, apart from what is named above. The files the build makes
from them stay under the same terms. The terms below are as read on 2026-12-29; they are a summary, not legal advice.

| Source | What | Terms |
|---|---|---|
| NYC Open Data | NYPD's shooting, complaint and 911 tables, with NYPD's footnotes to the complaint data; the Facilities Database; NYCHA's current outlines (phvi-damg) and other NYCHA tables | [The portal's FAQ](https://www.nyc.gov/opendata/get-started/FAQs) says there are no restrictions on the use of Open Data. The city's open data law (Administrative Code, section 23-502) requires the city's public data to come without a license requirement or restrictions on use, and lets the city ask those who pass the data on to name the source, the version and any changes. |
| Department of City Planning | Borough and precinct boundaries; LION, release 26D | The files' own metadata says they are freely available to the public, without warranty. It sets no other terms. |
| Department of City Planning, GeoSearch | The answers that place the station addresses | [Its site](https://geosearch.planninglabs.nyc/) states no terms. |
| New York State Department of Transportation | Road classes (functional class layer) | [The map service](https://gisportalny.dot.ny.gov/hostingny/rest/services/FunctionalClass/MapServer) states no terms. |
| New York City Comptroller | Audit FP23-074A (PDF) | © Office of the New York City Comptroller. [Its site](https://comptroller.nyc.gov/disclaimer/) prohibits commercial use without the Comptroller's written permission. Releases leave the PDF out; the build fetches it from the Comptroller. |
| NYPD | Precinct pages on nyc.gov (addresses only) | [NYC.gov's terms](https://www.nyc.gov/home/terms-of-use.page) reserve all rights in its pages. No page is copied here or in a release. |
| NYCHA | Development Data Books | No PDF is copied here or in a release, only figures from them. |
| Columbia University Libraries | NYCHA's 2011 development map | Educational and research purposes only, as above. The map's file is not copied here or in a release. |

Public housing (NYCHA) points are placed from NYCHA's current outlines; where those lack a development, from the 2011
map, or from street crossings in LION.

To credit this work, use [CITATION.cff](CITATION.cff).
