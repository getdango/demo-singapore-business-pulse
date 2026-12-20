# Sources we wrote

| File | Loads |
| --- | --- |
| `acra.py` | ACRA's business register: 27 files, replaced when ACRA publishes a new month |
| `singstat.py` | Any SingStat table on data.gov.sg, from the list in `.dango/sources.yml` |
| `gazette.py` | Strike-off notices from ACRA's website. Reads only PDFs it hasn't read yet |

MOM and URA use Dango's built-in `rest_api` source, so they have no code here.
