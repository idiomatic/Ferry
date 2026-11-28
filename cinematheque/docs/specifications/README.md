# Specifications

External specifications Cinematheque relies on itself: file naming, media formats, and Apple's design guidance. They're linked, not collected, since their licenses don't clearly permit redistribution. What it relies on through Ferry (sync, sessions, pairing, discovery) is in [Ferry's index](../../../ferry/docs/specifications/README.md), and through Freight (HTTP ranges, listings) in [Freight's](../../../freight/docs/specifications/README.md).

## Background

| Title | Source | Why it applies |
|---|---|---|
| Local-first software | https://en.wikipedia.org/wiki/Local-first_software | What Cinematheque is: data on its people's devices, working offline, no central server. |

## Naming

| Title | Source | Why it applies |
|---|---|---|
| Plex: naming and organizing movie files | https://support.plex.tv/articles/naming-and-organizing-your-movie-media-files/ | Naming conventions the parser reads. |
| Jellyfin: movies | https://jellyfin.org/docs/general/server/media/movies/ | Naming conventions, versions, and extras. |
| Kodi: naming episodes | https://kodi.wiki/view/Naming_video_files/Episodes | Episode naming conventions. |
| parse-torrent-title (MIT) | https://github.com/TheBeastLT/parse-torrent-title | Model and test fixtures for the filename parser. |

## Cover art

| Title | Source | Why it applies |
|---|---|---|
| ITU-T T.81, JPEG | https://www.w3.org/Graphics/JPEG/itu-t81.pdf | Frame headers (SOF), from which the core reads covers' sizes. |
| QuickTime File Format: metadata | https://developer.apple.com/documentation/quicktime-file-format | Atom layout, and the `ilst` items (`covr`, `©nam`, `ldes`) MP4 covers and metadata come from. |

## Apple players

| Title | Source | Why it applies |
|---|---|---|
| Human Interface Guidelines: designing for tvOS | https://developer.apple.com/design/human-interface-guidelines/designing-for-tvos | Focus, the remote, text entry, and layout on the Apple TV. |
| platform-design-skills: tvOS (MIT) | https://github.com/ehmo/platform-design-skills/tree/main/skills/tvos | Apple's tvOS guidelines as numbered rules and a checklist, for reviewing the Apple TV player; check a rule against Apple's before relying on it. |

## Transcoding

| Title | Source | Why it applies |
|---|---|---|
| HLS authoring specification for Apple devices | https://developer.apple.com/documentation/http-live-streaming/hls-authoring-specification-for-apple-devices | Codecs and tags Apple players accept, such as `hvc1`. |
| HandBrake command-line guide | https://handbrake.fr/docs/en/latest/cli/command-line-reference.html | `HandBrakeCLI`'s presets, JSON jobs (`--queue-import-file`), and JSON progress (`--json`). |
| FFmpeg license and legal considerations | https://ffmpeg.org/legal.html | LGPL and GPL builds, and how to stay separate. |
| GPL FAQ: mere aggregation | https://www.gnu.org/licenses/gpl-faq.html#MereAggregation | Why separate processes keep Cinematheque's license. |
