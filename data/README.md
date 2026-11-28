# CrunchCo dataset

`crunchco/` is the contest dataset from [isc-chlangle/sc-developer-contest-setup](https://github.com/isc-chlangle/sc-developer-contest-setup)
(`dataset/`, MIT License, Copyright (c) 2026 InterSystems Corporation), copied unchanged.

It is a snapshot of CrunchCo's data as of Friday, December 11, 2026, covering November 20, 2026 to January 31, 2027.
It is loaded at install time by `MondayBrief.Setup.Install`: SCO's `DataLoader.LoadData` for every file except
`BOM.csv`, which has its own loader because SCO's `LoadBOM` expects a different file name and headers.
