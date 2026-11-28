# Specifications

External specifications Phonotheque relies on, beyond Ferry's. They're linked rather than collected, since their licenses don't clearly permit redistribution.

| Title | Source | Why it applies |
|---|---|---|
| ISO/IEC 14496-12, ISO base media file format | https://www.iso.org/standard/83102.html | M4B files' structure, and their chapter tracks. |
| QuickTime File Format, metadata | https://developer.apple.com/documentation/quicktime-file-format/metadata_atoms_and_types | iTunes-style metadata atoms: title, author, narrator, cover. |
| ID3 tag version 2.4.0 | https://id3.org/id3v2.4.0-structure | MP3 books' metadata and track order. |
| WebVTT: The Web Video Text Tracks Format | https://www.w3.org/TR/webvtt1/ | Transcripts, a word to an inline timestamp. |
| Media Session | https://www.w3.org/TR/mediasession/ | The web client's lock-screen controls. |
| SpeechTranscriber | https://developer.apple.com/documentation/speech/speechtranscriber | Making transcripts, with each word's time. |
| CarPlay audio apps | https://developer.apple.com/carplay/ | The entitlement and templates, later. |
