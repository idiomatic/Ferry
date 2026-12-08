# Specifications

External specifications Phonotheque relies on, linked, not collected, since their licenses don't clearly permit redistribution; Ferry's and Freight's are in their indexes ([Ferry's](../../../ferry/docs/specifications/README.md), [Freight's](../../../freight/docs/specifications/README.md)).

| Title | Source | Why it applies |
|---|---|---|
| ISO/IEC 14496-12, ISO base media file format | https://www.iso.org/standard/83102.html | M4B files' structure, and their chapter tracks. |
| QuickTime File Format, metadata | https://developer.apple.com/documentation/quicktime-file-format/metadata_atoms_and_types | iTunes-style metadata atoms: title, author, narrator, cover. |
| ID3 tag version 2.4.0 | https://id3.org/id3v2.4.0-structure | MP3 books' metadata and track order. |
| ID3 tag version 2.4.0, native frames | https://id3.org/id3v2.4.0-frames | The text, `APIC`, and `TXXX` frames read (OverDrive's `MediaMarkers` in a `TXXX`). |
| ID3 tag version 2.3.0 | https://id3.org/id3v2.3.0 | Tags iTunes writes in MP3s and AIFFs. |
| ID3 tag version 2 (2.2) | https://id3.org/id3v2-00 | Three-letter frames iTunes writes in AIFFs (`MVN`, `MVI` among them). |
| ID3v2 Chapter Frame Addendum | https://id3.org/id3v2-chapters-1.0 | `CHAP` frames, an MP3's chapters. |
| ISO/IEC 11172-3, MPEG-1 audio | https://www.iso.org/standard/22412.html | MP3 frame headers, read for a track's rate and length (with LAME's Xing/Info and Fraunhofer's VBRI headers, specified by no standard). |
| Audio Interchange File Format (AIFF) 1.3 | https://www.loc.gov/preservation/digital/formats/fdd/fdd000005.shtml | AIFF tracks, and the `ID3 ` chunk holding their tags. |
| RFC 9639, Free Lossless Audio Codec (FLAC) | https://www.rfc-editor.org/rfc/rfc9639 | FLAC tracks' Vorbis comments and pictures, should FLAC be read: it isn't yet (an MP4's `fLaC` only named as its codec), and a crawl passes `.flac` files by. |
| WebVTT: The Web Video Text Tracks Format | https://www.w3.org/TR/webvtt1/ | Transcripts, a word to an inline timestamp. |
| RFC 1952, GZIP file format | https://www.rfc-editor.org/rfc/rfc1952 | Transcripts gzipped (`.vtt.gz`). |
| Media Session | https://www.w3.org/TR/mediasession/ | The web client's lock-screen controls, later. |
| SpeechTranscriber | https://developer.apple.com/documentation/speech/speechtranscriber | Making transcripts, with each word's time. |
| CarPlay audio apps | https://developer.apple.com/carplay/ | The entitlement and templates, later. |
