# FerryKit

The Swift package every Apple app on Ferry shares, specified in [Ferry's AGENTS.md](../../AGENTS.md#ferrykit): Ferry's records in Swift, this device as Ferry describes it, and the views every app shows of its library (the Mac's People and Devices panes and their lists, its status bar, its sidebar's section header, pairing by code, confirmations), for whichever app. An app gives it its model of the library (`LibraryModel`) and its words for what it holds (`LibraryWords`); FerryKit reads no C, so the app reads Ferry's interface itself and hands it the types here. What's planned is in [DEVELOPMENT.md](../../DEVELOPMENT.md#ferrykit).

It's a directory of its own under `apple/`, as SwiftPM names a local package by its directory: FreightKit, beside it in Freight's `apple/`, depends on it by path, and an app's Xcode project takes both.

* [Models.swift](Sources/FerryKit/Models.swift): `Member`, `Device`, `NearbyDevice`, and `Whose`.
* [ThisDevice.swift](Sources/FerryKit/ThisDevice.swift): this device's name, class, model, and kind.
* [LibraryModel.swift](Sources/FerryKit/LibraryModel.swift): what the views act on, and `LibraryWords`.
* [Confirmations.swift](Sources/FerryKit/Confirmations.swift): leaving and removing someone, confirmed.
* [Pairing.swift](Sources/FerryKit/Pairing.swift): the code's boxes, looking nearby, and the iPhone's and Apple TV's `AddingDevices`.
* [ByteCount.swift](Sources/FerryKit/ByteCount.swift): byte counts and columns of them, zero as "0 KB".
* [Identity.swift](Sources/FerryKit/Identity.swift): an app's app group.
* [Page.swift](Sources/FerryKit/Page.swift): an item's page (Cinematheque's Mac inspector, Phonotheque's book page): `PageHeading`, `OneLine`, `ListsStar`, `FinishedToggle`, `pageCover` (sized by `pageCoverWidth(inset:)` on its scroll view), and `ItemLength`.
* [Mac](Sources/FerryKit/Mac): the Mac's Settings' lists ([SettingsList.swift](Sources/FerryKit/Mac/SettingsList.swift)), [PeoplePane.swift](Sources/FerryKit/Mac/PeoplePane.swift), [DevicesPane.swift](Sources/FerryKit/Mac/DevicesPane.swift), New Devices ([NewDevices.swift](Sources/FerryKit/Mac/NewDevices.swift)), a window's status bar, fixed below a view, as Finder's, sliding in and out ([StatusBar.swift](Sources/FerryKit/Mac/StatusBar.swift)): `statusBar(_:shown:)` given a `StatusLine`, or `libraryStatusBar(_:)`, hidden until View › Show Status Bar (`StatusBarCommand`) shows the key window's (`statusBarToggle`); a sidebar section's header with an add control shown as the pointer nears, as Photos' ([SidebarHeader.swift](Sources/FerryKit/Mac/SidebarHeader.swift)); and the About panel ([About.swift](Sources/FerryKit/Mac/About.swift)): `AboutCommand` given an `AboutInfo`, the core's build and the app's storefront.

```sh
swift build
swift test
```

Its views build for macOS, iOS, and tvOS, the Mac's alone in `#if os(macOS)`; the apps' Xcode builds check the others.
