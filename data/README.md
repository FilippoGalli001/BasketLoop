# CrunchCo dataset

`crunchco/` holds the contest dataset from [isc-chlangle/sc-developer-contest-setup](https://github.com/isc-chlangle/sc-developer-contest-setup)
(`dataset/`, pinned commit `90f15b90705043aab2cd79092db925acc3604a62`, MIT License, Copyright (c) 2026 InterSystems Corporation).
The 17 CSV files (~4.5 MB) are kept out of git and out of the IPM package; they are fetched automatically during the
Docker build (`scripts/fetch_dataset.sh`) or during an IPM install (`MondayBrief.Setup.Install.EnsureDataset`), and
both check every file against `crunchco.sha256`. To run the reference Python scripts locally, run
`bash scripts/fetch_dataset.sh` once.

It is a snapshot of CrunchCo's data as of Friday, December 11, 2026, covering November 20, 2026 to January 31, 2027.
It is loaded at install time by `MondayBrief.Setup.Install`: SCO's `DataLoader.LoadData` for every file except
`BOM.csv`, which has its own loader because SCO's `LoadBOM` expects a different file name and headers.

## Monday Brief data (declared, not part of the contest dataset)

The contest dataset has no storage zones and no humidity. These files are my own, declared assumptions for the demo:

- `mondaybrief/storageZones.csv`: three storage zones of the warehouse and the share of outdoor air that reaches each
  (racks by the loading doors 50%, central racks 10%, closed chocolate room 0%). The indoor air is taken at 18 °C and
  40% RH (heated warehouse in winter).
- `mondaybrief/componentZones.csv`: the zone of each component. Candy canes, peppermint bark and packaging sit by the
  loading doors; chocolate in its room; the rest in the central racks. A new lot goes to the zone of its component.
- `weather/harrisburg-2026-11-20.json`: hourly temperature, relative humidity and dew point for the warehouse
  coordinates (Harrisburg, PA), November 20–26, 2026, as returned by the Open-Meteo historical forecast API.
  Weather data by [Open-Meteo.com](https://open-meteo.com/), licensed under CC BY 4.0. The `replay` mode of the weather
  service replays this week from the business date (November 20 becomes Monday, December 14).
