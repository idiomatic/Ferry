# Spike 4: marking the word

A book's whole transcript as text in the Mac app, the word being spoken marked at the display's rate, the text following it; its conclusions are in [AGENTS.md](../../AGENTS.md#transcripts).

## Steps

The prototype's Mac app, *Project Hail Mary*'s transcript (150,461 words, 807,567 characters) in one `NSTextView`; a display link finding the word at the player's time (a binary search) and marking it; the text gliding at a sentence's end; each ten seconds' frames, slowest frame, and frames over 8 ms (a 120 Hz frame) logged, with the time playing and the marked word's start, and each glide and jump.

## Results

* **Reading a transcript:** 0.67 s off the main thread (0.75 s gzipped).
* **Marking keeps up:** ~600 frames each ten seconds (60 Hz), the slowest 4.1 ms, none over 8 ms; the marked word starting as it's spoken.
* **TextKit 1, not 2:** the word marked by TextKit 1's temporary attributes (its color as it's drawn, the text unedited), its line by the layout manager's line fragments, its layout non-contiguous; smooth and steady. TextKit 2 failed it twice over:
  * Its rendering attributes (its temporary marking) redraw nothing, as it draws text in layers of its own: the mark moved only as following scrolled, about every ten seconds.
  * Marking by editing the text (the word's color) redraws, but lays the word's paragraph out again, and the text below shifted as TextKit 2 settled its estimated heights: a sudden jump, most where a paragraph begins (after a pause, a grunt untranscribed).
* **Gliding:** by the display link, each frame, on Core Animation's ease-in-ease-out curve; AppKit's animator moves a clip view at once, not over time.
* **Seams:** text made in segments as it plays joins across them as one text would (a space, a paragraph's break at a pause or chapter, `⋯` where one's still to come).
