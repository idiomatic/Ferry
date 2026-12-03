# FreightKit

The Swift package every Apple app on Freight shares, on [FerryKit](../../../ferry/apple/FerryKit/README.md), specified in [Freight's AGENTS.md](../../AGENTS.md#freightkit): the Mac's Sources and Downloads panes, and fetching covers and files from sources where Freight's reach would allow, for whichever app. An app gives it its sources (`ListedSource`), its model of them with its own settings (`SourcesModel`), its downloads' rows (`DownloadListing`), and its words; FreightKit reads no C.

* [Sources.swift](Sources/FreightKit/Sources.swift): `ListedSource`, `SourcesModel`, `ServedFolder`, `SourceWords`, `WarningSymbol`, and `URL(web:)`.
* [Reach.swift](Sources/FreightKit/Reach.swift): where an app's own fetches may go, as Freight's reach.zig has it.
* [ArtCache.swift](Sources/FreightKit/ArtCache.swift): covers by range request, scaled and kept in memory and on disk.
* [FileCache.swift](Sources/FreightKit/FileCache.swift): copies fetched whole, kept by their URLs without tokens.
* [Mac](Sources/FreightKit/Mac): [SourcesPane.swift](Sources/FreightKit/Mac/SourcesPane.swift) and its sheet, [DownloadsPane.swift](Sources/FreightKit/Mac/DownloadsPane.swift), and [FolderRow.swift](Sources/FreightKit/Mac/FolderRow.swift) (`FolderRow`, `DownloadGauge`).

It depends on FerryKit by path (`../../../ferry/apple/FerryKit`), each a directory of its own, as SwiftPM names a local package by its directory.

```sh
swift build
swift test
```
