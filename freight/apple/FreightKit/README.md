# FreightKit

The Swift package every Apple app on Freight shares, on [FerryKit](../../../ferry/apple/FerryKit/README.md), specified in [Freight's AGENTS.md](../../AGENTS.md#freightkit): the Mac's Sources and Downloads panes, fetching covers and files from sources where Freight's reach would allow, and playing from copies, failing over among them, for whichever app. An app gives it its sources (`ListedSource`), its model of them with its own settings (`SourcesModel`), its downloads' rows (`DownloadListing`), and its words; FreightKit reads no C.

* [Sources.swift](Sources/FreightKit/Sources.swift): `ListedSource`, `SourcesModel`, `LastCrawlKind`, `ServedFolder`, `SourceWords`, `WarningSymbol`, `URL(web:)`, `webAddress` (an address typed, made a source's URL), `sourceAddress` (an address as two are compared), and `copyPath` (a copy's path in its source).
* [Reach.swift](Sources/FreightKit/Reach.swift): where an app's own fetches may go, as Freight's [reach.zig](../../src/reach.zig) has it.
* [Fetching.swift](Sources/FreightKit/Fetching.swift): the one session every fetch from a source goes through, following a redirect only within its origin, and its pace (`paced`: a minute to answer, then a minute a mebibyte).
* [ArtCache.swift](Sources/FreightKit/ArtCache.swift): covers by range request, scaled and kept in memory and on disk.
* [FileCache.swift](Sources/FreightKit/FileCache.swift): copies fetched whole, kept by their URLs.
* [ComingCover.swift](Sources/FreightKit/ComingCover.swift): a cover dimmed while its download comes, its round control over it (`comingDownload`, `comingOpacity`).
* [Failover.swift](Sources/FreightKit/Failover.swift): playing an item from its copies (`Failover`: ordered, started, and failed over mid-play from where it was, waiting while none answers, an item not yet begun given up), and `CopyWatch`, telling an AVFoundation player's copy's trouble (failed, erred, stalled). The app keeps its player, saying how to put a copy in it; the tests use fake copies and a fake clock.
* [PageDownload.swift](Sources/FreightKit/PageDownload.swift): an item's download on its page, a round control among its marks (`PageDownload`, `DownloadStatus`, `DownloadFace`, `DownloadAction`, `DownloadRing`, `DownloadProblem`), and a choice of what to keep (`PageDownloadChooser`, `DownloadOption`).
* [Mac](Sources/FreightKit/Mac): [SourcesPane.swift](Sources/FreightKit/Mac/SourcesPane.swift) and its sheet, [DownloadsPane.swift](Sources/FreightKit/Mac/DownloadsPane.swift) (`DownloadsPane`, `DownloadListing`, `DownloadWords`), and [FolderRow.swift](Sources/FreightKit/Mac/FolderRow.swift) (`FolderRow`, `DownloadGauge`).

It depends on FerryKit by path (`../../../ferry/apple/FerryKit`), each a directory of its own, as SwiftPM names a local package by its directory.

```sh
swift build
swift test
```
