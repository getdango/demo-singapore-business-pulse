# Data sources and licences

Who publishes each source, what we use it for, and what we may do with it. Licence terms were read on 20 December 2026. Check them
again before reusing anything, because they can change.

| Publisher | Data | Where | Terms |
| --- | --- | --- | --- |
| Accounting and Corporate Regulatory Authority (ACRA) | Information on Corporate Entities, 27 files | [data.gov.sg collection](https://data.gov.sg/collections/2/view) | Open Data Licence |
| Singapore Department of Statistics (SingStat) | Openings and closures, sales, receipts, operating surplus, GDP and labour cost | data.gov.sg, datasets below | Open Data Licence |
| Ministry of Manpower (MOM) | Job vacancies, vacancy rates and retrenchments | data.gov.sg, datasets below | Open Data Licence |
| Urban Redevelopment Authority (URA) | Commercial rental index | data.gov.sg, dataset below | Open Data Licence |
| SingStat | SSIC 2025 code list, in `dbt/seeds/ssic_codes.csv` | [SingStat](https://www.singstat.gov.sg/standard-classifications/national-classifications/singapore-standard-industrial-classification-ssic) | [SingStat's terms](https://www.singstat.gov.sg/terms-of-use): credit the source and reproduce accurately |
| ACRA | Final Gazette strike-off notices (PDFs) | [ACRA's website](https://www.acra.gov.sg/resources/gazettes/final-gazette/) | **[ACRA's website terms](https://www.acra.gov.sg/terms-of-use/). See below** |

## Terms

**The Gazette notices are not open data.** ACRA's website terms allow one copy for personal, non-commercial use, and ask for written
permission for anything else. This project keeps no copy of the notices in its repo and shows only totals by industry. If you run it
yourself, check that your use fits those terms, or turn the `gazette` source off.

**The Open Data Licence** ([version 1.0](https://data.gov.sg/open-data-licence)) allows commercial and non-commercial use, changes and
redistribution. In return:

- show a visible notice naming the data, its source and the date it was accessed, with a link to the licence
- don't suggest that any agency endorses this project
- it gives no rights over personal data in a dataset. This project shows industry totals only, never a business or person

**Notice to show on a public page:**

> Contains information from ACRA's Information on Corporate Entities and from statistics published by the Singapore Department of
> Statistics, the Ministry of Manpower and the Urban Redevelopment Authority, accessed daily or weekly from data.gov.sg and made
> available under the terms of the [Singapore Open Data Licence version 1.0](https://data.gov.sg/open-data-licence).

## Datasets on data.gov.sg

| Data | Publisher | Dataset ID |
| --- | --- | --- |
| Openings and closures by industry | SingStat | `d_7e681abff78c8956df1d7850378096d9`, `d_4f54710f7ae3dd75464c32a096692368` |
| Openings and closures by business type | SingStat | `d_313bb58d4f9eac8d301e5b1f7230e420`, `d_ba347562a01a85401078d3d70ca720ad` |
| Retail sales, current prices and after inflation | SingStat | `d_2aa8f9b2f1a607e67ee9da9e977ab20c`, `d_e55b572017f6a99c4bf08da443f658aa` |
| F&B sales, current prices and after inflation | SingStat | `d_1c51decf5e92f784d861f03295c538e9`, `d_734234ee2d3264ed5761d96f96349440` |
| Business receipts for services | SingStat | `d_c2aec5f651e569696e3c60e0f7c7520c` |
| Gross operating surplus | SingStat | `d_a33b7cc6c3c5e7269dd5174010c8cf0f` |
| GDP, chained dollars | SingStat | `d_87a41037716428a042305df9b948ece2` |
| Unit labour cost | SingStat | `d_f9fc9b5420d96bcab45bc31eeb8ae3c3` |
| Job vacancies, vacancy rates | MOM | `d_d3f02543c4d0dd197c56637eefc32624`, `d_fe705c7af162331d36cc31193f8f50c9` |
| Retrenched employees | MOM | `d_61d92d31ca400be135190614277da825` |
| Commercial rental index | URA | `d_862c74b13138382b9f0c50c68d436b95` |
